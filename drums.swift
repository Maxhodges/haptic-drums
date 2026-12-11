// trackpad-drums · a six-track step sequencer played on a MacBook's Force Touch trackpad.
//
// Built on the same mechanism as nospeaker (github.com/os6/nospeaker): the trackpad's haptic motor is
// driven directly through MultitouchSupport, a private macOS framework, fast enough to make sound.
// Mute your Mac: everything you hear comes from the trackpad. The motor is never driven past its
// normal maximum.
//
//   trackpad-drums                    start playing preset 1
//   trackpad-drums --preset 3 --bpm 170
//   options: --bpm <80-150>  --preset <1-4>  --stopped  --external (a Magic Trackpad)  --help
//
// Keys:  arrows / hjkl  move          space  toggle step: off → hit → accent
//        p or return    play / stop   - +    tempo ±5     < >  tempo ±1
//        [ ]  sound of this track      , .    gain of this track
//        m  mute track   c  clear track   C  clear all   r  random pattern
//        1-4  presets    q  quit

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
    restoreTerminal()
    FileHandle.standardError.write("\n  trackpad-drums: \(message)\n\n".data(using: .utf8)!)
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
/// Sleeps until a moment on the clock, spinning only for the last ~1.5 ms.
func waitUntil(_ t: UInt64) {
    let margin = UInt64(0.0015 * ticksPerSecond)
    while true {
        let n = mach_absolute_time()
        if n >= t { return }
        if t - n > margin { usleep(useconds_t(Double(t - n - margin) / ticksPerSecond * 1e6)) }
    }
}

// MARK: - Terminal

var terminalTaken = false
var savedTermios = termios()
func out(_ s: String) { fputs(s, stdout); fflush(stdout) }
func takeTerminal() {
    guard !terminalTaken else { return }
    terminalTaken = true
    tcgetattr(STDIN_FILENO, &savedTermios)
    var t = savedTermios
    t.c_lflag &= ~tcflag_t(ICANON | ECHO)
    tcsetattr(STDIN_FILENO, TCSANOW, &t)
    out("\u{1B}[?1049h\u{1B}[?25l")
}
func restoreTerminal() {
    guard terminalTaken else { return }
    terminalTaken = false
    out("\u{1B}[0m\u{1B}[2J\u{1B}[H\u{1B}[?25h\u{1B}[?1049l")
    tcsetattr(STDIN_FILENO, TCSANOW, &savedTermios)
}
/// True when a byte is ready on stdin within `ms` milliseconds.
func waitForInput(ms: Int) -> Bool {
    var fds = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
    return poll(&fds, 1, Int32(ms)) > 0
}
/// One key: a character, or "up" / "down" / "left" / "right" / "esc".
func readKey() -> String? {
    var c: UInt8 = 0
    guard read(STDIN_FILENO, &c, 1) == 1 else { return nil }
    guard c == 27 else { return String(UnicodeScalar(c)) }
    guard waitForInput(ms: 30) else { return "esc" }
    var b: UInt8 = 0
    guard read(STDIN_FILENO, &b, 1) == 1, b == UInt8(ascii: "[") || b == UInt8(ascii: "O") else { return "esc" }
    var k: UInt8 = 0
    while waitForInput(ms: 30), read(STDIN_FILENO, &k, 1) == 1 { if (0x40...0x7E).contains(k) { break } }
    switch k {
    case UInt8(ascii: "A"): return "up"
    case UInt8(ascii: "B"): return "down"
    case UInt8(ascii: "C"): return "right"
    case UInt8(ascii: "D"): return "left"
    default: return "esc"
    }
}

// MARK: - The sequencer

let steps = 16
enum Voice: Int, CaseIterable {
    case kick, snare, hat, openHat, clap, tom
    var name: String {
        switch self {
        case .kick: return "kick"; case .snare: return "snare"; case .hat: return "hat"
        case .openHat: return "open hat"; case .clap: return "clap"; case .tom: return "tom"
        }
    }
}
struct Track {
    var steps = [Int](repeating: 0, count: 16)     // 0 off, 1 hit, 2 accent
    var muted = false
    var sound = 0                                  // index into sounds[voice]
    var gain = 1.0                                 // 0 … 1.5
}
let minBPM = 80.0, maxBPM = 150.0
struct State {
    var tracks = [Track](repeating: Track(), count: Voice.allCases.count)
    var bpm = 120.0
    var playing = true
    var cursorTrack = 0, cursorStep = 0
    var currentStep = -1
    var presetName = ""
    var version = 0
    var quit = false
}
let lock = NSLock()
var state = State()
func with<T>(_ f: (inout State) -> T) -> T { lock.lock(); defer { lock.unlock() }; return f(&state) }
var sigQuit = false

struct Preset { let name: String; let bpm: Double; let rows: [String] }   // rows in Voice order: . x X
let presets = [
    Preset(name: "house", bpm: 124, rows: [
        "X...X...X...X...", "................", "x...x...x...x...",
        "..x...x...x...x.", "....X.......X...", "..............x."]),
    Preset(name: "hip hop", bpm: 92, rows: [
        "X.........X..x..", "....X.......X...", "x.x.x.x.x.x.xxx.",
        "................", "................", "................"]),
    Preset(name: "drum & bass", bpm: 150, rows: [
        "X.........X.....", "....X.......X...", "x.x.x.x.x.x.x.x.",
        "......x.........", "................", ".............x.x"]),
    Preset(name: "techno", bpm: 132, rows: [
        "X...X...X...X...", "................", "..x...x...x...x.",
        "......x.......x.", "....X.......X...", "..........x....."]),
]
func load(_ p: Preset, into s: inout State) {
    for (i, row) in p.rows.enumerated() {
        s.tracks[i].steps = row.map { $0 == "X" ? 2 : $0 == "x" ? 1 : 0 }
        s.tracks[i].muted = false
    }
    s.bpm = p.bpm
    s.presetName = p.name
}
func randomize(_ s: inout State) {
    let density: [Double] = [0.3, 0.15, 0.55, 0.1, 0.12, 0.12]
    for v in Voice.allCases {
        for i in 0..<steps {
            var vel = Double.random(in: 0..<1) < density[v.rawValue] ? 1 : 0
            if v == .kick && i == 0 { vel = 2 }
            if v == .snare && (i == 4 || i == 12) { vel = 2 }
            if vel == 1 && Double.random(in: 0..<1) < 0.2 { vel = 2 }
            s.tracks[v.rawValue].steps[i] = vel
        }
    }
    s.presetName = "random"
}

// MARK: - The drum voices
// Each hit rings for a while; every few milliseconds its tones at that age are mixed into one actuation.
// Every voice has a few sounds to choose from ([ and ] on its row). A sound maps (age, velocity) to tones.

typealias Tones = [(hz: Double, amp: Double)]
struct Sound {
    let name: String
    let ring: Double                      // how long a hit lasts, in seconds
    let tones: (Double, Double) -> Tones  // (age, velocity)
}
func rnd(_ r: ClosedRange<Double>) -> Double { Double.random(in: r) }
func decay(_ age: Double, _ tau: Double) -> Double { exp(-age / tau) }
/// A pitch sweep: from `top` down toward `floor`, settling with time constant `tau`.
func sweep(_ age: Double, floor: Double, top: Double, tau: Double) -> Double { floor + (top - floor) * decay(age, tau) }

let kickSounds = [
    Sound(name: "punch", ring: 0.14) { age, v in
        [(sweep(age, floor: 150, top: 1000, tau: 0.018), 1.3 * v * decay(age, 0.05))]
    },
    Sound(name: "boom", ring: 0.3) { age, v in
        [(sweep(age, floor: 110, top: 520, tau: 0.03), 1.4 * v * decay(age, 0.12))]
    },
    Sound(name: "click", ring: 0.08) { age, v in
        let click: Double = 1.6 * v * decay(age, 0.012)
        let body: Double = 0.8 * v * decay(age, 0.04)
        return [(sweep(age, floor: 200, top: 2200, tau: 0.008), click), (180, body)]
    },
]
let snareSounds = [
    Sound(name: "crack", ring: 0.16) { age, v in
        let e: Double = v * decay(age, 0.045)
        return [(rnd(1300...3800), e * 0.55), (rnd(1300...3800), e * 0.45)]
    },
    Sound(name: "fat", ring: 0.2) { age, v in
        let e: Double = v * decay(age, 0.06)
        let body: Double = 0.9 * v * decay(age, 0.05)
        return [(rnd(900...2400), e * 0.5), (rnd(900...2400), e * 0.3), (sweep(age, floor: 190, top: 330, tau: 0.02), body)]
    },
    Sound(name: "tight", ring: 0.08) { age, v in
        let e: Double = 1.1 * v * decay(age, 0.025)
        return [(rnd(2000...4000), e * 0.5), (rnd(2000...4000), e * 0.5)]
    },
]
let hatSounds = [
    Sound(name: "tick", ring: 0.05) { age, v in
        [(3951, 0.55 * v * decay(age, 0.012))]
    },
    Sound(name: "sizzle", ring: 0.08) { age, v in
        let e: Double = 0.5 * v * decay(age, 0.02)
        return [(rnd(3200...4000), e * 0.5), (rnd(3200...4000), e * 0.5)]
    },
    Sound(name: "soft", ring: 0.06) { age, v in
        [(2800, 0.4 * v * decay(age, 0.015))]
    },
]
let openHatSounds = [
    Sound(name: "ride", ring: 0.3) { age, v in
        let e: Double = v * decay(age, 0.09)
        return [(3951, 0.4 * e), (rnd(2800...3900), 0.25 * e)]
    },
    Sound(name: "hiss", ring: 0.4) { age, v in
        let e: Double = 0.5 * v * decay(age, 0.12)
        return [(rnd(3000...4000), e * 0.5), (rnd(3000...4000), e * 0.5)]
    },
    Sound(name: "bell", ring: 0.4) { age, v in
        let e: Double = 0.5 * v * decay(age, 0.15)
        return [(3520, e * 0.55), (2637, e * 0.45)]
    },
]
let clapSounds = [
    Sound(name: "hands", ring: 0.2) { age, v in
        // Three quick bursts, then a tail: the sound of several hands.
        let gate: Double = age < 0.03 ? 0.5 + 0.5 * cos(age * 2 * .pi / 0.01) : 1.0
        let e: Double = 0.9 * v * gate * decay(age, 0.05)
        return [(rnd(1500...3200), e * 0.5), (rnd(1500...3200), e * 0.5)]
    },
    Sound(name: "snap", ring: 0.06) { age, v in
        let e: Double = 1.0 * v * decay(age, 0.02)
        return [(rnd(2000...3500), e)]
    },
    Sound(name: "room", ring: 0.35) { age, v in
        let gate: Double = age < 0.02 ? 0.5 + 0.5 * cos(age * 2 * .pi / 0.01) : 1.0
        let e: Double = 0.8 * v * gate * decay(age, 0.1)
        return [(rnd(1200...2800), e * 0.5), (rnd(1200...2800), e * 0.5)]
    },
]
let tomSounds = [
    Sound(name: "low", ring: 0.25) { age, v in
        [(sweep(age, floor: 190, top: 350, tau: 0.03), 1.1 * v * decay(age, 0.09))]
    },
    Sound(name: "mid", ring: 0.2) { age, v in
        [(sweep(age, floor: 300, top: 500, tau: 0.03), 1.0 * v * decay(age, 0.08))]
    },
    Sound(name: "high", ring: 0.16) { age, v in
        [(sweep(age, floor: 450, top: 700, tau: 0.025), 0.9 * v * decay(age, 0.06))]
    },
]
let sounds: [[Sound]] = [kickSounds, snareSounds, hatSounds, openHatSounds, clapSounds, tomSounds]

struct Hit { let voice: Voice; let sound: Int; let gain: Double; let t: Double; let vel: Double }
func tones(_ h: Hit, age: Double) -> Tones {
    let snd = sounds[h.voice.rawValue][h.sound]
    guard age < snd.ring else { return [] }
    return snd.tones(age, h.vel).map { ($0.hz, $0.amp * h.gain) }
}

func audioLoop() {
    var ringing: [Hit] = []
    var start = mach_absolute_time()
    var t = 0.0, step = 0, nextStepAt = 0.0
    var wasPlaying = false
    while !with({ $0.quit }) && !sigQuit {
        let (playing, bpm) = with { ($0.playing, $0.bpm) }
        if !playing {
            if wasPlaying { wasPlaying = false; ringing.removeAll(); with { $0.currentStep = -1; $0.version += 1 } }
            usleep(5000)
            continue
        }
        if !wasPlaying { wasPlaying = true; start = mach_absolute_time(); t = 0; step = 0; nextStepAt = 0 }
        if t >= nextStepAt - 0.0005 {
            let hits = with { s -> [Hit] in
                s.currentStep = step; s.version += 1
                return Voice.allCases.compactMap { v in
                    let tr = s.tracks[v.rawValue], vel = tr.steps[step]
                    guard vel > 0, !tr.muted, tr.gain > 0 else { return nil }
                    return Hit(voice: v, sound: tr.sound, gain: tr.gain, t: t, vel: vel == 2 ? 1 : 0.6)
                }
            }
            ringing += hits
            step = (step + 1) % steps
            nextStepAt += 15 / bpm          // one sixteenth
        }
        ringing.removeAll { t - $0.t > 0.5 }
        var mix: Tones = []
        for h in ringing { mix += tones(h, age: t - h.t) }
        var frame = 0.004                   // retrigger every 4 ms, or sooner to land the next step on time
        let dt = nextStepAt - t
        if dt > 0.0035, dt < frame { frame = dt }
        mix.sort { $0.amp > $1.amp }
        let use = Array(mix.prefix(6))
        let total = use.reduce(0) { $0 + $1.amp }
        if total > 0.01 { play(use, ms: frame * 1000, level: Float(min(1, total))) }
        t += frame
        waitUntil(start + UInt64(t * ticksPerSecond))
    }
}

// MARK: - The screen

func render(_ s: State) -> String {
    let dim = "\u{1B}[2m", bold = "\u{1B}[1m", inv = "\u{1B}[7m", off = "\u{1B}[0m"
    var o = "\u{1B}[H\u{1B}[2J\n"
    o += "  \(bold)TRACKPAD DRUMS\(off)   \(Int(s.bpm.rounded())) bpm   \(s.playing ? "▶ playing" : "■ stopped")   \(dim)\(s.presetName)\(off)\n\n"
    o += "               "
    for i in 0..<steps { o += (i % 4 == 0 && i > 0 ? " " : "") + String(format: "%3d", i + 1) }
    o += "    \(dim)sound    gain\(off)\n"
    for v in Voice.allCases {
        let tr = s.tracks[v.rawValue]
        var name = v.name
        while name.count < 10 { name += " " }
        o += "  \(tr.muted ? dim : "")\(v.rawValue + 1) \(name)\(off) "
        for i in 0..<steps {
            if i % 4 == 0 && i > 0 { o += " " }
            let vel = tr.steps[i]
            let glyph = vel == 0 ? "·" : vel == 1 ? "●" : "◆"
            let cursor = v.rawValue == s.cursorTrack && i == s.cursorStep
            var cell = cursor ? "[\(glyph)]" : " \(glyph) "
            if i == s.currentStep { cell = inv + cell + off }
            else if tr.muted { cell = dim + cell + off }
            else if vel == 2 { cell = bold + cell + off }
            o += cell
        }
        var sname = sounds[v.rawValue][tr.sound].name
        while sname.count < 8 { sname += " " }
        let bars = Int((tr.gain * 10).rounded())
        let gainBar = String(repeating: "▮", count: bars) + String(repeating: "▯", count: max(0, 15 - bars))
        let selected = v.rawValue == s.cursorTrack
        o += "    \(selected ? bold : dim)\(sname) \(gainBar) \(Int((tr.gain * 100).rounded()))%\(off)"
        o += tr.muted ? "  \(dim)muted\(off)\n" : "\n"
    }
    o += "\n  \(dim)arrows move · space toggles (· ● ◆) · p play/stop · - + tempo ±5 · < > tempo ±1 (\(Int(minBPM))-\(Int(maxBPM)))\n"
    o += "  [ ] sound · , . gain · m mute · c clear track · C clear all · r random · 1-4 presets · q quit\n\n"
    o += "  mute your Mac: every sound comes from the trackpad.\(off)\n"
    return o
}

// MARK: - Main

var args = Array(CommandLine.arguments.dropFirst())
var bpmArg: Double?
var presetArg = 0
var startStopped = false
func number(after flag: String, _ range: ClosedRange<Double>) -> Double {
    guard let v = args.first.flatMap(Double.init), range.contains(v) else {
        fail("\(flag) needs a number from \(Int(range.lowerBound)) to \(Int(range.upperBound)).")
    }
    args.removeFirst()
    return v
}
while !args.isEmpty {
    let a = args.removeFirst()
    switch a {
    case "--bpm": bpmArg = number(after: a, minBPM...maxBPM)
    case "--preset": presetArg = Int(number(after: a, 1...Double(presets.count))) - 1
    case "--stopped": startStopped = true
    case "--external": preferExternal = true
    case "--help", "-h":
        print("""
        trackpad-drums: a six-track step sequencer on the trackpad's haptic motor. Mute your Mac first.

          trackpad-drums [--bpm <\(Int(minBPM))-\(Int(maxBPM))>] [--preset <1-\(presets.count)>] [--stopped] [--external]

          presets: \(presets.enumerated().map { "\($0.offset + 1) \($0.element.name)" }.joined(separator: ", "))

          keys: arrows/hjkl move · space toggles a step (off → hit → accent) · p play/stop
                - + tempo ±5 · < > tempo ±1 · [ ] sound of the track · , . gain of the track
                m mute track · c clear track · C clear all · r random pattern · 1-\(presets.count) presets · q quit

          sounds: \(Voice.allCases.map { v in v.name + ": " + sounds[v.rawValue].map { $0.name }.joined(separator: "/") }.joined(separator: " · "))
        """)
        exit(0)
    default: fail("unknown option \(a). See --help.")
    }
}

openMotor()
with { s in
    load(presets[presetArg], into: &s)
    if let bpmArg { s.bpm = bpmArg }
    s.playing = !startStopped
}
signal(SIGINT) { _ in sigQuit = true }
signal(SIGTERM) { _ in sigQuit = true }
takeTerminal()

let audio = Thread { audioLoop() }
audio.qualityOfService = .userInteractive
audio.start()
let screen = Thread {
    var last = -1
    while !with({ $0.quit }) && !sigQuit {
        let s = with { $0 }
        if s.version != last { last = s.version; out(render(s)) }
        usleep(16_000)
    }
}
screen.start()

while !with({ $0.quit }) && !sigQuit {
    guard waitForInput(ms: 50), let key = readKey() else { continue }
    with { s in
        let n = Voice.allCases.count
        switch key {
        case "q", "esc": s.quit = true
        case "up", "k": s.cursorTrack = (s.cursorTrack + n - 1) % n
        case "down", "j", "\t": s.cursorTrack = (s.cursorTrack + 1) % n
        case "left", "h": s.cursorStep = (s.cursorStep + steps - 1) % steps
        case "right", "l": s.cursorStep = (s.cursorStep + 1) % steps
        case " ": s.tracks[s.cursorTrack].steps[s.cursorStep] = (s.tracks[s.cursorTrack].steps[s.cursorStep] + 1) % 3
        case "p", "\r", "\n": s.playing.toggle()
        case "-", "_": s.bpm = max(minBPM, s.bpm - 5)
        case "+", "=": s.bpm = min(maxBPM, s.bpm + 5)
        case "<": s.bpm = max(minBPM, s.bpm - 1)
        case ">": s.bpm = min(maxBPM, s.bpm + 1)
        case "[": let n = sounds[s.cursorTrack].count; s.tracks[s.cursorTrack].sound = (s.tracks[s.cursorTrack].sound + n - 1) % n
        case "]": let n = sounds[s.cursorTrack].count; s.tracks[s.cursorTrack].sound = (s.tracks[s.cursorTrack].sound + 1) % n
        case ",": s.tracks[s.cursorTrack].gain = max(0, (s.tracks[s.cursorTrack].gain * 10 - 1).rounded() / 10)
        case ".": s.tracks[s.cursorTrack].gain = min(1.5, (s.tracks[s.cursorTrack].gain * 10 + 1).rounded() / 10)
        case "m": s.tracks[s.cursorTrack].muted.toggle()
        case "c": s.tracks[s.cursorTrack].steps = [Int](repeating: 0, count: steps)
        case "C": for i in 0..<n { s.tracks[i].steps = [Int](repeating: 0, count: steps) }; s.presetName = ""
        case "r": randomize(&s)
        case "1", "2", "3", "4", "5", "6", "7", "8", "9":
            if let i = Int(key), i <= presets.count { load(presets[i - 1], into: &s) }
        default: return
        }
        s.version += 1
    }
}
with { $0.quit = true }
usleep(80_000)
restoreTerminal()
if let motor { _ = actuatorClose?(motor) }
print("trackpad-drums: bye.")
