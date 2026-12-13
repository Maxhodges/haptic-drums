// haptic-server · an OSC motor server for a MacBook's Force Touch trackpad.
//
// A long-running process that opens the trackpad's haptic motor (MultitouchSupport, the same code as
// haptic-drums) and listens for OSC over UDP, so Strudel, Pure Data, SuperCollider, Max or a Python
// script can play it: the client schedules events and gestures, the server owns anything continuous.
// Mute your Mac: everything you hear comes from the trackpad.
//
//   haptic-server                 listen on UDP 57120, where Strudel's OSC relay and SuperDirt clients send
//   options: --port <n>  --external (a Magic Trackpad)  --dry (parse and log, don't touch the motor)  --help
//
// It takes OSC messages and bundles. A bundle's timetag schedules its messages; a timetag that is absent,
// immediate (1) or already past plays at once. One scheduler thread owns the motor and runs 8 ms frames,
// mixing whatever is sounding into at most six tones, loudest first, exactly as haptic-drums does.
//
// Messages:
//
//   /dirt/play k v k v …    a SuperDirt-style event: alternating keys and values. Keys understood:
//       s          what to play. A patch name from patches.json (case, spaces and punctuation are ignored,
//                  so paper_metal finds "paper metal"); a track name, which plays the patches saved on that
//                  haptic-drums track: kick, snare, hat, openhat, clap, tom, or SuperDirt's bd, sd, hh, oh,
//                  cp, lt; sine or tone (a plain sine at the note); click (one 8 ms burst of 1 kHz, the
//                  click haptic-sweep measured as best: the Gaussian base waveform alone makes no sound).
//                  Anything else, or no s at all, is a sine.
//       n          which patch of that name or track, from 0, wrapping. Default 0.
//       midinote   MIDI note number, 69 = A4 = 440 Hz. Strudel sends it for every note: note("c3") is 48,
//                  note("c4") and note(60) are 60. It sets the pitch of sine, tone and click.
//       note       without midinote: semitones from middle C, SuperDirt's convention (0 is 261.6 Hz).
//       freq       Hz; overrides both.
//       gain, velocity   0…1 each, multiplied together. Default 1.
//       duration, sustain   seconds. Otherwise legato × delta, the event's length (Strudel sends delta).
//                  A patch plays for its own length unless this is shorter.
//       speed      tape speed for a patch, pitch and time together. Default 1.
//       cps, cycle, delta   printed with the event.
//   /sweep from_hz to_hz seconds [level]   a logarithmic sweep. Frames are whole periods, at least 8 ms.
//   /tone hz seconds [level]               a steady sine.
//   /chord hz1 hz2 … seconds level         up to six sines together. The last two numbers are always
//                                          seconds and level.
//   /sample name [level] [speed]           a patch from patches.json, by name or track as for s above.
//   /hit voice [velocity]                  one drum hit: voice is a track name (kick, snare, hat, openhat,
//                                          clap, tom, or bd sd hh oh cp lt), a track index 0…5, a patch name,
//                                          or click. Velocity 0…1, default 1.
//   /frame seconds hz amp [hz amp …]       a raw frame, for Ikeda-style work: up to six sine partials held
//                                          for `seconds`, amps 0…1. The motor is driven in frames that are
//                                          whole periods of the lowest partial and at least 8 ms, whatever
//                                          the sender asks: a frame shorter than a period stalls the driver.
//   /ratchet from_hz to_hz count seconds [curve] [decay] [velocity]
//                                          a train of `count` 8 ms bursts over `seconds`. Pitch glides from
//                                          from_hz to to_hz. curve shapes the timing: 1 even, above 1 the
//                                          bursts bunch toward the end (accelerating), below 1 toward the
//                                          start. decay multiplies each burst's level by itself again
//                                          (0.9: the tenth burst is 0.35 of the first). Default 1, 1, 1.
//   /bounce hz first_s ratio [count] [velocity]
//                                          a bouncing ball: bursts at hz whose intervals shrink by `ratio`
//                                          each time (0.8: 200, 160, 128 ms …) and whose levels fall with
//                                          them. It stops after `count` bounces (default 40) or when the
//                                          interval is under 8 ms.
//   /stop                                  silence everything, drop what is scheduled, and print how many
//                                          frames played since the last stop, over how long, and how many
//                                          ran late (started more than 2 ms after their time).
//   /level x                               master level 0…1. It is never pushed past 1.
//   /swell hz seconds level [attack] [release] [partials] [tilt] [undulate] [undrate] [drift]
//                                          a long tone that takes `attack` seconds to arrive and `release` to
//                                          leave (default a quarter of the length each), harmonic partials each
//                                          `tilt` of the one below (default 1 partial, tilt 0.5), the level
//                                          dipping by `undulate` (0…1) at `undrate` Hz, the pitch drifting by
//                                          `drift` (0.05 = 5% up) over the sound. haptic-gen's swell class.
//   /gate hz seconds level rate [duty] [depth] [ramp] [attack] [release] [soft]
//                                          a tone chopped `rate` times a second, open for `duty` of each period
//                                          (default 0.5), closing by `depth` (default 1, fully), the rate gliding
//                                          to rate × ramp by the end, under an attack and release (default 0.1 s
//                                          and a quarter of the length); soft 1 rounds the edges.
//   /wash hz seconds level [width] [density] [attack] [release] [partials]
//                                          a texture: every frame a random frequency within hz ÷ width … hz ×
//                                          width (default 2), sounding with a probability that rises from a fifth
//                                          of `density` (default 0.6) to all of it at the middle and back, under
//                                          an attack and release (default a third of the length each).
//
// Every event prints one line: the time it plays (seconds since the server started), how far ahead it
// arrived, and what it is.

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
    FileHandle.standardError.write("\n  haptic-server: \(message)\n\n".data(using: .utf8)!)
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
let start = mach_absolute_time()
/// Seconds since the server started.
func now() -> Double { Double(mach_absolute_time() - start) / ticksPerSecond }
/// Sleeps until a moment on the clock, spinning only for the last ~1.5 ms.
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

// MARK: - Patches (the sound lab's machines and imported samples, as haptic-drums saves them)

typealias Tones = [(hz: Double, amp: Double)]
func rnd(_ r: ClosedRange<Double>) -> Double { Double.random(in: r) }
func decay(_ age: Double, _ tau: Double) -> Double { exp(-age / tau) }
func clampHz(_ x: Double) -> Double { min(4000, max(100, x)) }

enum Machine: Int, CaseIterable, Codable {
    case kick, snare, metal, perc, tone, chord
    case sample                                    // an imported sound: frames of partials, not a formula
    var range: (lo: Double, hi: Double) {
        switch self {
        case .kick: return (100, 320); case .snare: return (120, 520); case .metal: return (600, 3800)
        case .perc: return (120, 900); case .tone: return (100, 2000); case .chord: return (100, 1000)
        case .sample: return (100, 100)
        }
    }
}

struct Patch: Codable {
    var machine = Machine.kick
    var name = "init kick"
    var k: [Double] = [0.4, 0.4, 0.3, 0.3, 0.6, 0.3, 0.3]    // the knobs: pitch, decay, color, shape, sweep, contour, punch
    var frames: [[Double]]? = nil                            // an imported sample: per frame, hz, amp, hz, amp…
    var hop: Double? = nil                                   // seconds between those frames
    var pitch: Double { k[0] }
    var decay: Double { k[1] }
    var color: Double { k[2] }
    var shape: Double { k[3] }
    var sweep: Double { k[4] }
    var contour: Double { k[5] }
    var punch: Double { k[6] }
    var baseHz: Double { let r = machine.range; return r.lo * pow(r.hi / r.lo, pitch) }
    var ring: Double {
        if let frames { return Double(frames.count) * (hop ?? 0.004) }
        return 0.03 + decay * decay * 0.8
    }
    var sweepTau: Double { 0.004 + contour * contour * 0.15 }

    /// An imported sample: its frame at this age; the pitch knob transposes ±1 octave, decay below full shortens it.
    func renderSample(_ frames: [[Double]], _ age: Double, _ v: Double) -> Tones {
        let idx = Int(age / (hop ?? 0.004))
        guard idx >= 0, idx < frames.count else { return [] }
        let transpose: Double = pow(2, (pitch - 0.5) * 2)
        let env: Double = decay >= 0.99 ? 1 : exp(-age / (0.02 + decay * decay * 1.5))
        let f = frames[idx]
        var out: Tones = []
        var i = 0
        while i + 1 < f.count {
            out.append((clampHz(f[i] * transpose), f[i + 1] * v * env))
            i += 2
        }
        let click: Double = punch * 1.2 * v * exp(-age / 0.004)
        if click > 0.01 { out.append((2600, click)) }
        return out
    }

    /// The tones at `age` seconds into a hit of velocity `v`.
    func render(_ age: Double, _ v: Double) -> Tones {
        if let frames { return renderSample(frames, age, v) }
        let tau: Double = ring / 4
        let env: Double = v * exp(-age / tau)
        let slow: Double = v * exp(-age / (ring / 3))
        let sw: Double = exp(-age / sweepTau)
        let click: Double = punch * 1.2 * v * exp(-age / 0.004)
        var out: Tones = []
        switch machine {
        case .kick:
            let hz: Double = clampHz(baseHz * (1 + sweep * 7 * sw))
            out.append((hz, 1.3 * env))
            if color > 0.02 { out.append((clampHz(hz * (2 + color * 2)), color * 0.5 * v * exp(-age / (tau * 0.5)))) }
            if shape > 0.02 { out.append((clampHz(hz * 2), shape * 0.4 * env)) }
        case .snare:
            let body: Double = clampHz(baseHz * (1 + sweep * 2 * sw))
            out.append((body, (1 - color) * 0.9 * env))
            let center: Double = 1200 + shape * 2400
            let width: Double = 400 + shape * 1200
            let lo: Double = clampHz(center - width / 2)
            let hi: Double = clampHz(center + width / 2)
            out.append((rnd(lo...hi), color * 0.55 * env))
            out.append((rnd(lo...hi), color * 0.45 * env))
        case .metal:
            let root: Double = baseHz * (1 + sweep * 1.5 * sw)
            let ratios: [Double] = [1, 1.41 + color * 0.9, 1.93 + color * 1.5]
            let amps: [Double] = [0.5, 0.3, 0.2]
            for i in 0..<3 {
                let jitter: Double = 1 + (Double.random(in: 0..<1) - 0.5) * shape * 0.3
                out.append((clampHz(root * ratios[i] * jitter), amps[i] * env))
            }
        case .perc:
            let root: Double = clampHz(baseHz * (1 + sweep * 3 * sw))
            out.append((root, 0.7 * env))
            out.append((clampHz(root * (1.5 + color * 2)), (0.3 + shape * 0.4) * env))
        case .tone:
            let root: Double = clampHz(baseHz * (1 + sweep * sw))
            let harmonic: Double = Double(1 + Int(color * 5.99))
            out.append((root, 0.8 * slow))
            if shape > 0.02 { out.append((clampHz(root * harmonic), shape * 0.6 * slow)) }
        case .chord:
            let voicings: [[Double]] = [[1, 1.26, 1.5], [1, 1.19, 1.5], [1, 1.26, 1.5, 1.89], [1, 1.19, 1.5, 1.78], [1, 1.5, 2]]
            var notes: [Double] = voicings[min(4, Int(color * 4.99))]
            if shape > 0.5 { notes[notes.count - 1] *= 2 }
            let root: Double = baseHz * (1 + sweep * 0.5 * sw)
            let amp: Double = 0.9 * slow / Double(notes.count)
            for n in notes { out.append((clampHz(root * n), amp)) }
        case .sample:
            break
        }
        if click > 0.01 { out.append((2600, click)) }
        return out
    }
}

/// Saved patches: ~/Library/Application Support/haptic-drums/patches.json, one list per haptic-drums track
/// (kick, snare, hat, open hat, clap, tom).
let trackCount = 6
let patchFile: URL = {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("haptic-drums")
    return dir.appendingPathComponent("patches.json")
}()
func loadPatches() -> [[Patch]] {
    guard let data = try? Data(contentsOf: patchFile), let p = try? JSONDecoder().decode([[Patch]].self, from: data),
          p.count == trackCount else { return Array(repeating: [], count: trackCount) }
    return p
}
let patches = loadPatches()
let trackNames = ["kick", "snare", "hat", "openhat", "clap", "tom"]
let trackAliases: [String: Int] = ["kick": 0, "bd": 0, "snare": 1, "sd": 1, "sn": 1, "hat": 2, "hh": 2, "openhat": 3, "oh": 3,
                                   "clap": 4, "cp": 4, "tom": 5, "lt": 5, "mt": 5, "ht": 5]
/// Names compare with case, spaces and punctuation removed: paper_metal, "Paper Metal" and papermetal are one name.
func key(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
/// The n-th patch of this name, or of this track's saved patches.
func findPatch(_ name: String, _ n: Int) -> Patch? {
    let k = key(name)
    let pool: [Patch]
    if let track = trackAliases[k] { pool = patches[track] } else { pool = patches.flatMap { $0 }.filter { key($0.name) == k } }
    guard !pool.isEmpty else { return nil }
    return pool[((n % pool.count) + pool.count) % pool.count]
}

// MARK: - OSC

enum OSCArg {
    case int(Int64), float(Double), string(String), blob([UInt8]), bool(Bool), null, impulse, time(UInt64)
    var number: Double? {
        switch self {
        case .int(let i): return Double(i); case .float(let f): return f; case .string(let s): return Double(s)
        case .bool(let b): return b ? 1 : 0; default: return nil
        }
    }
    var text: String? {
        switch self {
        case .string(let s): return s; case .int(let i): return String(i)
        case .float(let f): return f == f.rounded() ? String(Int64(f)) : String(f)
        default: return nil
        }
    }
}
struct OSCMessage { let address: String; let args: [OSCArg] }
struct OSCError: Error { let what: String }

/// Reads one OSC packet (a message or a bundle, nested bundles included). Each message is handed on with the
/// innermost timetag that covers it, in NTP form, or nil when it came bare.
func parseOSC(_ b: [UInt8], timetag: UInt64?, into handle: (OSCMessage, UInt64?) -> Void) throws {
    var pos = 0
    func u32() throws -> UInt32 {
        guard pos + 4 <= b.count else { throw OSCError(what: "truncated") }
        let v = UInt32(b[pos]) << 24 | UInt32(b[pos + 1]) << 16 | UInt32(b[pos + 2]) << 8 | UInt32(b[pos + 3])
        pos += 4
        return v
    }
    func u64() throws -> UInt64 { let hi = try u32(); let lo = try u32(); return UInt64(hi) << 32 | UInt64(lo) }
    func string() throws -> String {
        guard let end = b[pos...].firstIndex(of: 0) else { throw OSCError(what: "unterminated string") }
        let s = String(decoding: b[pos..<end], as: UTF8.self)
        pos = (end + 4) & ~3
        return s
    }
    func bytes(_ n: Int) throws -> [UInt8] {
        guard n >= 0, pos + n <= b.count else { throw OSCError(what: "truncated") }
        let out = Array(b[pos..<pos + n])
        pos = (pos + n + 3) & ~3
        return out
    }
    guard !b.isEmpty else { return }
    if b.first == UInt8(ascii: "#") {
        let tag = try string()
        guard tag == "#bundle" else { throw OSCError(what: "not a bundle") }
        let tt = try u64()
        while pos < b.count {
            let n = Int(try u32())
            let element = try bytes(n)
            try parseOSC(element, timetag: tt, into: handle)
        }
        return
    }
    let address = try string()
    var args: [OSCArg] = []
    if pos < b.count {
        let types = try string()
        for t in types.dropFirst() {
            switch t {
            case "i": args.append(.int(Int64(Int32(bitPattern: try u32()))))
            case "f": args.append(.float(Double(Float(bitPattern: try u32()))))
            case "d": args.append(.float(Double(bitPattern: try u64())))
            case "h": args.append(.int(Int64(bitPattern: try u64())))
            case "s", "S": args.append(.string(try string()))
            case "b": args.append(.blob(try bytes(Int(try u32()))))
            case "T": args.append(.bool(true))
            case "F": args.append(.bool(false))
            case "N": args.append(.null)
            case "I": args.append(.impulse)
            case "t": args.append(.time(try u64()))
            case "c": args.append(.string(String(UnicodeScalar(UInt8(try u32() & 0xFF)))))
            default: throw OSCError(what: "type \(t) not understood")
            }
        }
    }
    handle(OSCMessage(address: address, args: args), timetag)
}

/// When an NTP timetag falls, on the server's clock. Immediate (1), absent or past means now.
func scheduleTime(_ timetag: UInt64?) -> Double {
    let t = now()
    guard let timetag, timetag > 1 else { return t }
    let unix = Double(timetag >> 32) - 2208988800 + Double(timetag & 0xFFFF_FFFF) / 4294967296
    let due = t + (unix - Date().timeIntervalSince1970)
    return max(t, due)
}

// MARK: - The scheduler: one thread owns the motor and runs 8 ms frames

/// Something sounding: its tones at an age, for `ring` seconds from `t0`. A gesture can ask for its own frame
/// length (whole periods of its tone); hits take the 8 ms default.
struct Sounding {
    let name: String
    let t0: Double
    let ring: Double
    let frame: ((Double) -> Double)?
    let tones: (Double) -> Tones
}

let cond = NSCondition()
var pending: [Sounding] = []          // not yet started, sorted by t0
var clearAll = false
var master = 1.0
var dry = false
var quit = false
var stats = (frames: 0, busy: 0.0, late: 0, maxLate: 0.0, began: 0.0, last: 0.0)   // since the last /stop

func enqueue(_ s: Sounding) {
    cond.lock()
    let i = pending.firstIndex { $0.t0 > s.t0 } ?? pending.count
    pending.insert(s, at: i)
    cond.signal()
    cond.unlock()
}

func schedulerLoop() {
    var ringing: [Sounding] = []
    var t = now()
    while !quit {
        cond.lock()
        if clearAll { ringing.removeAll(); pending.removeAll(); clearAll = false }
        while let next = pending.first, next.t0 <= t + 0.0005 { ringing.append(next); pending.removeFirst() }
        if ringing.isEmpty {
            // Idle: sleep until the next scheduled start, or until something arrives.
            if let next = pending.first {
                let dt = next.t0 - t
                if dt > 0.012 { cond.wait(until: Date(timeIntervalSinceNow: dt - 0.006)) }
            } else {
                cond.wait()
            }
            cond.unlock()
            t = now()
            continue
        }
        if stats.began == 0 { stats.began = t }
        let nextAt = pending.first?.t0
        let level = master
        cond.unlock()

        ringing.removeAll { t - $0.t0 >= $0.ring }
        var mix: Tones = []
        var frame = 0.008                   // retrigger every 8 ms, or sooner to land the next event on time
        for s in ringing {
            let age = t - s.t0
            mix += s.tones(age)
            if let f = s.frame { frame = max(frame, f(age)) }
        }
        mix.sort { $0.amp > $1.amp }
        let use = Array(mix.prefix(6))
        if let nextAt {
            // Shorten the frame to land the next event on time, but never below one period of the lowest
            // tone: a frame shorter than a period stalls the driver for up to a second (see the README).
            let dt = nextAt - t
            let period = use.map { 1 / max($0.hz, 1) }.max() ?? 0
            if dt > max(0.0035, period), dt < frame { frame = dt }
        }
        let total = use.reduce(0) { $0 + $1.amp }
        if total > 0.01 { play(use, ms: frame * 1000, level: Float(min(1, total * level))) }
        t += frame
        waitUntil(start + UInt64(t * ticksPerSecond))
        let n = now()
        cond.lock()
        stats.frames += 1
        stats.busy += frame
        stats.last = t
        if n - t > 0.002 { stats.late += 1; stats.maxLate = max(stats.maxLate, n - t) }
        cond.unlock()
        t = max(t, n)
    }
}

// MARK: - Sounds the messages make

func hz(ofMidi m: Double) -> Double { 440 * pow(2, (m - 69) / 12) }

/// A patch played as a hit: haptic-drums' render at tape speed `speed`, cut short at `cut` seconds if given.
func patchSound(_ p: Patch, at t0: Double, gain: Double, speed: Double, cut: Double?) -> Sounding {
    let sp = max(0.05, speed)
    var ring = p.ring / sp
    if let cut { ring = min(ring, cut) }
    return Sounding(name: p.name, t0: t0, ring: ring, frame: nil) { age in
        p.render(age * sp, 1).map { (clampHz($0.hz * sp), $0.amp * gain) }
    }
}
/// A sine note with the sound lab's tone envelope: it fades to 5% by the end of its length.
func sineHit(_ hz: Double, at t0: Double, gain: Double, seconds: Double) -> Sounding {
    let f = clampHz(hz)
    return Sounding(name: "sine", t0: t0, ring: seconds, frame: nil) { age in [(f, gain * exp(-age / (seconds / 3)))] }
}
/// One 8 ms burst of 1 kHz (or the note), the click haptic-sweep settled on.
func click(_ hz: Double, at t0: Double, gain: Double) -> Sounding {
    let f = clampHz(hz)
    return Sounding(name: "click", t0: t0, ring: 0.006, frame: { _ in frameLength(f) }) { _ in [(f, gain)] }
}
/// A steady tone, frames a whole number of its periods.
func steadyTone(_ hz: Double, at t0: Double, level: Double, seconds: Double) -> Sounding {
    let f = clampHz(hz)
    return Sounding(name: "tone", t0: t0, ring: seconds, frame: { _ in frameLength(f) }) { _ in [(f, level)] }
}
/// Sines together, frames synced to the first.
func chord(_ hzs: [Double], at t0: Double, level: Double, seconds: Double) -> Sounding {
    let fs = hzs.map(clampHz)
    let each = level / Double(fs.count)
    return Sounding(name: "chord", t0: t0, ring: seconds, frame: { _ in frameLength(fs[0]) }) { _ in fs.map { ($0, each) } }
}
/// A logarithmic sweep; each frame is a whole number of periods of where the sweep is.
func logSweep(from: Double, to: Double, at t0: Double, level: Double, seconds: Double) -> Sounding {
    let a = clampHz(from), b = clampHz(to)
    func at(_ age: Double) -> Double { a * pow(b / a, min(1, max(0, age / seconds))) }
    return Sounding(name: "sweep", t0: t0, ring: seconds, frame: { age in frameLength(at(age)) }) { age in [(at(age), level)] }
}

/// A raw frame: these partials held for `seconds`. Frames are whole periods of the lowest partial, at
/// least 8 ms, so no partial is ever cut shorter than one period.
func rawFrame(_ tones: Tones, at t0: Double, seconds: Double) -> Sounding {
    let fixed: Tones = tones.map { (clampHz($0.hz), min(1, max(0, $0.amp))) }
    let lowest = fixed.map { $0.hz }.min() ?? 1000
    return Sounding(name: "frame", t0: t0, ring: seconds, frame: { _ in frameLength(lowest) }) { _ in fixed }
}
/// The envelope haptic-gen uses: a linear attack, a hold, an exponential release.
func envelope(_ t: Double, attack: Double, release: Double, seconds: Double) -> Double {
    let a = attack > 0 ? min(1, t / attack) : 1
    let r = release > 0 && t > seconds - release ? exp(-(t - (seconds - release)) / (release / 4)) : 1
    return a * r
}
/// A long enveloped tone, harmonic partials, slow undulation and drift.
func swell(_ hz: Double, at t0: Double, seconds: Double, level: Double, attack: Double, release: Double,
           partials: Int, tilt: Double, undulate: Double, undrate: Double, drift: Double) -> Sounding {
    let base = clampHz(hz)
    let ratios = (1...max(1, min(6, partials))).map(Double.init).filter { base * $0 <= 4000 }
    return Sounding(name: "swell", t0: t0, ring: seconds, frame: { age in frameLength(base * (1 + drift * min(1, age / seconds))) }) { age in
        let f = base * (1 + drift * min(1, age / seconds))
        let und = 1 - undulate * (0.5 - 0.5 * cos(2 * .pi * undrate * age))
        let g = level * und * envelope(age, attack: attack, release: release, seconds: seconds)
        var amp = 1.0, out: Tones = [], sum = 0.0
        for r in ratios { out.append((clampHz(f * r), amp)); sum += amp; amp *= tilt }
        return out.map { ($0.hz, $0.amp / sum * g) }
    }
}
/// A tone chopped by a rhythmic gate whose rate glides.
func gate(_ hz: Double, at t0: Double, seconds: Double, level: Double, rate: Double, duty: Double, depth: Double,
          ramp: Double, attack: Double, release: Double, soft: Bool) -> Sounding {
    let f = clampHz(hz)
    return Sounding(name: "gate", t0: t0, ring: seconds, frame: { _ in frameLength(f) }) { age in
        let x = min(1, age / seconds)
        let cycles = abs(ramp - 1) < 1e-6 ? rate * age : rate * seconds * (pow(ramp, x) - 1) / log(ramp)
        let ph = cycles - floor(cycles)
        var open = ph < duty ? 1.0 : 0.0
        if soft {
            let e = min(0.15, duty / 2)
            if ph < e { open = 0.5 - 0.5 * cos(.pi * ph / e) }
            else if ph > duty - e && ph < duty { open = 0.5 + 0.5 * cos(.pi * (ph - (duty - e)) / e) }
        }
        return [(f, level * (1 - depth * (1 - open)) * envelope(age, attack: attack, release: release, seconds: seconds))]
    }
}
/// A texture: random frequencies in a band, a density that swells to the middle and falls.
final class Dice { var s: UInt64; init(_ s: UInt64) { self.s = s }
    func unit() -> Double { s &+= 0x9E37_79B9_7F4A_7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB; return Double((z ^ (z >> 31)) >> 11) / 9007199254740992 } }
func wash(_ hz: Double, at t0: Double, seconds: Double, level: Double, width: Double, density: Double,
          attack: Double, release: Double, partials: Int) -> Sounding {
    let c = clampHz(hz), w = max(1.01, width), d = Dice(UInt64(bitPattern: Int64(t0 * 1e6)) ^ UInt64(c * 1000))
    let n = max(1, min(6, partials))
    return Sounding(name: "wash", t0: t0, ring: seconds, frame: { _ in frameLength(clampHz(c / w)) }) { age in
        let hump = pow(sin(.pi * min(1, age / seconds)), 2)
        guard d.unit() < density * (0.2 + 0.8 * hump) else { return [] }
        let g = level * envelope(age, attack: attack, release: release, seconds: seconds) / Double(n)
        return (0..<n).map { _ in (clampHz(c * pow(w, d.unit() * 2 - 1)), g) }
    }
}
/// The burst times of a ratchet: `count` bursts over `seconds`, spaced by a power curve (1 even, above 1
/// bunching toward the end, below 1 toward the start).
func ratchetTimes(count: Int, seconds: Double, curve: Double) -> [Double] {
    let n = max(1, count), c = max(0.1, min(10, curve))
    return (0..<n).map { seconds * pow(Double($0) / Double(n), c) }
}
/// The hit times of a bouncing ball: intervals shrink by `ratio` until under 8 ms or `count` is reached.
func bounceTimes(first: Double, ratio: Double, count: Int) -> [Double] {
    var out: [Double] = [0], t = 0.0, dt = max(0.008, first)
    let r = max(0.05, min(0.999, ratio))
    while out.count < max(1, count), dt >= 0.008 { t += dt; out.append(t); dt *= r }
    return out
}

var lineLock = NSLock()
func line(_ s: String) { lineLock.lock(); print(s); fflush(stdout); lineLock.unlock() }
func fmt(_ x: Double, _ d: Int = 2) -> String { String(format: "%.\(d)f", x) }
func stamp(_ t0: Double) -> String { String(format: "%8.3f  %+.3f  ", t0, t0 - now()) }

func handle(_ m: OSCMessage, timetag: UInt64?) {
    let t0 = scheduleTime(timetag)
    let nums = m.args.compactMap { $0.number }
    switch m.address {
    case "/dirt/play":
        var kv: [String: OSCArg] = [:]
        var i = 0
        while i + 1 < m.args.count { if let k = m.args[i].text { kv[k] = m.args[i + 1] }; i += 2 }
        let s = kv["s"]?.text ?? "sine"
        let n = Int(kv["n"]?.number ?? 0)
        let gain = min(1, max(0, kv["gain"]?.number ?? 1)) * min(1, max(0, kv["velocity"]?.number ?? 1))
        let delta = kv["delta"]?.number ?? 0.25
        let length = kv["duration"]?.number ?? kv["sustain"]?.number ?? (kv["legato"]?.number ?? 1) * delta
        let seconds = max(0.008, length)
        let midi = kv["midinote"]?.number ?? (60 + (kv["note"]?.number ?? 0))
        let freq = kv["freq"]?.number ?? hz(ofMidi: midi)
        let speed = kv["speed"]?.number ?? 1
        let cycle = kv["cycle"]?.number.map { "  cycle \(fmt($0, 3))" } ?? ""
        var sound: Sounding
        var what: String
        switch key(s) {
        case "sine", "tone":
            sound = sineHit(freq, at: t0, gain: gain, seconds: seconds)
            what = "\(s) \(fmt(freq, 1)) Hz"
        case "click":
            sound = click(kv["freq"] != nil || kv["midinote"] != nil || kv["note"] != nil ? freq : 1000, at: t0, gain: gain)
            what = "click"
        default:
            if let p = findPatch(s, n) {
                sound = patchSound(p, at: t0, gain: gain, speed: speed, cut: kv["duration"] != nil || kv["sustain"] != nil || kv["legato"] != nil ? seconds : nil)
                what = "\(s):\(n) \"\(p.name)\"" + (speed != 1 ? " speed \(fmt(speed))" : "")
            } else {
                sound = sineHit(freq, at: t0, gain: gain, seconds: seconds)
                what = "\(s) (no such patch, sine) \(fmt(freq, 1)) Hz"
            }
        }
        line(stamp(t0) + what + "  gain \(fmt(gain))  \(fmt(sound.ring)) s" + cycle)
        enqueue(sound)
    case "/sweep":
        guard nums.count >= 3 else { return line(stamp(t0) + "/sweep needs from_hz to_hz seconds [level]") }
        let level = nums.count > 3 ? min(1, max(0, nums[3])) : 1
        line(stamp(t0) + "sweep \(fmt(nums[0], 0)) → \(fmt(nums[1], 0)) Hz over \(fmt(nums[2])) s  level \(fmt(level))")
        enqueue(logSweep(from: nums[0], to: nums[1], at: t0, level: level, seconds: max(0.008, nums[2])))
    case "/tone":
        guard nums.count >= 2 else { return line(stamp(t0) + "/tone needs hz seconds [level]") }
        let level = nums.count > 2 ? min(1, max(0, nums[2])) : 1
        line(stamp(t0) + "tone \(fmt(nums[0], 1)) Hz for \(fmt(nums[1])) s  level \(fmt(level))")
        enqueue(steadyTone(nums[0], at: t0, level: level, seconds: max(0.008, nums[1])))
    case "/chord":
        guard nums.count >= 3 else { return line(stamp(t0) + "/chord needs hz1 hz2 … seconds level") }
        let hzs = Array(nums.dropLast(2).prefix(6)), seconds = nums[nums.count - 2], level = min(1, max(0, nums[nums.count - 1]))
        line(stamp(t0) + "chord \(hzs.map { fmt($0, 1) }.joined(separator: " ")) Hz for \(fmt(seconds)) s  level \(fmt(level))")
        enqueue(chord(hzs, at: t0, level: level, seconds: max(0.008, seconds)))
    case "/sample":
        guard let name = m.args.first?.text else { return line(stamp(t0) + "/sample needs a name [level] [speed]") }
        let rest = m.args.dropFirst().compactMap { $0.number }
        let level = rest.count > 0 ? min(1, max(0, rest[0])) : 1
        let speed = rest.count > 1 ? rest[1] : 1
        guard let p = findPatch(name, 0) else { return line(stamp(t0) + "sample \"\(name)\": no such patch") }
        line(stamp(t0) + "sample \"\(p.name)\"  level \(fmt(level))" + (speed != 1 ? "  speed \(fmt(speed))" : ""))
        enqueue(patchSound(p, at: t0, gain: level, speed: speed, cut: nil))
    case "/hit":
        guard let first = m.args.first else { return line(stamp(t0) + "/hit needs a voice [velocity]") }
        let voice: String
        var isName = false
        if case .string(let name) = first { voice = name; isName = true }
        else if let i = first.number, i >= 0, Int(i) < trackNames.count { voice = trackNames[Int(i)] }
        else { return line(stamp(t0) + "/hit: voice must be a name or a track index 0…5") }
        let vi = isName ? 0 : 1
        let velocity = nums.count > vi ? min(1, max(0, nums[vi])) : 1
        if key(voice) == "click" {
            line(stamp(t0) + "hit click  velocity \(fmt(velocity))")
            enqueue(click(1000, at: t0, gain: velocity))
        } else if let p = findPatch(voice, 0) {
            line(stamp(t0) + "hit \(voice) \"\(p.name)\"  velocity \(fmt(velocity))")
            enqueue(patchSound(p, at: t0, gain: velocity, speed: 1, cut: nil))
        } else {
            line(stamp(t0) + "hit \(voice): no such voice or patch")
        }
    case "/frame":
        guard nums.count >= 3 else { return line(stamp(t0) + "/frame needs seconds hz amp [hz amp …]") }
        var tones: Tones = []
        var i = 1
        while i + 1 < nums.count, tones.count < 6 { tones.append((nums[i], nums[i + 1])); i += 2 }
        let seconds = max(0.008, nums[0])
        line(stamp(t0) + "frame \(fmt(seconds, 3)) s  " + tones.map { "\(fmt($0.hz, 0)) Hz × \(fmt($0.amp))" }.joined(separator: ", "))
        enqueue(rawFrame(tones, at: t0, seconds: seconds))
    case "/ratchet":
        guard nums.count >= 4 else { return line(stamp(t0) + "/ratchet needs from_hz to_hz count seconds [curve] [decay] [velocity]") }
        let a = clampHz(nums[0]), b = clampHz(nums[1]), count = max(1, min(200, Int(nums[2]))), seconds = max(0.008, nums[3])
        let curve = nums.count > 4 ? nums[4] : 1, decay = nums.count > 5 ? min(1, max(0, nums[5])) : 1
        let velocity = nums.count > 6 ? min(1, max(0, nums[6])) : 1
        let times = ratchetTimes(count: count, seconds: seconds, curve: curve)
        line(stamp(t0) + "ratchet \(count) bursts \(fmt(a, 0)) → \(fmt(b, 0)) Hz over \(fmt(seconds)) s  curve \(fmt(curve))  decay \(fmt(decay))  velocity \(fmt(velocity))")
        for (k, at) in times.enumerated() {
            let x = count > 1 ? Double(k) / Double(count - 1) : 0
            enqueue(click(a * pow(b / a, x), at: t0 + at, gain: velocity * pow(decay, Double(k))))
        }
    case "/bounce":
        guard nums.count >= 3 else { return line(stamp(t0) + "/bounce needs hz first_s ratio [count] [velocity]") }
        let f = clampHz(nums[0]), count = nums.count > 3 ? max(1, min(200, Int(nums[3]))) : 40
        let velocity = nums.count > 4 ? min(1, max(0, nums[4])) : 1
        let times = bounceTimes(first: nums[1], ratio: nums[2], count: count)
        line(stamp(t0) + "bounce \(times.count) hits at \(fmt(f, 0)) Hz, \(fmt(nums[1] * 1000, 0)) ms × \(fmt(nums[2])) each time, \(fmt(times.last ?? 0)) s in all  velocity \(fmt(velocity))")
        for (k, at) in times.enumerated() { enqueue(click(f, at: t0 + at, gain: velocity * pow(max(0.05, min(0.999, nums[2])), Double(k)))) }
    case "/swell":
        guard nums.count >= 3 else { return line(stamp(t0) + "/swell needs hz seconds level [attack] [release] [partials] [tilt] [undulate] [undrate] [drift]") }
        let sec = max(0.05, nums[1]), lev = min(1, max(0, nums[2]))
        func o(_ i: Int, _ d: Double) -> Double { nums.count > i ? nums[i] : d }
        let atk = max(0, o(3, sec / 4)), rel = max(0, o(4, sec / 4)), parts = Int(o(5, 1)), tilt = min(1, max(0, o(6, 0.5)))
        let und = min(1, max(0, o(7, 0))), undr = max(0, o(8, 0.2)), drift = max(-0.9, min(4, o(9, 0)))
        line(stamp(t0) + "swell \(fmt(nums[0], 1)) Hz for \(fmt(sec, 1)) s  level \(fmt(lev))  attack \(fmt(atk, 1)) release \(fmt(rel, 1))  \(parts) partials")
        enqueue(swell(nums[0], at: t0, seconds: sec, level: lev, attack: atk, release: rel, partials: parts, tilt: tilt, undulate: und, undrate: undr, drift: drift))
    case "/gate":
        guard nums.count >= 4 else { return line(stamp(t0) + "/gate needs hz seconds level rate [duty] [depth] [ramp] [attack] [release] [soft]") }
        let sec = max(0.05, nums[1]), lev = min(1, max(0, nums[2])), rate = max(0.1, min(60, nums[3]))
        func o(_ i: Int, _ d: Double) -> Double { nums.count > i ? nums[i] : d }
        let duty = min(0.95, max(0.05, o(4, 0.5))), depth = min(1, max(0, o(5, 1))), ramp = max(0.1, min(10, o(6, 1)))
        let atk = max(0, o(7, 0.1)), rel = max(0, o(8, sec / 4)), soft = o(9, 0) >= 0.5
        line(stamp(t0) + "gate \(fmt(nums[0], 1)) Hz for \(fmt(sec, 1)) s  level \(fmt(lev))  \(fmt(rate, 1))/s → \(fmt(rate * ramp, 1))/s  duty \(fmt(duty))\(soft ? "  soft" : "")")
        enqueue(gate(nums[0], at: t0, seconds: sec, level: lev, rate: rate, duty: duty, depth: depth, ramp: ramp, attack: atk, release: rel, soft: soft))
    case "/wash":
        guard nums.count >= 3 else { return line(stamp(t0) + "/wash needs hz seconds level [width] [density] [attack] [release] [partials]") }
        let sec = max(0.05, nums[1]), lev = min(1, max(0, nums[2]))
        func o(_ i: Int, _ d: Double) -> Double { nums.count > i ? nums[i] : d }
        let width = max(1.01, min(8, o(3, 2))), dens = min(1, max(0, o(4, 0.6))), atk = max(0, o(5, sec / 3)), rel = max(0, o(6, sec / 3)), parts = Int(o(7, 1))
        line(stamp(t0) + "wash \(fmt(nums[0], 0)) Hz × ÷\(fmt(width)) for \(fmt(sec, 1)) s  level \(fmt(lev))  density \(fmt(dens))")
        enqueue(wash(nums[0], at: t0, seconds: sec, level: lev, width: width, density: dens, attack: atk, release: rel, partials: parts))
    case "/stop":
        cond.lock()
        clearAll = true
        let s = stats
        stats = (0, 0, 0, 0, 0, 0)
        cond.signal()
        cond.unlock()
        if s.frames > 0 {
            let span = s.last - s.began
            line(stamp(now()) + "stop  \(s.frames) frames, \(fmt(s.busy, 1)) s of sound in \(fmt(span, 1)) s since the last stop (\(fmt(s.busy / Double(s.frames) * 1000, 2)) ms a frame)  late: \(s.late)" + (s.late > 0 ? ", worst \(fmt(s.maxLate * 1000, 1)) ms" : ""))
        } else {
            line(stamp(now()) + "stop  (nothing has played since the last stop)")
        }
    case "/level":
        guard let x = nums.first else { return line(stamp(t0) + "/level needs a number 0…1") }
        cond.lock(); master = min(1, max(0, x)); cond.unlock()
        line(stamp(now()) + "level \(fmt(min(1, max(0, x))))")
    default:
        line(stamp(t0) + "\(m.address) ignored (\(m.args.count) args)")
    }
}

// MARK: - Listening

func listen(port: UInt16) {
    let fd = socket(AF_INET, SOCK_DGRAM, 0)
    guard fd >= 0 else { fail("couldn't make a UDP socket.") }
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
    var tv = timeval(tv_sec: 0, tv_usec: 250_000)       // wake now and then to notice ctrl-C
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = port.bigEndian
    addr.sin_addr.s_addr = INADDR_ANY
    let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    guard bound == 0 else { fail("couldn't listen on UDP port \(port) (\(String(cString: strerror(errno)))). Is SuperCollider or another server on it? Try --port.") }
    var buf = [UInt8](repeating: 0, count: 65536)
    while !quit {
        let n = recv(fd, &buf, buf.count, 0)
        guard n > 0 else { continue }
        do { try parseOSC(Array(buf[0..<n]), timetag: nil, into: handle) }
        catch let e as OSCError { line(stamp(now()) + "bad packet: \(e.what)") }
        catch { line(stamp(now()) + "bad packet") }
    }
    close(fd)
}

// MARK: - Main

var port: UInt16 = 57120
var args = Array(CommandLine.arguments.dropFirst())
while !args.isEmpty {
    let a = args.removeFirst()
    switch a {
    case "--port":
        guard let v = args.first, let p = UInt16(v), p > 0 else { fail("--port needs a number from 1 to 65535.") }
        args.removeFirst(); port = p
    case "--external": preferExternal = true
    case "--dry": dry = true
    case "--help", "-h":
        print("""
        haptic-server: an OSC motor server for the trackpad. Mute your Mac.

          haptic-server [--port 57120] [--external] [--dry]

        Messages: /dirt/play k v …   /sweep from to seconds [level]   /tone hz seconds [level]
                  /chord hz… seconds level   /sample name [level] [speed]   /stop   /level x
        The top of server.swift and the README describe each one.
        """)
        exit(0)
    default: fail("unknown option \(a). Try --help.")
    }
}

if !dry { openMotor() }
signal(SIGINT) { _ in quit = true }
signal(SIGTERM) { _ in quit = true }
let scheduler = Thread { schedulerLoop() }
scheduler.qualityOfService = .userInteractive
scheduler.start()
let saved = patches.reduce(0) { $0 + $1.count }
line("haptic-server listening on UDP \(port)" + (dry ? " (dry: no motor)" : "") + ", \(saved) patches from patches.json"
     + (saved > 0 ? ": " + zip(trackNames, patches).filter { !$1.isEmpty }.map { "\($0) \($1.count)" }.joined(separator: ", ") : "")
     + ". ctrl-C stops it.")
listen(port: port)
cond.lock(); clearAll = true; cond.signal(); cond.unlock()
play([], ms: 1, level: 0)
if let motor, let actuatorClose { _ = actuatorClose(motor) }
print("")
