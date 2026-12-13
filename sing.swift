// haptic-sing: the trackpad sings words to a tune.
//
//   ./haptic-sing songs/daisy.txt                  sing it (on the built-in trackpad)
//   ./haptic-sing songs/daisy.txt --external       on a Magic Trackpad
//   options: --voice <name> (from `say -v '?'`)  --bpm <n> (default: the song's)  --transpose <semitones>
//            --level <0…1> (default 1)
//
// A song is one line per note: the note, its length in beats, and what macOS's voice should say for it,
// spelled however makes `say` pronounce it best. # starts a comment; "bpm 150" and "voice Fred" set defaults.
//
//   G4 3 die        # Dai-
//   E4 3 zee        # -sy,
//   -  1            # a rest (also R or rest)
//
// How it sings: each syllable is spoken by macOS's voice (`say`) into memory. Every 10 ms, linear prediction
// finds its two strongest resonances (formants) and its loudness: the method, and the analysis code below,
// come from nospeaker by Cody Collier (MIT license, github.com/os6/nospeaker). The consonants before and
// after the vowel keep their spoken length; the vowel is stretched to fill the note. The motor plays the two
// formants as tones, restarted at the note's pitch instead of the voice's own, so the buzz carries the tune.

import AVFoundation

// MARK: - The haptic motor (MultitouchSupport, resolved at run time)

let mt = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)
func sym<T>(_ name: String, _: T.Type) -> T? {
    guard let mt, let p = dlsym(mt, name) else { return nil }
    return unsafeBitCast(p, to: T.self)
}
typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
typealias GetID = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt64>) -> Int32
typealias IsBuiltIn = @convention(c) (UnsafeMutableRawPointer) -> Bool
typealias ActuatorCreate = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
typealias ActuatorOpen = @convention(c) (CFTypeRef) -> Int32
typealias ActuatorClose = @convention(c) (CFTypeRef) -> Int32
typealias ActuationCreate = @convention(c) (CFDictionary, Int32) -> UnsafeMutableRawPointer?
typealias ActuationPlay = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer, UInt32, Float, Float) -> Int32

let createList = sym("MTDeviceCreateList", CreateList.self)
let getID = sym("MTDeviceGetDeviceID", GetID.self)
let isBuiltIn = sym("MTDeviceIsBuiltIn", IsBuiltIn.self)
let actuatorCreate = sym("MTActuatorCreateFromDeviceID", ActuatorCreate.self)
let actuatorOpen = sym("MTActuatorOpen", ActuatorOpen.self)
let actuatorClose = sym("MTActuatorClose", ActuatorClose.self)
let actuationCreate = sym("MTActuationCreateFromDictionary", ActuationCreate.self)
let actuationPlay = sym("MTActuationActuate", ActuationPlay.self)

var preferExternal = false
var motor: CFTypeRef?
var motorPointer: UnsafeMutableRawPointer?

func fail(_ message: String) -> Never {
    FileHandle.standardError.write("\n  haptic-sing: \(message)\n\n".data(using: .utf8)!)
    exit(1)
}

func openMotor() {
    guard let createList, let getID, let actuatorCreate, let actuatorOpen, actuationCreate != nil, actuationPlay != nil else {
        fail("this version of macOS doesn't have the trackpad functions this needs.")
    }
    guard let list = createList()?.takeRetainedValue(), CFArrayGetCount(list) > 0 else {
        fail("no trackpad was found. It needs a Force Touch trackpad: a MacBook from 2015 on, or a Magic Trackpad 2 or newer.")
    }
    var devices: [(id: UInt64, builtIn: Bool)] = []
    for i in 0..<CFArrayGetCount(list) {
        guard let raw = CFArrayGetValueAtIndex(list, i) else { continue }
        let dev = UnsafeMutableRawPointer(mutating: raw)
        var id: UInt64 = 0
        if getID(dev, &id) == 0 { devices.append((id, isBuiltIn?(dev) ?? false)) }
    }
    let order = preferExternal ? devices.filter { !$0.builtIn } : devices.sorted { $0.builtIn && !$1.builtIn }
    for d in order {
        if let ref = actuatorCreate(d.id)?.takeRetainedValue(), actuatorOpen(ref) == 0 {
            motor = ref
            motorPointer = Unmanaged.passUnretained(ref as AnyObject).toOpaque()
            return
        }
    }
    fail(preferExternal ? "--external was given, but no external trackpad with a haptic motor was found."
                        : "found a trackpad, but not one with a haptic motor (Force Touch), so it can't make sound.")
}

/// Plays tones (Hz, relative strength) together for `ms` at overall `level` (0…1). Strengths are scaled to
/// add up to 1; the level is clamped, so the motor never goes past its normal maximum.
func play(_ tones: [(hz: Double, amp: Double)], ms: Double, level: Float) {
    guard let motorPointer, !tones.isEmpty else { return }
    let sum = max(tones.reduce(0) { $0 + $1.amp }, 0.0001)
    let shape: [String: Any] = [
        "BaseWaveform": ["Type": "Gaussian", "Amplitude": 0.0, "DurationMS": ms],
        "Tones": tones.map { ["Type": "Sine", "Amplitude": $0.amp / sum, "DurationMS": ms, "DelayMS": 0.0, "FrequencykHz": $0.hz / 1000] },
    ]
    guard let act = actuationCreate!(shape as CFDictionary, 0) else { return }
    _ = actuationPlay!(act, motorPointer, 0, min(1, max(0, level)), 0)
    Unmanaged<AnyObject>.fromOpaque(act).release()
}


// MARK: - Clock

var timebase = mach_timebase_info_data_t()
mach_timebase_info(&timebase)
let ticksPerSecond = 1e9 * Double(timebase.denom) / Double(timebase.numer)
func waitUntil(_ t: UInt64) { while mach_absolute_time() < t { usleep(200) } }

// MARK: - Speech analysis (from nospeaker, MIT license)

struct Frame {
    var formants: [Double] = [500, 1500, 2500]
    var amps: [Double] = [1, 0.5, 0.25]
    var level: Float = 0
    var voiced = false
    var f0 = 110.0
}
let hop = 0.010
let sampleRate = 16000.0

func lpc(_ x: [Double], order p: Int) -> ([Double], Double) {
    var r = [Double](repeating: 0, count: p + 1)
    for k in 0...p { var s = 0.0; for i in k..<x.count { s += x[i] * x[i - k] }; r[k] = s }
    var a = [Double](repeating: 0, count: p + 1); a[0] = 1
    guard r[0] > 1e-12 else { return (a, 0) }
    r[0] *= 1.0001
    var e = r[0]
    for i in 1...p {
        var acc = r[i]
        for j in 1..<i { acc += a[j] * r[i - j] }
        let k = -acc / e
        var na = a
        for j in 1..<i { na[j] = a[j] + k * a[i - j] }
        na[i] = k
        a = na
        e *= 1 - k * k
    }
    return (a, e)
}

struct C {
    var re: Double, im: Double
    static func + (l: C, r: C) -> C { C(re: l.re + r.re, im: l.im + r.im) }
    static func - (l: C, r: C) -> C { C(re: l.re - r.re, im: l.im - r.im) }
    static func * (l: C, r: C) -> C { C(re: l.re * r.re - l.im * r.im, im: l.re * r.im + l.im * r.re) }
    static func / (l: C, r: C) -> C {
        let d = r.re * r.re + r.im * r.im
        return C(re: (l.re * r.re + l.im * r.im) / d, im: (l.im * r.re - l.re * r.im) / d)
    }
}

func roots(_ a: [Double]) -> [C] {
    let p = a.count - 1
    var z = (0..<p).map { k -> C in
        let ang = 2 * Double.pi * Double(k) / Double(p) + 0.4
        return C(re: 0.9 * cos(ang), im: 0.9 * sin(ang))
    }
    func poly(_ x: C) -> C { var s = C(re: 1, im: 0); for k in 1...p { s = s * x + C(re: a[k], im: 0) }; return s }
    for _ in 0..<300 {
        var moved = 0.0
        for i in 0..<p {
            var d = C(re: 1, im: 0)
            for j in 0..<p where j != i { d = d * (z[i] - z[j]) }
            if d.re == 0 && d.im == 0 { d = C(re: 1e-12, im: 0) }
            let step = poly(z[i]) / d
            z[i] = z[i] - step
            moved = max(moved, abs(step.re) + abs(step.im))
        }
        if moved < 1e-10 { break }
    }
    return z
}

func analyse(_ x: [Float]) -> [Frame] {
    let win = Int(0.025 * sampleRate), hopN = Int(hop * sampleRate), order = 18
    let hamming = (0..<win).map { 0.54 - 0.46 * cos(2 * .pi * Double($0) / Double(win - 1)) }
    var frames: [Frame] = [], rmsList: [Double] = []
    var prev = Frame()
    var i = 0
    while i + win <= x.count {
        let seg = (0..<win).map { Double(x[i + $0]) }
        rmsList.append(sqrt(seg.reduce(0) { $0 + $1 * $1 } / Double(win)))
        var f = prev
        var zc = 0
        for k in 1..<win where (seg[k] >= 0) != (seg[k - 1] >= 0) { zc += 1 }
        var bestLag = 0, bestR = 0.0
        for lag in Int(sampleRate / 300)...Int(sampleRate / 70) where lag < win - 40 {
            var s = 0.0, ea = 0.0, eb = 0.0
            for k in 0..<(win - lag) { s += seg[k] * seg[k + lag]; ea += seg[k] * seg[k]; eb += seg[k + lag] * seg[k + lag] }
            let r = s / max(sqrt(ea * eb), 1e-12)
            if r > bestR { bestR = r; bestLag = lag }
        }
        f.voiced = bestR > 0.35 && Double(zc) / Double(win) < 0.22
        if f.voiced, bestLag > 0 { f.f0 = sampleRate / Double(bestLag) }
        var pe = [Double](repeating: 0, count: win)
        for k in 0..<win { pe[k] = (seg[k] - 0.97 * (k > 0 ? seg[k - 1] : 0)) * hamming[k] }
        let (a, err) = lpc(pe, order: order)
        var cands: [Double] = []
        if err > 0 {
            for z in roots(a) where z.im > 0 {
                let hz = atan2(z.im, z.re) * sampleRate / (2 * .pi)
                let bw = -log(max(1e-9, sqrt(z.re * z.re + z.im * z.im))) * sampleRate / .pi
                if hz > 150, hz < 4200, bw < 500 { cands.append(hz) }
            }
        }
        func pick(_ lo: Double, _ hi: Double, near: Double) -> Double? {
            cands.filter { $0 >= lo && $0 <= hi }.min { abs($0 - near) < abs($1 - near) }
        }
        if let f1 = pick(200, 1000, near: prev.formants[0]) { f.formants[0] = f1 }
        if let f2 = pick(max(f.formants[0] + 200, 650), 2700, near: prev.formants[1]) { f.formants[1] = f2 }
        if let f3 = pick(max(f.formants[1] + 300, 1700), 3900, near: prev.formants[2]) { f.formants[2] = f3 }
        if err > 0 {
            f.amps = f.formants.map { hz in
                let w = 2 * Double.pi * hz / sampleRate
                var re = 0.0, im = 0.0
                for k in 0...order { re += a[k] * cos(w * Double(k)); im -= a[k] * sin(w * Double(k)) }
                return 1 / max(sqrt(re * re + im * im), 1e-6)
            }
        }
        frames.append(f)
        prev = f
        i += hopN
    }
    let peak = rmsList.max() ?? 1
    for k in frames.indices {
        let rel = rmsList[k] / max(peak, 1e-9)
        frames[k].level = rel < 0.02 ? 0 : Float(min(1, pow(rel, 0.45)))
        if frames[k].level == 0 { frames[k].voiced = false }
    }
    func median(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }
    let raw = frames
    for k in frames.indices {
        let lo = max(0, k - 2), hi = min(frames.count - 1, k + 2)
        for j in 0..<3 { frames[k].formants[j] = median((lo...hi).map { raw[$0].formants[j] }) }
        frames[k].f0 = min(250, max(70, median((lo...hi).map { raw[$0].f0 })))
    }
    return frames
}


func voiceTones(_ f: Frame) -> [(hz: Double, amp: Double)] {
    let w = [f.amps[0], f.amps[1] * 1.8]
    let sum = max(w[0] + w[1], 1e-9)
    return [(f.formants[0], w[0] / sum), (f.formants[1], w[1] / sum)]
}

/// The frames of one syllable as macOS's voice says it, silence trimmed off both ends.
func render(_ text: String, voice: String?) -> [Frame] {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("haptic-sing-\(getpid()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    p.arguments = ["-o", url.path, "--file-format=WAVE", "--data-format=LEF32@16000"] + (voice.map { ["-v", $0] } ?? []) + [text]
    do { try p.run() } catch { fail("couldn't run macOS's voice (/usr/bin/say).") }
    p.waitUntilExit()
    guard p.terminationStatus == 0, let file = try? AVAudioFile(forReading: url),
          let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
          (try? file.read(into: buf)) != nil, let ch = buf.floatChannelData?[0] else {
        fail("macOS's voice couldn't say \"\(text)\"" + (voice.map { " in the voice \($0)" } ?? "") + ".")
    }
    var f = analyse(Array(UnsafeBufferPointer(start: ch, count: Int(buf.frameLength))))
    while let first = f.first, first.level == 0 { f.removeFirst() }
    while let last = f.last, last.level == 0 { f.removeLast() }
    return f
}

// MARK: - The song

struct Note { var hz: Double?; var beats: Double; var text: String; var frames: [Frame] = [] }

let names = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
func pitch(_ s: String, transpose: Double) -> Double? {
    var c = Array(s.uppercased()); guard let first = c.first, let n = names[String(first)] else { return nil }
    c.removeFirst()
    var semi = Double(n)
    while let x = c.first, x == "#" || x == "B" && c.count > 1 { semi += x == "#" ? 1 : -1; c.removeFirst() }
    guard let oct = Double(String(c)) else { return nil }
    return 440 * pow(2, (semi + 12 * (oct + 1) - 69 + transpose) / 12)
}

var args = Array(CommandLine.arguments.dropFirst())
var path: String?, voice: String?, bpm: Double?, transpose = 0.0, level: Float = 1
while !args.isEmpty {
    let a = args.removeFirst()
    func next() -> String { guard !args.isEmpty else { fail("\(a) needs a value.") }; return args.removeFirst() }
    switch a {
    case "--external": preferExternal = true
    case "--voice": voice = next()
    case "--bpm": bpm = Double(next())
    case "--transpose": transpose = Double(next()) ?? 0
    case "--level": level = Float(next()) ?? 1
    case "-h", "--help": print("usage: haptic-sing song.txt [--external] [--voice name] [--bpm n] [--transpose semitones] [--level 0…1]"); exit(0)
    default: path = a
    }
}
guard let path, let text = try? String(contentsOfFile: path, encoding: .utf8) else { fail("give it a song file, e.g. songs/daisy.txt") }

var notes: [Note] = [], songBpm = 120.0, songVoice: String?
for (n, raw) in text.components(separatedBy: "\n").enumerated() {
    // # starts a comment at the start of a line or after a space, so sharps (F#4) are left alone
    var cut = raw.endIndex
    var prev: Character = " "
    for i in raw.indices { if raw[i] == "#" && (prev == " " || prev == "\t") { cut = i; break }; prev = raw[i] }
    let line = String(raw[..<cut]).trimmingCharacters(in: .whitespaces)
    if line.isEmpty { continue }
    let t = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
    if t[0] == "bpm", t.count > 1, let v = Double(t[1]) { songBpm = v; continue }
    if t[0] == "voice", t.count > 1 { songVoice = t[1...].joined(separator: " "); continue }
    guard t.count >= 2, let beats = Double(t[1]) else { fail("\(path) line \(n + 1): expected a note, beats and words: \(raw)") }
    if t[0] == "-" || t[0] == "R" || t[0] == "r" || t[0].lowercased() == "rest" { notes.append(Note(hz: nil, beats: beats, text: "")); continue }
    guard let hz = pitch(t[0], transpose: transpose), t.count >= 3 else { fail("\(path) line \(n + 1): \(raw)") }
    notes.append(Note(hz: hz, beats: beats, text: t[2...].joined(separator: " ")))
}
let tempo = bpm ?? songBpm
let useVoice = voice ?? songVoice

print("preparing \(notes.filter { $0.hz != nil }.count) syllables…", terminator: ""); fflush(stdout)
for i in notes.indices where notes[i].hz != nil {
    notes[i].frames = render(notes[i].text, voice: useVoice)
}
print(" singing at \(Int(tempo)) bpm" + (useVoice.map { " in the voice \($0)" } ?? ""))
openMotor()

// MARK: - Singing

let t0 = mach_absolute_time() + UInt64(0.3 * ticksPerSecond)
var noteStart = 0.0
for note in notes {
    let dur = note.beats * 60 / tempo
    defer { noteStart += dur }
    guard let hz = note.hz, !note.frames.isEmpty else { continue }
    print(note.text, terminator: " "); fflush(stdout)
    let f = note.frames
    let v0 = f.firstIndex { $0.voiced } ?? 0, v1 = f.lastIndex { $0.voiced } ?? (f.count - 1)
    let head = Double(v0) * hop, tail = Double(f.count - 1 - v1) * hop
    let sing = dur * 0.94
    var squeeze = 1.0, body = sing - head - tail
    if body < 0.06 { squeeze = sing / (head + tail + 0.06); body = 0.06 * squeeze }
    let bodyFrames = max(1, v1 - v0 + 1)
    // A level for the held vowel that doesn't dip with the spoken syllable's own envelope.
    let vowelLevel = f[v0...v1].map { $0.level }.max() ?? 1
    var t = 0.0
    let total = (head + tail) * squeeze + body
    while t < total {
        let fr: Frame
        var held = false
        if t < head * squeeze { fr = f[min(f.count - 1, Int(t / squeeze / hop))] }
        else if t < head * squeeze + body {
            held = true
            let u = (t - head * squeeze) / body
            fr = f[min(v1, v0 + Int(u * Double(bodyFrames)))]
        } else { fr = f[min(f.count - 1, v1 + 1 + Int((t - head * squeeze - body) / squeeze / hop))] }
        var step = 0.005
        if fr.level > 0 || held {
            if fr.voiced || held {
                // vibrato on long notes, growing in after a quarter second
                let vib = 1 + 0.012 * min(1, max(0, (t - 0.25) / 0.3)) * sin(2 * .pi * 5.5 * t)
                let f0 = hz * vib
                step = 1 / f0
                if step < 0.0025 { step *= (0.0025 / step).rounded(.up) }   // very high notes: restart every other period
                let fade = held ? Float(min(1, (total - t) / 0.06)) : 1
                play(voiceTones(fr), ms: step * 1000, level: level * (held ? max(fr.level, vowelLevel * 0.85) : fr.level) * fade)
            } else {
                step = 0.004
                play((0..<3).map { _ in (Double.random(in: 2700...4300), 1.0) }, ms: step * 1000, level: level * fr.level * 0.7)
            }
        }
        t += step
        waitUntil(t0 + UInt64((noteStart + t) * ticksPerSecond))
    }
}
waitUntil(t0 + UInt64(noteStart * ticksPerSecond))
print("")
