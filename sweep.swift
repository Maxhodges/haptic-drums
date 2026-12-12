// haptic-sweep · a measurement signal for a MacBook's Force Touch trackpad motor.
//
// Record the trackpad with a microphone while this runs, then compare the recording with the schedule it
// prints (and writes to sweep-schedule.csv) to get the motor's frequency response: where it is loud, where
// it resonates, where the band ends. Same mechanism as haptic-drums: the motor is driven through
// MultitouchSupport, never past its normal maximum.
//
//   haptic-sweep                 clicks, a 60 s log sweep 50 Hz → 6 kHz, reference tones, clicks (about 90 s)
//   haptic-sweep --impulse       clicks, ten single 6 ms bursts a second apart (the plate rings every mode at once),
//                                then held tones in 10 Hz steps across 150-450 Hz and 950-1150 Hz (about 60 s)
//   haptic-sweep --frames        clicks, then D3, F3, A3 and C4 (147 to 262 Hz) at full drive, each with frames of
//                                at least 8, 24, 48 and 96 ms (whole periods), 0.75 s a tone: do fewer frame
//                                restarts stop the 330 to 370 Hz modes from drowning the low notes? (about 25 s)
//   haptic-sweep --scale         clicks, then every semitone from D3 (147 Hz) to C5 (523 Hz), 0.75 s each with a
//                                0.25 s gap, through the players' drive curve: which notes come out as themselves?
//                                --hold <s> sets the note length (1.5 or 2 to judge by ear; the gap grows with it)
//                                --compare plays each note on the Mac's speaker first (unmute it), then the trackpad
//                                --flat ignores the drive curve: every note at --level (e.g. --flat --level 0.6)
//   haptic-sweep --levels        clicks, then 150, 220, 400, 1000 and 2000 Hz, each at 10, 20, 35, 50, 70 and
//                                100% drive, 0.5 s a tone: does a softer drive give a cleaner tone? (about 30 s)
//   options: --seconds <n>       sweep length (default 60)
//            --from <hz> --to <hz>  sweep range (default 50 to 6000)
//            --level <0-1>        drive level (default 1)
//            --refs 20,40,80      reference tones (default 100 … 5000 Hz, thirteen of them)
//            --fixed              8 ms frames instead of frames synced to the tone's period
//            --external           a Magic Trackpad
//            --dry                print the schedule without driving the motor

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
    FileHandle.standardError.write("\n  haptic-sweep: \(message)\n\n".data(using: .utf8)!)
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

// MARK: - Standard MIDI File
// MARK: - The signal

var seconds = 60.0, lo = 50.0, hi = 6000.0, level: Float = 1, sync = true, dry = false, impulse = false, levels = false, scale = false, frames = false, hold = 0.75, compare = false, flat = false
var refs: [Double] = [100, 150, 200, 300, 400, 500, 700, 1000, 1500, 2000, 3000, 4000, 5000]
var args = Array(CommandLine.arguments.dropFirst())
func num(_ flag: String) -> Double {
    guard let s = args.first, let v = Double(s) else { fail("\(flag) needs a number.") }
    args.removeFirst(); return v
}
while let a = args.first {
    args.removeFirst()
    switch a {
    case "--seconds": seconds = num(a)
    case "--hold": hold = num(a)
    case "--compare": compare = true
    case "--flat": flat = true
    case "--from": lo = num(a)
    case "--to": hi = num(a)
    case "--level": level = Float(num(a))
    case "--refs": guard let s = args.first else { fail("--refs needs a list like 20,40,80.") }; refs = s.split(separator: ",").compactMap { Double($0) }; args.removeFirst()
    case "--impulse": impulse = true
    case "--levels": levels = true
    case "--scale": scale = true
    case "--frames": frames = true
    case "--fixed": sync = false
    case "--external": preferExternal = true
    case "--dry": dry = true
    case "--help", "-h": print("  haptic-sweep [--seconds 60] [--from 50] [--to 6000] [--refs 100,200,...] [--level 1] [--fixed] [--external] [--dry]"); exit(0)
    default: fail("unknown option \(a)")
    }
}
guard seconds >= 5, lo >= 10, hi > lo, hi <= 20000 else { fail("sweep: at least 5 s, from 10 Hz up to 20 kHz.") }

if !dry { openMotor() }
signal(SIGINT) { _ in play([], ms: 1, level: 0); print("\n"); exit(0) }

let start = mach_absolute_time()
var t = 0.0
var schedule: [(t: Double, what: String)] = []
func now() -> Double { Double(mach_absolute_time() - start) / ticksPerSecond }
func mark(_ what: String) {
    schedule.append((t, what))
    print(String(format: "  %6.2f s  %@", t, what)); fflush(stdout)
}
/// One motor call takes about 4 ms (sometimes 9), so frames are at least 8 ms: a whole number of periods
/// unless --fixed. Time is read from the clock, not accumulated, so the schedule holds even if a call is slow.
var minFrame = 0.008
func frameLength(_ hz: Double) -> Double {
    guard sync else { return minFrame }
    let p = 1 / hz
    return max(1, (minFrame / p).rounded(.up)) * p
}
func tone(_ hz: Double, _ dur: Double, amp: Float = level) {
    let end = t + dur
    while t < end {
        let frame = frameLength(hz)
        if !dry { play([(hz, 1)], ms: frame * 1000, level: amp) }
        t += frame
        if !dry { waitUntil(start + UInt64(t * ticksPerSecond)); t = max(t, now()) }
    }
}
func silence(_ dur: Double) {
    t += dur
    if !dry { waitUntil(start + UInt64(t * ticksPerSecond)); t = max(t, now()) }
}
func clicks() {
    for _ in 0..<3 { tone(1000, 0.012); silence(0.238) }
}
/// One short burst, 6 ms of 1 kHz: the Gaussian base waveform on its own turned out to make no sound,
/// while a tone burst this short is as good as a click for ringing the plate.
func impulseClick() { tone(1000, 0.006) }

/// Drive curve, from recordings of single tones at six drive levels: below 300 Hz the motor needs everything
/// it has (at 220 Hz it barely moves until half drive), from 300 Hz to 1.5 kHz full drive is badly distorted
/// (at 400 Hz the second harmonic ends up 14 dB above the note) and a third of it is clean, and above that
/// about two thirds is the sweet spot. A chromatic scale then showed 400 to 520 Hz at 35% sitting 12 dB
/// under the low notes, at a room's noise floor, so that stretch gets half. Straight lines in log frequency.
func drive(_ hz: Double) -> Double {
    let pts: [(Double, Double)] = [(250, 1.0), (350, 0.5), (600, 0.5), (1500, 0.35), (2000, 0.7), (4000, 0.7)]
    if hz <= pts[0].0 { return pts[0].1 }
    for i in 1..<pts.count where hz <= pts[i].0 {
        let (a, b) = (pts[i - 1], pts[i])
        let x = (log(hz) - log(a.0)) / (log(b.0) - log(a.0))
        return a.1 + (b.1 - a.1) * x
    }
    return pts.last!.1
}


if frames {
    mark("3 clicks (sync marks)"); clicks(); silence(1.25)
    for (name, hz) in [("D3", 146.8), ("F3", 174.6), ("A3", 220.0), ("C4", 261.6)] {
        for ms in [8.0, 24.0, 48.0, 96.0] {
            minFrame = ms / 1000
            mark(String(format: "%@  %.0f Hz, frames of %.1f ms (at least %.0f ms)", name, hz, frameLength(hz) * 1000, ms))
            tone(hz, 0.75, amp: Float(drive(hz)) * level); silence(0.25)
        }
        silence(0.5)
    }
    minFrame = 0.008
    mark("3 clicks (sync marks)"); clicks()
    mark("end")
    if !dry { play([], ms: 1, level: 0) }
    let csv = "seconds,event\n" + schedule.map { String(format: "%.3f,%@", $0.t, $0.what) }.joined(separator: "\n") + "\n"
    try? csv.write(toFile: "frames-schedule.csv", atomically: true, encoding: .utf8)
    print("\n  schedule written to frames-schedule.csv\n")
    exit(0)
}

/// A reference sine on the Mac's speaker: written as a small WAV and played with afplay, which blocks until done.
func speaker(_ hz: Double, _ seconds: Double) {
    let sr = 44100.0, n = Int(sr * seconds)
    var pcm = [Int16](repeating: 0, count: n)
    for i in 0..<n {
        let x = Double(i) / sr
        let env = min(1, x / 0.02, (seconds - x) / 0.05)      // 20 ms in, 50 ms out
        pcm[i] = Int16(0.4 * 32767 * env * sin(2 * .pi * hz * x))
    }
    var data = Data()
    func u32(_ v: UInt32) { var v = v.littleEndian; data.append(Data(bytes: &v, count: 4)) }
    func u16(_ v: UInt16) { var v = v.littleEndian; data.append(Data(bytes: &v, count: 2)) }
    data.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + n * 2)); data.append("WAVEfmt ".data(using: .ascii)!)
    u32(16); u16(1); u16(1); u32(UInt32(sr)); u32(UInt32(sr) * 2); u16(2); u16(16)
    data.append("data".data(using: .ascii)!); u32(UInt32(n * 2))
    pcm.withUnsafeBufferPointer { data.append(Data(buffer: $0)) }
    let path = NSTemporaryDirectory() + "haptic-ref.wav"
    try? data.write(to: URL(fileURLWithPath: path))
    if dry { t += seconds; return }
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/afplay"); p.arguments = [path]
    try? p.run(); p.waitUntilExit()
    t = max(t, now())
}

if scale {
    mark("3 clicks (sync marks)"); clicks(); silence(1.25)
    let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    for key in 50...72 {   // D3 .. C5
        let hz = 440 * pow(2, Double(key - 69) / 12)
        let amp = flat ? level : Float(drive(hz)) * level
        mark(String(format: "%@%d  %.1f Hz at %.0f%% drive", names[key % 12], key / 12 - 1, hz, amp * 100))
        if compare { speaker(hz, hold * 0.6); silence(0.3) }
        tone(hz, hold, amp: amp); silence(hold / 3)
    }
    silence(0.5); mark("3 clicks (sync marks)"); clicks()
    mark("end")
    if !dry { play([], ms: 1, level: 0) }
    let csv = "seconds,event\n" + schedule.map { String(format: "%.3f,%@", $0.t, $0.what) }.joined(separator: "\n") + "\n"
    try? csv.write(toFile: "scale-schedule.csv", atomically: true, encoding: .utf8)
    print("\n  schedule written to scale-schedule.csv\n")
    exit(0)
}

if levels {
    mark("3 clicks (sync marks)"); clicks(); silence(1.25)
    let drives: [Float] = [0.1, 0.2, 0.35, 0.5, 0.7, 1.0]
    for hz in [150.0, 220.0, 400.0, 1000.0, 2000.0] {
        mark(String(format: "%.0f Hz at %@%% drive, 0.5 s each", hz, drives.map { String(Int($0 * 100)) }.joined(separator: ", ")))
        for d in drives { tone(hz, 0.5, amp: d); silence(0.25) }
        silence(0.5)
    }
    mark("3 clicks (sync marks)"); clicks()
    mark("end")
    if !dry { play([], ms: 1, level: 0) }
    let csv = "seconds,event\n" + schedule.map { String(format: "%.3f,%@", $0.t, $0.what) }.joined(separator: "\n") + "\n"
    try? csv.write(toFile: "levels-schedule.csv", atomically: true, encoding: .utf8)
    print("\n  schedule written to levels-schedule.csv\n")
    exit(0)
}

if impulse {
    mark("3 clicks (sync marks)"); clicks(); silence(1.25)
    mark("10 single 6 ms bursts, 1 s apart: the impulse response")
    for _ in 0..<10 { impulseClick(); silence(1.0) }
    silence(0.5)
    mark("held tones 150 → 450 Hz in 10 Hz steps, 0.4 s each")
    for hz in stride(from: 150.0, through: 450.0, by: 10) { tone(hz, 0.4); silence(0.1) }
    silence(0.5)
    mark("held tones 950 → 1150 Hz in 10 Hz steps, 0.4 s each")
    for hz in stride(from: 950.0, through: 1150.0, by: 10) { tone(hz, 0.4); silence(0.1) }
    silence(0.5)
    mark("3 clicks (sync marks)"); clicks()
    mark("end")
    if !dry { play([], ms: 1, level: 0) }
    let csv = "seconds,event\n" + schedule.map { String(format: "%.3f,%@", $0.t, $0.what) }.joined(separator: "\n") + "\n"
    try? csv.write(toFile: "impulse-schedule.csv", atomically: true, encoding: .utf8)
    print("\n  schedule written to impulse-schedule.csv\n")
    exit(0)
}

mark("3 clicks (sync marks)"); clicks(); silence(1.25)
mark(String(format: "sweep starts: %.0f Hz → %.0f Hz over %.0f s, logarithmic", lo, hi, seconds))
let sweepStart = t
let octaves = log2(hi / lo)
while t - sweepStart < seconds {
    let hz = lo * pow(2, octaves * (t - sweepStart) / seconds)
    let frame = frameLength(hz)
    if !dry { play([(hz, 1)], ms: frame * 1000, level: level) }
    t += frame
    if !dry { waitUntil(start + UInt64(t * ticksPerSecond)); t = max(t, now()) }
}
mark("sweep ends"); silence(1.5)
for hz in refs { mark(String(format: "%.0f Hz for 1 s", hz)); tone(hz, 1); silence(0.5) }
mark("3 clicks (sync marks)"); clicks()
mark("end")
if !dry { play([], ms: 1, level: 0) }

let csv = "seconds,event\n" + schedule.map { String(format: "%.3f,%@", $0.t, $0.what) }.joined(separator: "\n") + "\n"
let path = "sweep-schedule.csv"
try? csv.write(toFile: path, atomically: true, encoding: .utf8)
print("\n  schedule written to \(path). The sweep's frequency at time x seconds after it starts is")
print(String(format: "  %.0f × 2^(%.3f × x / %.0f) Hz.\n", lo, octaves, seconds))
