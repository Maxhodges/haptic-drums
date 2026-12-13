// haptic-midi · plays a Standard MIDI File on a MacBook's Force Touch trackpad.
//
// Same mechanism as haptic-drums and nospeaker: the trackpad's haptic motor, driven through MultitouchSupport
// (a private macOS framework). Every 8 ms the six loudest sounding notes become six sine tones in one
// actuation, each scaled by a drive curve measured from the motor (full strength in the bass, a third in the
// middle, two thirds on top). Mute your Mac: everything you hear comes from the trackpad. The motor is never driven past its
// normal maximum.
//
//   haptic-midi aria.mid
//   haptic-midi goldberg.mid --speed 1.1 --transpose 12 --from 90
//   options: --speed <x>      tempo multiplier (default 1)
//            --transpose <n>  semitones (default 0)
//            --from <s>       start this many seconds in
//            --tau <s>        how long a held note takes to fade to a third (default 0.9: harpsichord-ish)
//            --bright         add a second harmonic to notes when there are spare tones
//            --fixed          8 ms frames. By default each frame lasts a whole number of periods of the loudest
//                             note (about 8 ms), so that note restarts at a zero crossing and stays clean.
//            --curve          apply the measured drive curve (60% up to 600 Hz, a third to 1.5 kHz, two thirds
//                             above). Off by default: the raw signal is more expressive.
//            --voices <n>     keep only the n highest sounding notes (1 = the melody alone)
//            --map            play in the instrument's own scale: each wanted note becomes the nearest note the
//                             plate can actually produce (measured: C#4, D#4, E4, F4, F#4, A4, A#4, C#5, D5), and
//                             the command sent is the one that produced it best, which is often not the note
//                             itself (the plate's E4 comes out loudest when F#3 is commanded). analysis/outmap.csv.
//            --fit            move each note by octaves into G3..C5, the one octave the plate plays as pitch,
//                             choosing the octave the measured note map rates best (clean notes E4, F4, F#4,
//                             A#4, B4; most others marginal; A3 and G#4 lost). Applied after --transpose.
//            --seconds <s>    stop after this many seconds of music
//            --clicks         three sync clicks (12 ms of 1 kHz, 250 ms apart) a second before the music and
//                             half a second after it, for lining a recording up, and a log of every note with
//                             the wall-clock time it was actually sent, in clip-notes.csv
//            --gain <x>       overall level (default 1)
//            --external       play through a Magic Trackpad
//            --dry            parse and schedule, but don't open the motor (prints a summary)
//            --info           print the file's tracks, tempo and length, then exit
//
// Notes below 100 Hz are folded up an octave (the motor is silent down there); notes above 4 kHz down.

import Foundation
import Darwin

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
    FileHandle.standardError.write("\n  haptic-midi: \(message)\n\n".data(using: .utf8)!)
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


/// Drive curve. A chromatic scale D3 to C5 recorded at a flat 60% came out at the right pitch (octave errors
/// forgiven, pitch judged by harmonic spacing) for 21 of 23 notes, against 10 of 23 with full drive on the low
/// notes: at full drive the plate's 320 to 370 Hz modes drown everything below C4. So 60% up to 600 Hz. Above
/// that the single-tone level tests still hold: a third from 600 Hz to 1.5 kHz (the second harmonic dominates
/// at any level there) and two thirds above 2 kHz. Straight lines in log frequency.
func drive(_ hz: Double) -> Double {
    let pts: [(Double, Double)] = [(100, 0.6), (600, 0.6), (1500, 0.35), (2000, 0.7), (4000, 0.7)]
    if hz <= pts[0].0 { return pts[0].1 }
    for i in 1..<pts.count where hz <= pts[i].0 {
        let (a, b) = (pts[i - 1], pts[i])
        let x = (log(hz) - log(a.0)) / (log(b.0) - log(a.0))
        return a.1 + (b.1 - a.1) * x
    }
    return pts.last!.1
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
func waitUntil(_ t: UInt64) {
    let margin = UInt64(0.0015 * ticksPerSecond)
    while true {
        let n = mach_absolute_time()
        if n >= t { return }
        if t - n > margin { usleep(useconds_t(Double(t - n - margin) / ticksPerSecond * 1e6)) }
    }
}

// MARK: - Standard MIDI File

struct Note { var key: Int; var vel: Double; var on: Double; var off: Double; var track: Int; var play: Int; var sendHz: Double? = nil }   // play: the key sent (after --fit); sendHz: --map
struct Song { var notes: [Note]; var tracks: [String]; var tempos: [(at: Double, bpm: Double)]; var markers: [(at: Double, name: String)]; var division: Int; var length: Double }

struct Reader {
    let d: [UInt8]; var i = 0
    init(_ d: [UInt8]) { self.d = d }
    var atEnd: Bool { i >= d.count }
    mutating func u8() -> Int { defer { i += 1 }; return i < d.count ? Int(d[i]) : 0 }
    mutating func u16() -> Int { let a = u8(); return a << 8 | u8() }
    mutating func u32() -> Int { let a = u16(); return a << 16 | u16() }
    mutating func vlq() -> Int {
        var v = 0
        for _ in 0..<4 { let b = u8(); v = v << 7 | (b & 0x7f); if b & 0x80 == 0 { break } }
        return v
    }
    mutating func bytes(_ n: Int) -> [UInt8] { let s = Array(d[min(i, d.count)..<min(i + n, d.count)]); i += n; return s }
}

func readMIDI(_ path: String) throws -> Song {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    var r = Reader([UInt8](data))
    guard r.bytes(4) == Array("MThd".utf8) else { throw NSError(domain: "midi", code: 1, userInfo: [NSLocalizedDescriptionKey: "not a MIDI file (no MThd header)"]) }
    let headerLen = r.u32()
    let format = r.u16(), nTracks = r.u16(), division = r.u16()
    r.i += max(0, headerLen - 6)
    guard division & 0x8000 == 0 else { throw NSError(domain: "midi", code: 2, userInfo: [NSLocalizedDescriptionKey: "SMPTE time division isn't supported"]) }
    _ = format
    // Pass 1: gather every event with its absolute tick.
    struct Ev { var tick: Int; var track: Int; var status: Int; var a: Int; var b: Int; var meta: [UInt8] }
    var events: [Ev] = []
    var names: [String] = []
    for t in 0..<nTracks {
        guard !r.atEnd else { break }
        let id = r.bytes(4), len = r.u32()
        guard id == Array("MTrk".utf8) else { r.i += len; names.append("?"); continue }
        var tr = Reader(r.bytes(len))
        var tick = 0, running = 0, name = ""
        while !tr.atEnd {
            tick += tr.vlq()
            var status = tr.u8()
            if status == 0xff {
                let type = tr.u8(), n = tr.vlq(), body = tr.bytes(n)
                if type == 0x51, body.count == 3 { events.append(Ev(tick: tick, track: t, status: 0xff, a: 0x51, b: 0, meta: body)) }
                if type == 0x06 { events.append(Ev(tick: tick, track: t, status: 0xff, a: 0x06, b: 0, meta: body)) }
                if type == 0x03, name.isEmpty { name = String(decoding: body, as: UTF8.self) }
                if type == 0x2f { break }
                continue
            }
            if status == 0xf0 || status == 0xf7 { let n = tr.vlq(); _ = tr.bytes(n); continue }
            if status < 0x80 { tr.i -= 1; status = running } else { running = status }
            let kind = status & 0xf0
            let a = tr.u8()
            let b = (kind == 0xc0 || kind == 0xd0) ? 0 : tr.u8()
            if kind == 0x90 || kind == 0x80 { events.append(Ev(tick: tick, track: t, status: kind, a: a, b: b, meta: [])) }
        }
        names.append(name.isEmpty ? "track \(t + 1)" : name)
    }
    events.sort { $0.tick != $1.tick ? $0.tick < $1.tick : ($0.status == 0xff ? 0 : 1) < ($1.status == 0xff ? 0 : 1) }
    // Pass 2: ticks → seconds through the tempo map, pairing note-ons with note-offs.
    var secPerTick = 0.5 / Double(division), lastTick = 0, time = 0.0
    var tempos: [(at: Double, bpm: Double)] = [(0, 120)]
    var markers: [(at: Double, name: String)] = []
    var open: [Int: Note] = [:]
    var notes: [Note] = []
    for e in events {
        time += Double(e.tick - lastTick) * secPerTick
        lastTick = e.tick
        if e.status == 0xff && e.a == 0x06 { markers.append((time, String(decoding: e.meta, as: UTF8.self))); continue }
        if e.status == 0xff {
            let us = Int(e.meta[0]) << 16 | Int(e.meta[1]) << 8 | Int(e.meta[2])
            secPerTick = Double(us) / 1e6 / Double(division)
            tempos.append((time, 60e6 / Double(us)))
            continue
        }
        let id = e.track << 8 | e.a
        if e.status == 0x90 && e.b > 0 {
            if var n = open[id] { n.off = time; notes.append(n) }
            open[id] = Note(key: e.a, vel: Double(e.b) / 127, on: time, off: time, track: e.track, play: e.a)
        } else if var n = open[id] {
            n.off = time; notes.append(n); open[id] = nil
        }
    }
    for var n in open.values { n.off = time; notes.append(n) }
    notes.sort { $0.on < $1.on }
    return Song(notes: notes, tracks: names, tempos: tempos, markers: markers, division: division, length: time)
}

// MARK: - Playing

var speed = 1.0, transpose = 0, from = 0.0, tau = 0.9, bright = false, gain = 1.0, dry = false, info = false, sync = true, curve = false, voices = 0, seconds = 0.0, clicks = false, fit = false, map = false
var path: String?
var args = Array(CommandLine.arguments.dropFirst())
func num(_ flag: String) -> Double {
    guard let s = args.first, let v = Double(s) else { fail("\(flag) needs a number.") }
    args.removeFirst(); return v
}
while let a = args.first {
    args.removeFirst()
    switch a {
    case "--speed": speed = num(a)
    case "--transpose": transpose = Int(num(a))
    case "--from": from = num(a)
    case "--tau": tau = num(a)
    case "--gain": gain = num(a)
    case "--bright": bright = true
    case "--fixed": sync = false
    case "--curve": curve = true
    case "--voices": voices = Int(num("--voices"))
    case "--seconds": seconds = num("--seconds")
    case "--clicks": clicks = true
    case "--fit": fit = true
    case "--map": map = true
    case "--external": preferExternal = true
    case "--dry": dry = true
    case "--info": info = true
    case "--help", "-h":
        print("""
          haptic-midi <file.mid>  plays a MIDI file on the trackpad's haptic motor. Mute your Mac first.
          options: --speed <x>  --transpose <semitones>  --from <seconds>  --tau <seconds>  --bright
                   --fixed (8 ms frames instead of frames synced to the loudest note)  --curve  --voices <n>  --fit  --map  --seconds <s>  --clicks  --gain <x>
                   --external  --dry  --info
        """); exit(0)
    default: if a.hasPrefix("-") { fail("unknown option \(a)") } else { path = a }
    }
}
guard let path else { fail("give it a MIDI file: haptic-midi song.mid") }
guard speed > 0.05 && speed < 20 else { fail("--speed is a tempo multiplier between 0.05 and 20.") }
var song: Song
do { song = try readMIDI(path) } catch { fail("couldn't read \(path): \(error.localizedDescription)") }
guard !song.notes.isEmpty else { fail("that file has no notes.") }

// --fit: the note map from the chromatic scale recording (haptic-sweep --scale), G3 (key 55) to C5 (72):
// 3 clean, 2 the note wins but coloured, 1 marginal (a plate mode within 6 dB), 0 lost to a mode.
let noteMap: [Int: Double] = [55: 1, 56: 1, 57: 0, 58: 1, 59: 1, 60: 1, 61: 1, 62: 1, 63: 1, 64: 3, 65: 3, 66: 3,
                              67: 1, 68: 0, 69: 2, 70: 3, 71: 3, 72: 1]
// --map: what the plate produces (midi key) -> the command that produced it best, from analysis/outmap.csv.
// true = clean (the output at least 4 dB above anything else), false = marginal.
let outMap: [Int: (send: Double, clean: Bool)] = [61: (246.9, true), 63: (261.6, false), 64: (185.0, true),
    65: (349.2, true), 66: (370.0, true), 69: (440.0, false), 70: (466.2, false), 73: (493.9, false), 74: (523.3, false)]
if map {
    var prev = 66
    for i in song.notes.indices {
        let k = song.notes[i].play + transpose
        // the producible note nearest the wanted pitch class (any octave), ties to a clean one, and among
        // equals the one closest to the previous note so a tune keeps its shape
        var best: (key: Int, cost: Double)? = nil
        for (ok, v) in outMap {
            var d = Double.infinity
            for shift in stride(from: -48, through: 48, by: 12) { d = min(d, Double(abs(ok - (k + shift)))) }
            let cost = d + (v.clean ? 0 : 0.3) + 0.02 * Double(abs(ok - prev))
            if best == nil || cost < best!.cost { best = (ok, cost) }
        }
        prev = best!.key
        song.notes[i].play = best!.key - transpose
        song.notes[i].sendHz = outMap[best!.key]!.send
    }
}

if fit {
    var prevShift = 0
    for i in song.notes.indices {
        let k = song.notes[i].key + transpose
        var best: (shift: Int, score: Double)? = nil
        for shift in stride(from: -48, through: 48, by: 12) {
            guard let m = noteMap[k + shift] else { continue }
            // prefer the map's verdict, then staying in the same octave as the previous note, then moving least
            let score = m - (shift == prevShift ? 0 : 0.6) - 0.05 * Double(abs(shift) / 12)
            if best == nil || score > best!.score { best = (shift, score) }
        }
        if let best { song.notes[i].play = song.notes[i].key + best.shift; prevShift = best.shift }
    }
}

func noteName(_ k: Int) -> String {
    let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    return "\(names[((k % 12) + 12) % 12])\(k / 12 - 1)"
}
func hz(_ key: Int) -> Double {
    var f = 440 * pow(2, Double(key + transpose - 69) / 12)
    while f < 100 { f *= 2 }
    while f > 4000 { f /= 2 }
    return f
}
func fmt(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

let lengthAtSpeed = song.length / speed
let lowest = song.notes.map(\.key).min()!, highest = song.notes.map(\.key).max()!
if info || dry {
    print("  \(path)")
    print("  \(song.notes.count) notes, \(fmt(song.length)) at the file's tempo, \(fmt(lengthAtSpeed)) at speed \(speed)")
    print("  range \(noteName(lowest)) to \(noteName(highest))" + (lowest < 43 ? " (notes below G2 are folded up an octave)" : ""))
    print("  tempo \(song.tempos.map { String(format: "%.0f", $0.bpm) }.prefix(6).joined(separator: ", "))\(song.tempos.count > 6 ? ", …" : "") bpm")
    for (i, name) in song.tracks.enumerated() {
        let n = song.notes.filter { $0.track == i }.count
        if n > 0 { print("  track \(i + 1): \(name), \(n) notes") }
    }
    if !song.markers.isEmpty {
        print("  \(song.markers.count) markers: " + song.markers.map { "\(fmt($0.at / speed)) \($0.name)" }.joined(separator: "; "))
    }
    // Polyphony: how often more than six notes sound at once (those frames lose their quietest notes).
    var maxPoly = 0, over = 0, frames = 0
    var t = 0.0
    while t < song.length {
        let p = song.notes.filter { $0.on <= t && $0.off > t }.count
        maxPoly = max(maxPoly, p); if p > 6 { over += 1 }; frames += 1
        t += 0.05
    }
    print("  up to \(maxPoly) notes at once; more than six in \(String(format: "%.1f", 100 * Double(over) / Double(max(1, frames))))% of the piece")
    if info { exit(0) }
}

if !dry { openMotor() }
signal(SIGINT) { _ in play([], ms: 1, level: 0); print("\n"); exit(0) }
signal(SIGTERM) { _ in exit(0) }

let hop = 0.008
func wallNow() -> Double { Double(mach_absolute_time()) / ticksPerSecond }
var noteLog: [String] = ["wall_s,song_s,event,key,name,hz,vel,off_song_s"]
var zero = wallNow()
func syncClicks() {
    for _ in 0..<3 {
        let at = wallNow() - zero
        noteLog.append(String(format: "%.4f,,click,,,1000,,", at))
        if !dry { play([(1000, 1)], ms: 12, level: 1) }
        usleep(250_000)
    }
}
if clicks { zero = wallNow(); syncClicks(); usleep(750_000) }   // clicks at 0, 0.25, 0.5; music at 1.5 s
let start = mach_absolute_time()
let musicStart = wallNow() - zero
let stopAt = seconds > 0 ? from + seconds : song.length + 0.5
var t = from
var next = 0                       // index of the first note not yet started
var live: [Note] = []
var frameCount = 0, droppedFrames = 0, peakTones = 0
print("  playing \(path)  (\(fmt(lengthAtSpeed)))  ctrl-c stops\n")
var lastLine = ""
while t < stopAt {
    while next < song.notes.count && song.notes[next].on <= t {
        let n = song.notes[next]
        live.append(n); next += 1
        if clicks { noteLog.append(String(format: "%.4f,%.4f,on,%d,%@,%.1f,%.2f,%.4f", wallNow() - zero, n.on, n.play + transpose, noteName(n.play + transpose), n.sendHz ?? hz(n.play), n.vel, n.off)) }
    }
    // Each note: a fade with time constant tau while held (the 4 ms frame is attack enough), a 40 ms release after.
    var tones: [(hz: Double, amp: Double)] = []
    // With --voices n, only the n highest notes sound; the rest are dropped the moment a higher one starts.
    var allowed: Set<Int>? = nil
    if voices > 0 { allowed = Set(live.map { $0.key }.sorted(by: >).prefix(voices)) }
    live.removeAll { n in
        if let allowed, !allowed.contains(n.key) { return true }
        let age = t - n.on
        var a = n.vel * exp(-age / tau)
        if t > n.off { a *= exp(-(t - n.off) / 0.04) }
        if a < 0.004 { return true }
        let f = n.sendHz ?? hz(n.play)
        tones.append((f, curve ? a * drive(f) : a))
        return false
    }
    tones.sort { $0.amp > $1.amp }
    if tones.count > 6 { droppedFrames += 1 }
    var picked = Array(tones.prefix(6))
    if bright {
        for tn in tones.prefix(6) where picked.count < 6 { let h = tn.hz * 2; if h <= 4000 { picked.append((h, tn.amp * 0.25)) } }
    }
    peakTones = max(peakTones, picked.count)
    let level = Float(min(1, picked.reduce(0) { $0 + $1.amp } * gain))
    // Frame length: about 8 ms (a motor call takes 4 ms, so 4 ms frames fall behind), but by default a whole number of periods of the loudest tone, so restarting
    // the sines each frame doesn't put a 250 Hz buzz under it.
    var frame = hop
    if sync, let top = picked.first { let period = 1 / top.hz; frame = max(1, (hop / period).rounded()) * period }
    if !dry { play(picked, ms: frame * 1000, level: level) }
    frameCount += 1
    if frameCount % 25 == 0 {
        let names = live.filter { t <= $0.off }.map { noteName($0.play + transpose) }.sorted()
        let marker = song.markers.last { $0.at <= t }?.name ?? ""
        let line = "  \(fmt(t / speed)) / \(fmt(lengthAtSpeed))   \(marker.padding(toLength: 34, withPad: " ", startingAt: 0))  \(names.joined(separator: " "))"
        if line != lastLine { print("\r\u{1b}[K" + line, terminator: ""); fflush(stdout); lastLine = line }
    }
    t += frame * speed
    if !dry {
        waitUntil(start + UInt64((t - from) / speed * ticksPerSecond))
        // If a motor call ran long, the wall clock is now ahead of t: skip ahead rather than play late.
        let wall = from + Double(mach_absolute_time() - start) / ticksPerSecond * speed
        if wall > t + 0.002 { t = wall }
    }
}
play([], ms: 1, level: 0)
if clicks {
    usleep(500_000); syncClicks()
    noteLog.insert(String(format: "# music from %.3f s of the file starts at %.4f s after the first click", from, musicStart), at: 0)
    try? noteLog.joined(separator: "\n").appending("\n").write(toFile: "clip-notes.csv", atomically: true, encoding: .utf8)
    print("\n\n  note log written to clip-notes.csv")
}
print("\n\n  done. \(frameCount) frames; more than six notes sounding in \(droppedFrames) of them.\n")
