// haptic-gen · a random sound generator for a MacBook's Force Touch trackpad, for recording batches of raw
// material. Mute your Mac: everything you hear comes from the trackpad, and record it with a contact mic on
// the glass and an air mic, as two channels of one file; analysis/slice.py cuts the recording into one WAV a
// sound from the CSV this writes.
//
// In a DAW you make an excitation and colour it with filters, resonators and reverb. Here the plate is the
// filter, the resonator and the reverb (modes near 330, 390, 1080, 1250, 1540 and 1920 Hz, each ringing about
// half a second), so this makes excitations and decides, per sound, how they sit against the modes. Nothing
// changes faster than one frame (8 ms), so there is no audio-rate FM; frame-rate modulation is fine, and an
// FM-like spectrum is simply set as six inharmonic partials.
//
//   haptic-gen --batch 60 --seed 7 [--class click,tone] [--gap 1.5]
//   haptic-gen --batch 20 --seed 9 --long      the long classes only (swell, gate, wash), 4 to 20 s each
//         three sync clicks (12 ms of 1 kHz, 250 ms apart, as haptic-midi --clicks), a second later the
//         sounds with a gap between them (default 1.5 s, longer than the plate's ring), then the closing
//         clicks; writes gen-<seed>.csv: index, class, seed, start (seconds after the first click), duration,
//         and the parameters as key=value pairs. Prints each sound as it plays.
//   haptic-gen --class tone --seed 123        replay one sound: the same class and seed always give the same frames
//   haptic-gen --mutate 123 --class tone --amount 0.1 [--batch 8]
//         variations of a favourite: every random draw moved by up to ±amount. --variation <n> replays one.
//   options: --dry (list, don't play; the CSV is still written, with planned times)  --help
//            --external   play through a Magic Trackpad: its own modes (250, 740, 968, 1130, 1709 and 2126 Hz; it
//                         is loud from 100 to 320 Hz and fades above 2.2 kHz) and a master level of 0.3, since full
//                         drive on it is painfully loud
//            --level <0-1>  master level over every frame and the sync clicks (default 1, or 0.3 with --external);
//                         the CSV records pad= and master= on every row, so a batch can be replayed exactly
//
// Classes: click (1 to 3 frames, on a plate mode or deliberately between two), tone (0.2 to 2 s, attack and
// release, harmonic or inharmonic partials, vibrato, drift), sweep (log sweep, 0.2 to 4 s, either direction,
// curved, fades, an optional stall on a mode), ratchet (a train of bursts whose rate accelerates, slows or
// swells between 4 and 60 a second, where it turns into a pitch), texture (a random frequency every frame
// within a band, a density of frames that sound). Short things are loud, long things softer: the plate's
// response changes a lot with drive. The long classes, not in a batch unless asked for: swell (a tone of 4 to
// 20 s with seconds of attack and release and a slow undulation), gate (a tone chopped 2 to 16 times a second,
// speeding up or slowing, hard or soft edged), wash (a texture of 5 to 20 s whose density and band rise and
// fall).
//
// A sound is a list of frames, each up to six (hz, amp) partials and a level 0…1. The amplitudes are only the
// balance between partials (the framework normalises them to add up to 1); the level is the volume and it is
// never pushed past 1. Frames are a whole number of periods of the loudest partial, at least 8 ms, with
// wall-clock scheduling, as in haptic-sweep. No drive curve.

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
    FileHandle.standardError.write("\n  haptic-gen: \(message)\n\n".data(using: .utf8)!)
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
func waitUntil(_ t: UInt64) {
    let margin = UInt64(0.0015 * ticksPerSecond)
    while true {
        let n = mach_absolute_time()
        if n >= t { return }
        if t - n > margin { usleep(useconds_t(Double(t - n - margin) / ticksPerSecond * 1e6)) }
    }
}
/// One motor call takes about 4 ms (sometimes 9), so frames are at least 8 ms: a whole number of periods.
func frameLength(_ hz: Double) -> Double {
    let p = 1 / max(hz, 1)
    return max(1, (0.008 / p).rounded(.up)) * p
}

// MARK: - Random numbers that stay the same across runs and Swift versions (SplitMix64)

struct Rng {
    var state: UInt64
    var mutationState: UInt64 = 0, amount = 0.0     // --mutate: every draw moved by up to ±amount, from a second stream
    init(_ seed: UInt64) { state = seed }
    static func step(_ state: inout UInt64) -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func next() -> UInt64 { Rng.step(&state) }
    /// 0 up to 1.
    mutating func unit() -> Double {
        let u = Double(next() >> 11) / 9007199254740992
        guard amount > 0 else { return u }
        let m = Double(Rng.step(&mutationState) >> 11) / 9007199254740992
        return min(1, max(0, u + (m * 2 - 1) * amount))
    }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * unit() }
    mutating func logRange(_ a: Double, _ b: Double) -> Double { a * pow(b / a, unit()) }
    mutating func int(_ a: Int, _ b: Int) -> Int { min(b, a + Int(unit() * Double(b - a + 1))) }
    mutating func chance(_ p: Double) -> Bool { unit() < p }
    mutating func pick<T>(_ xs: [T]) -> T { xs[int(0, xs.count - 1)] }
}

// MARK: - Sounds

typealias Tones = [(hz: Double, amp: Double)]
struct Frame { var tones: Tones; var level: Double; var ms: Double }
struct Sound {
    let cls: String
    let seed: UInt64
    var params: [(String, String)] = []
    var frames: [Frame] = []
    var duration: Double { frames.reduce(0) { $0 + $1.ms } / 1000 }
    var paramText: String { params.map { "\($0.0)=\($0.1)" }.joined(separator: " ") }
}
let builtInModes: [Double] = [330, 390, 1080, 1250, 1540, 1920]
let magicModes: [Double] = [250, 740, 968, 1130, 1709, 2126]     // measured with haptic-sweep on a Magic Trackpad
var modes = builtInModes
var master = 1.0                                                   // multiplies every level sent to the motor
let classes = ["click", "tone", "sweep", "ratchet", "texture"]          // a batch's default: the short ones
let longClasses = ["swell", "gate", "wash"]                              // --long, or name them with --class
let allClasses = classes + longClasses
func fmt(_ x: Double, _ d: Int = 2) -> String { String(format: "%.\(d)f", x) }
func clampHz(_ x: Double) -> Double { min(4000, max(100, x)) }

/// A frame for these partials: as long as a whole number of periods of the loudest one, at least 8 ms.
func frame(_ tones: Tones, level: Double) -> Frame {
    let loudest = tones.max { $0.amp < $1.amp }?.hz ?? 1000
    return Frame(tones: tones.map { (clampHz($0.hz), $0.amp) }, level: min(1, max(0, level)), ms: frameLength(clampHz(loudest)) * 1000)
}
/// Walks time in frames: `body` gets the time at the start of each frame (seconds) and returns its partials
/// and level; nil is a silent frame of 8 ms.
func walk(_ seconds: Double, _ body: (Double) -> (Tones, Double)?) -> [Frame] {
    var out: [Frame] = []
    var t = 0.0
    while t < seconds {
        if let (tones, level) = body(t), !tones.isEmpty, level > 0.005 {
            let f = frame(tones, level: level)
            out.append(f)
            t += f.ms / 1000
        } else {
            out.append(Frame(tones: [], level: 0, ms: 8))
            t += 0.008
        }
    }
    return out
}
/// A linear attack, a hold, and an exponential release over `seconds`.
func envelope(_ t: Double, attack: Double, release: Double, seconds: Double) -> Double {
    let a = attack > 0 ? min(1, t / attack) : 1
    let r = t > seconds - release ? exp(-(t - (seconds - release)) / (release / 4)) : 1
    return a * r
}
/// Pick a frequency on a plate mode, or deliberately between two; says which.
func place(_ r: inout Rng, lo: Double = 300, hi: Double = 2000) -> (hz: Double, where: String) {
    let inRange = modes.filter { $0 >= lo && $0 <= hi }
    if r.chance(0.5), !inRange.isEmpty { return (r.pick(inRange), "mode") }
    let i = r.int(0, modes.count - 2)
    return (sqrt(modes[i] * modes[i + 1]) * r.range(0.93, 1.07), "between")
}

/// click: one to three frames, on a mode or between modes, a small pitch drop frame to frame.
func makeClick(_ r: inout Rng, _ s: inout Sound) {
    let p = place(&r)
    let n = r.int(1, 3)
    let level = r.range(0.6, 1)
    let drop = r.range(0, 0.3)
    let octave = r.chance(0.3) ? r.range(0.2, 0.6) : 0
    s.params = [("where", p.where), ("hz", fmt(p.hz, 0)), ("frames", "\(n)"), ("level", fmt(level)), ("drop", fmt(drop)), ("octave", fmt(octave))]
    var hz = p.hz
    for i in 0..<n {
        var tones: Tones = [(hz, 1)]
        if octave > 0 { tones.append((hz * 2, octave)) }
        s.frames.append(frame(tones, level: level * (1 - 0.15 * Double(i))))
        hz *= 1 - drop
    }
}

/// tone: a held note, harmonic or inharmonic partials, vibrato and drift, with attack and release.
func makeTone(_ r: inout Rng, _ s: inout Sound) {
    let seconds = r.logRange(0.2, 2)
    let base = r.logRange(120, 1500)
    let attack = r.logRange(0.005, min(0.2, seconds / 2))
    let release = r.logRange(0.02, min(0.8, seconds / 2))
    let inharmonic = r.chance(0.5)
    let index = inharmonic ? r.range(0.3, 2.5) : 0         // FM-like: sidebands at 1 ± k × index
    let count = r.int(2, 6)
    let tilt = r.range(0.3, 0.9)                            // each partial this much of the one below
    let vibDepth = r.chance(0.6) ? r.range(0.003, 0.03) : 0
    let vibRate = r.range(2, 8)
    let drift = r.range(-0.03, 0.03)
    let level = r.range(0.35, 0.9) * (1 - 0.3 * (seconds - 0.2) / 1.8)
    var ratios: [Double] = [1]
    for k in 1..<count { ratios.append(inharmonic ? abs(1 + Double((k + 1) / 2) * (k % 2 == 1 ? index : -index)) : Double(k + 1)) }
    ratios = ratios.filter { base * $0 >= 100 && base * $0 <= 4000 }
    if ratios.isEmpty { ratios = [1] }
    s.params = [("seconds", fmt(seconds)), ("hz", fmt(base, 1)), ("partials", inharmonic ? "inharmonic" : "harmonic"),
                ("index", fmt(index)), ("count", "\(ratios.count)"), ("tilt", fmt(tilt)), ("attack", fmt(attack, 3)),
                ("release", fmt(release, 3)), ("vibrato", fmt(vibDepth, 3)), ("rate", fmt(vibRate, 1)), ("drift", fmt(drift, 3)), ("level", fmt(level))]
    s.frames = walk(seconds) { t in
        let f = base * (1 + drift * t / seconds) * (1 + vibDepth * sin(2 * .pi * vibRate * t))
        var amp = 1.0
        var tones: Tones = []
        for ratio in ratios { tones.append((f * ratio, amp)); amp *= tilt }
        return (tones, level * envelope(t, attack: attack, release: release, seconds: seconds))
    }
}

/// sweep: a log sweep either way, curved, faded, sometimes stalling on a mode on the way.
func makeSweep(_ r: inout Rng, _ s: inout Sound) {
    let seconds = r.logRange(0.2, 4)
    var from = r.logRange(100, 3000), to = r.logRange(100, 3000)
    if abs(log(to / from)) < 0.3 { to = from * (r.chance(0.5) ? 2.5 : 0.4) }
    from = clampHz(from); to = clampHz(to)
    let curve = r.logRange(0.5, 2)                            // >1 lingers at the start, <1 at the end
    let fadeIn = r.pick(["none", "linear", "slow"]), fadeOut = r.pick(["none", "linear", "slow"])
    let fadeLen = r.range(0.05, 0.4)                          // of the duration
    let lo = min(from, to), hi = max(from, to)
    let candidates = modes.filter { $0 > lo * 1.1 && $0 < hi / 1.1 }
    let stallAt = r.chance(0.4) && !candidates.isEmpty ? r.pick(candidates) : 0
    let stallFor = r.logRange(0.05, 0.3)
    let level = r.range(0.5, 1) * (1 - 0.3 * (seconds - 0.2) / 3.8)
    s.params = [("seconds", fmt(seconds)), ("from", fmt(from, 0)), ("to", fmt(to, 0)), ("curve", fmt(curve)),
                ("fadein", fadeIn), ("fadeout", fadeOut), ("fade", fmt(fadeLen)), ("stall", fmt(stallAt, 0)), ("stallfor", fmt(stallFor)), ("level", fmt(level))]
    // The stall splits the sweep: before it, the stall, after it. Time inside the sweep excludes the stall.
    let sweepSeconds = seconds - (stallAt > 0 ? stallFor : 0)
    let stallX = stallAt > 0 ? log(stallAt / from) / log(to / from) : 2    // where along the sweep (0…1)
    let stallT = pow(stallX, 1 / curve) * sweepSeconds
    s.frames = walk(seconds) { t in
        var u = t
        if stallAt > 0 && t >= stallT { u = t < stallT + stallFor ? stallT : t - stallFor }
        let x = pow(min(1, u / sweepSeconds), curve)
        let hz = from * pow(to / from, x)
        var env = 1.0
        let fi = fadeLen * seconds, fo = fadeLen * seconds
        if fadeIn != "none" && t < fi { let y = t / fi; env *= fadeIn == "slow" ? y * y : y }
        if fadeOut != "none" && t > seconds - fo { let y = (seconds - t) / fo; env *= fadeOut == "slow" ? y * y : y }
        return ([(hz, 1)], level * env)
    }
}

/// ratchet: bursts whose rate accelerates, slows or swells between 4 and 60 a second, where they fuse into a
/// pitch; pitch and level follow trajectories of their own.
func makeRatchet(_ r: inout Rng, _ s: inout Sound) {
    let seconds = r.logRange(0.3, 3)
    let shape = r.pick(["accelerating", "decelerating", "swelling"])
    let rateLo = r.logRange(4, 12), rateHi = r.logRange(25, 62)
    let hz0 = r.logRange(200, 2000)
    let pitchShape = r.pick(["flat", "rising", "falling"])
    let pitchSpan = r.logRange(1.2, 2.5)
    let levelShape = r.pick(["flat", "crescendo", "decrescendo"])
    let burstMs = r.pick([8.0, 8.0, 16.0])
    let level = r.range(0.5, 1) * (1 - 0.25 * (seconds - 0.3) / 2.7)
    s.params = [("seconds", fmt(seconds)), ("shape", shape), ("ratelo", fmt(rateLo, 1)), ("ratehi", fmt(rateHi, 1)), ("hz", fmt(hz0, 0)),
                ("pitch", pitchShape), ("span", fmt(pitchSpan)), ("levelshape", levelShape), ("burst", fmt(burstMs, 0)), ("level", fmt(level))]
    func rate(_ x: Double) -> Double {       // bursts per second at x = 0…1 of the sound, straight in log rate
        switch shape {
        case "accelerating": return rateLo * pow(rateHi / rateLo, x)
        case "decelerating": return rateHi * pow(rateLo / rateHi, x)
        default: return rateLo * pow(rateHi / rateLo, 1 - abs(2 * x - 1))
        }
    }
    // Burst start times by integrating the rate in 1 ms steps.
    var starts: [Double] = []
    var phase = 1.0, t = 0.0
    while t < seconds {
        phase += rate(t / seconds) * 0.001
        if phase >= 1 { starts.append(t); phase -= 1 }
        t += 0.001
    }
    var next = 0
    s.frames = walk(seconds) { t in
        while next < starts.count && starts[next] + burstMs / 1000 <= t { next += 1 }
        guard next < starts.count, starts[next] <= t + 0.004 else { return nil }
        let x = t / seconds
        let hz = pitchShape == "flat" ? hz0 : pitchShape == "rising" ? hz0 * pow(pitchSpan, x) : hz0 * pow(pitchSpan, -x)
        let l = levelShape == "flat" ? 1 : levelShape == "crescendo" ? 0.3 + 0.7 * x : 1 - 0.7 * x
        return ([(hz, 1)], level * l)
    }
}

/// texture: a random frequency every frame within a band, with a density of frames that sound.
func makeTexture(_ r: inout Rng, _ s: inout Sound) {
    let seconds = r.logRange(0.3, 2)
    let center = r.logRange(200, 2500)
    let width = r.logRange(1.1, 4)                           // band = center ÷ width … center × width
    let density = r.range(0.2, 1)
    let partials = r.int(1, 3)
    let attack = r.logRange(0.01, seconds / 3), release = r.logRange(0.05, seconds / 2)
    let level = r.range(0.3, 0.8) * (1 - 0.25 * (seconds - 0.3) / 1.7)
    s.params = [("seconds", fmt(seconds)), ("center", fmt(center, 0)), ("width", fmt(width)), ("density", fmt(density)),
                ("partials", "\(partials)"), ("attack", fmt(attack, 3)), ("release", fmt(release, 3)), ("level", fmt(level))]
    var g = Rng(s.seed ^ 0xA5A5_A5A5)                         // the grains' own stream, so mutation moves the macros, not every grain
    s.frames = walk(seconds) { t in
        guard g.chance(density) else { return nil }
        var tones: Tones = []
        for i in 0..<partials { tones.append((center * pow(width, g.range(-1, 1)), i == 0 ? 1 : g.range(0.2, 0.7))) }
        return (tones, level * envelope(t, attack: attack, release: release, seconds: seconds))
    }
}

/// swell: a long tone, 4 to 20 s, that takes seconds to arrive and seconds to leave, with a slow undulation
/// on top so it never stands still. The undertow.
func makeSwell(_ r: inout Rng, _ s: inout Sound) {
    let seconds = r.logRange(4, 20)
    let base = r.logRange(120, 1200)
    let attack = r.logRange(1, min(8, seconds / 2))
    let release = r.logRange(1, min(8, seconds / 2))
    let inharmonic = r.chance(0.4)
    let index = inharmonic ? r.range(0.3, 2.5) : 0
    let count = r.int(1, 5)
    let tilt = r.range(0.3, 0.8)
    let vibDepth = r.chance(0.5) ? r.range(0.002, 0.015) : 0
    let vibRate = r.logRange(0.2, 2)
    let drift = r.range(-0.06, 0.06)
    let undulate = r.chance(0.7) ? r.range(0.1, 0.5) : 0        // level dips this deep, slowly
    let undRate = r.logRange(0.05, 0.4)
    let level = r.range(0.25, 0.6)
    var ratios: [Double] = [1]
    for k in 1..<count { ratios.append(inharmonic ? abs(1 + Double((k + 1) / 2) * (k % 2 == 1 ? index : -index)) : Double(k + 1)) }
    ratios = ratios.filter { base * $0 >= 100 && base * $0 <= 4000 }
    if ratios.isEmpty { ratios = [1] }
    s.params = [("seconds", fmt(seconds, 1)), ("hz", fmt(base, 1)), ("partials", inharmonic ? "inharmonic" : "harmonic"),
                ("index", fmt(index)), ("count", "\(ratios.count)"), ("tilt", fmt(tilt)), ("attack", fmt(attack)),
                ("release", fmt(release)), ("vibrato", fmt(vibDepth, 3)), ("rate", fmt(vibRate, 2)), ("drift", fmt(drift, 3)),
                ("undulate", fmt(undulate)), ("undrate", fmt(undRate, 2)), ("level", fmt(level))]
    s.frames = walk(seconds) { t in
        let f = base * (1 + drift * t / seconds) * (1 + vibDepth * sin(2 * .pi * vibRate * t))
        var amp = 1.0
        var tones: Tones = []
        for ratio in ratios { tones.append((f * ratio, amp)); amp *= tilt }
        let und = 1 - undulate * (0.5 - 0.5 * cos(2 * .pi * undRate * t))
        return (tones, level * und * envelope(t, attack: attack, release: release, seconds: seconds))
    }
}

/// gate: a tone chopped by a rhythmic gate, 2 to 16 a second, that can speed up or slow down over the
/// sound; the edges hard or soft, the gate closing fully or part way, all under a slow envelope. A trance
/// gate, which on the plate is a tremolo of its ring.
func makeGate(_ r: inout Rng, _ s: inout Sound) {
    let seconds = r.logRange(2, 12)
    let base = r.logRange(150, 1500)
    let count = r.int(1, 4)
    let tilt = r.range(0.3, 0.8)
    let rate = r.logRange(2, 16)                               // gates a second, at the start
    let ramp = r.chance(0.5) ? r.logRange(0.5, 2) : 1          // rate at the end ÷ rate at the start
    let duty = r.range(0.1, 0.9)                               // the open part of each gate period
    let depth = r.chance(0.7) ? 1 : r.range(0.4, 0.9)          // 1 closes fully
    let edge = r.pick(["hard", "soft"])
    let attack = r.logRange(0.2, min(3, seconds / 3)), release = r.logRange(0.2, min(4, seconds / 2))
    let level = r.range(0.3, 0.8)
    var ratios: [Double] = [1]
    for k in 1..<count { ratios.append(Double(k + 1)) }
    ratios = ratios.filter { base * $0 <= 4000 }
    s.params = [("seconds", fmt(seconds, 1)), ("hz", fmt(base, 1)), ("count", "\(ratios.count)"), ("tilt", fmt(tilt)),
                ("gaterate", fmt(rate, 1)), ("ramp", fmt(ramp)), ("duty", fmt(duty)), ("depth", fmt(depth)), ("edge", edge),
                ("attack", fmt(attack)), ("release", fmt(release)), ("level", fmt(level))]
    s.frames = walk(seconds) { t in
        var amp = 1.0
        var tones: Tones = []
        for ratio in ratios { tones.append((base * ratio, amp)); amp *= tilt }
        // Gate phase: the rate glides from rate to rate × ramp, so the phase is its integral.
        let x = t / seconds
        let cycles = ramp == 1 ? rate * t : rate * seconds * (pow(ramp, x) - 1) / log(ramp)
        let ph = cycles - floor(cycles)
        var open = ph < duty ? 1.0 : 0.0
        if edge == "soft" {                                    // a raised-cosine rise and fall inside the open part
            let e = min(0.15, duty / 2)                        // the fraction of a period each edge takes
            if ph < e { open = 0.5 - 0.5 * cos(.pi * ph / e) }
            else if ph > duty - e && ph < duty { open = 0.5 + 0.5 * cos(.pi * (ph - (duty - e)) / e) }
        }
        let g = 1 - depth * (1 - open)
        return (tones, level * g * envelope(t, attack: attack, release: release, seconds: seconds))
    }
}

/// wash: a long texture, 5 to 20 s, whose density and band rise and fall once or twice over its length,
/// with a slow attack and release. Foam heard from a distance.
func makeWash(_ r: inout Rng, _ s: inout Sound) {
    let seconds = r.logRange(5, 20)
    let center = r.logRange(200, 2000)
    let width = r.logRange(1.5, 4)
    let densityLo = r.range(0.02, 0.3), densityHi = r.range(0.4, 1)
    let cycles = r.pick([1, 1, 2])                               // humps of density over the sound
    let centerDrift = r.range(-1, 1)                             // octaves, start to end
    let partials = r.int(1, 3)
    let attack = r.logRange(0.5, min(4, seconds / 3)), release = r.logRange(1, min(5, seconds / 2))
    let level = r.range(0.25, 0.6)
    s.params = [("seconds", fmt(seconds, 1)), ("center", fmt(center, 0)), ("width", fmt(width)), ("densitylo", fmt(densityLo)),
                ("densityhi", fmt(densityHi)), ("cycles", "\(cycles)"), ("centerdrift", fmt(centerDrift)), ("partials", "\(partials)"),
                ("attack", fmt(attack)), ("release", fmt(release)), ("level", fmt(level))]
    var g = Rng(s.seed ^ 0xA5A5_A5A5)
    s.frames = walk(seconds) { t in
        let hump = pow(sin(.pi * Double(cycles) * t / seconds), 2)
        let density = densityLo + (densityHi - densityLo) * hump
        guard g.chance(density) else { return nil }
        let c = center * pow(2, centerDrift * t / seconds)
        var tones: Tones = []
        for i in 0..<partials { tones.append((c * pow(width, g.range(-1, 1)), i == 0 ? 1 : g.range(0.2, 0.7))) }
        return (tones, level * envelope(t, attack: attack, release: release, seconds: seconds))
    }
}

/// The sound for a class and seed, with --mutate's variation if any.
func make(_ cls: String, seed: UInt64, mutation: (seed: UInt64, amount: Double)? = nil) -> Sound {
    var r = Rng(seed)
    if let m = mutation { r.mutationState = m.seed; r.amount = m.amount }
    var s = Sound(cls: cls, seed: seed)
    switch cls {
    case "click": makeClick(&r, &s)
    case "tone": makeTone(&r, &s)
    case "sweep": makeSweep(&r, &s)
    case "ratchet": makeRatchet(&r, &s)
    case "texture": makeTexture(&r, &s)
    case "swell": makeSwell(&r, &s)
    case "gate": makeGate(&r, &s)
    case "wash": makeWash(&r, &s)
    default: fail("no class called \(cls). Classes: \(allClasses.joined(separator: ", ")).")
    }
    return s
}

// MARK: - Playing

let start = mach_absolute_time()
func now() -> Double { Double(mach_absolute_time() - start) / ticksPerSecond }
var t = 0.0
var dry = false
/// Plays a sound's frames on the wall clock from the current t; returns when it is over.
func playSound(_ s: Sound) {
    for f in s.frames {
        if !dry && f.level > 0 && !f.tones.isEmpty { play(f.tones, ms: f.ms, level: Float(f.level * master)) }
        t += f.ms / 1000
        if !dry { waitUntil(start + UInt64(t * ticksPerSecond)); t = max(t, now()) }
    }
}
func silence(_ seconds: Double) {
    t += seconds
    if !dry { waitUntil(start + UInt64(t * ticksPerSecond)); t = max(t, now()) }
}
/// Three 12 ms bursts of 1 kHz, 250 ms apart, exactly as haptic-midi --clicks sends them.
func syncClicks() {
    for i in 0..<3 {
        if !dry { play([(1000, 1)], ms: 12, level: Float(master)) }
        if i < 2 { silence(0.25) }
    }
}

// MARK: - Main

var batch = 0, seedArg: UInt64?, mutate: UInt64?, amount = 0.1, variation: Int?, gap = 1.5
var only: [String] = classes
var cls: String?
var args = Array(CommandLine.arguments.dropFirst())
func num(_ flag: String) -> Double {
    guard let s = args.first, let v = Double(s) else { fail("\(flag) needs a number.") }
    args.removeFirst(); return v
}
var levelArg: Double?
while let a = args.first {
    args.removeFirst()
    switch a {
    case "--batch": batch = Int(num(a))
    case "--seed": seedArg = UInt64(num(a))
    case "--mutate": mutate = UInt64(num(a))
    case "--amount": amount = num(a)
    case "--variation": variation = Int(num(a))
    case "--gap": gap = num(a)
    case "--long": only = longClasses
    case "--class":
        guard let s = args.first else { fail("--class needs a name, or names separated by commas.") }
        args.removeFirst()
        only = s.split(separator: ",").map(String.init)
        for c in only where !allClasses.contains(c) { fail("no class called \(c). Classes: \(allClasses.joined(separator: ", ")).") }
        if only.count == 1 { cls = only[0] }
    case "--external": preferExternal = true
    case "--level": levelArg = num(a)
    case "--dry": dry = true
    case "--help", "-h":
        print("""
          haptic-gen: random sounds for the trackpad, in batches for recording. Mute your Mac.
            haptic-gen --batch 60 --seed 7 [--class click,tone,sweep,ratchet,texture] [--gap 1.5]
            haptic-gen --batch 20 --seed 9 --long                  the long classes: swell, gate, wash (4 to 20 s each)
            haptic-gen --class tone --seed 123                     replay one sound
            haptic-gen --mutate 123 --class tone --amount 0.1      variations of it (--batch n of them, --variation n for one)
            --dry lists without playing; --external plays through a Magic Trackpad, on its modes, at --level 0.3
            --level <0-1> master level (default 1; with --external 0.3, full drive on a Magic Trackpad is painful)
        """); exit(0)
    default: fail("unknown option \(a). Try --help.")
    }
}

if preferExternal { modes = magicModes }
master = min(1, max(0, levelArg ?? (preferExternal ? 0.3 : 1)))
if master == 0 { fail("--level 0 would play nothing.") }
let padText = "pad=\(preferExternal ? "magic" : "builtin") master=\(fmt(master))"

// What to play: a list of sounds.
var sounds: [Sound] = []
var csvName: String?
if let m = mutate {
    guard let c = cls else { fail("--mutate needs --class <one class>: a sound is a class and a seed.") }
    if let v = variation {
        sounds = [make(c, seed: m, mutation: (m &* 31 &+ UInt64(v), amount))]
    } else {
        let n = batch > 0 ? batch : 8
        for v in 1...n { var s = make(c, seed: m, mutation: (m &* 31 &+ UInt64(v), amount)); s.params.insert(("variation", "\(v)"), at: 0); s.params.insert(("amount", fmt(amount)), at: 1); sounds.append(s) }
        csvName = "gen-\(m)-mutate.csv"
    }
} else if batch > 0 {
    let batchSeed = seedArg ?? UInt64(Date().timeIntervalSince1970)
    var r = Rng(batchSeed)
    for _ in 0..<batch { sounds.append(make(r.pick(only), seed: r.next() % 1_000_000)) }
    csvName = "gen-\(batchSeed).csv"
    print("  batch of \(batch), seed \(batchSeed), classes \(only.joined(separator: ", ")), \(padText)")
} else if let seed = seedArg {
    guard let c = cls else { fail("--seed needs --class <one class>, or --batch <n> for a batch with that seed.") }
    sounds = [make(c, seed: seed)]
} else {
    fail("say what to play: --batch <n> [--seed <n>], or --class <name> --seed <n>. Try --help.")
}

if !dry { openMotor() }
signal(SIGINT) { _ in play([], ms: 1, level: 0); print("\n"); exit(0) }
signal(SIGTERM) { _ in exit(0) }

var rows = ["index,class,seed,start_s,duration_s,params"]
let withClicks = csvName != nil
if withClicks { syncClicks(); silence(1) }         // clicks at 0, 0.25 and 0.5 s; the first sound at 1.5 s
for (i, s) in sounds.enumerated() {
    let at = t
    print(String(format: "  %3d  %-8@ seed %-8llu  at %7.3f s  %5.2f s  %@", i, s.cls, s.seed, at, s.duration, s.paramText))
    fflush(stdout)
    rows.append("\(i),\(s.cls),\(s.seed),\(fmt(at, 4)),\(fmt(s.duration, 4)),\(padText) \(s.paramText)")
    playSound(s)
    if i + 1 < sounds.count || withClicks { silence(gap) }
}
if withClicks {
    rows.append("end,,,\(fmt(t, 4)),,closing clicks")
    syncClicks()
    play([], ms: 1, level: 0)
    if let csvName {
        try? rows.joined(separator: "\n").appending("\n").write(toFile: csvName, atomically: true, encoding: .utf8)
        print("\n  \(sounds.count) sounds, \(fmt(t)) s from the first click to the last. Written to \(csvName)" + (dry ? " (dry: planned times)" : "") + ".")
    }
} else {
    play([], ms: 1, level: 0)
}
