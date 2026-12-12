// ringdown: finds short bursts in a recording, averages the spectrum of the ring-down after each, lists the
// modes (peaks) and fits each mode's decay. Usage: ringdown file.wav
import Foundation
import Accelerate
import AVFoundation
let path = CommandLine.arguments[1]
let file = try! AVAudioFile(forReading: URL(fileURLWithPath: path))
let sr = file.processingFormat.sampleRate
let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
try! file.read(into: buf)
let n = Int(buf.frameLength), ch = Int(file.processingFormat.channelCount)
var mono = [Float](repeating: 0, count: n)
for c in 0..<ch { var s = Float(1) / Float(ch); vDSP_vsma(buf.floatChannelData![c], 1, &s, mono, 1, &mono, 1, vDSP_Length(n)) }
// 1. bursts: 5 ms energy, 12 dB above the running median, at least 0.2 s apart
let blk = Int(sr * 0.005)
var energy: [Float] = []
var i = 0
while i + blk <= n { var e: Float = 0; mono.withUnsafeBufferPointer { vDSP_measqv($0.baseAddress! + i, 1, &e, vDSP_Length(blk)) }; energy.append(10 * log10(e + 1e-12)); i += blk }
let median = energy.sorted()[energy.count / 2]
var bursts: [Int] = []
for (k, e) in energy.enumerated() where e > median + 12 {
    if let last = bursts.last, k * blk - last < Int(sr * 0.2) { continue }
    bursts.append(k * blk)
}
// Optional: burst times in seconds on the command line, used instead of the detected ones.
if CommandLine.arguments.count > 2 { bursts = CommandLine.arguments.dropFirst(2).compactMap { Double($0) }.map { Int($0 * sr) } }
print(String(format: "  %d bursts: %@", bursts.count, bursts.map { String(format: "%.2f", Double($0) / sr) }.joined(separator: " ")))
// 2. spectrum over time after each burst: 2048-point windows (43 ms), 10 ms hops, 20 ms to 500 ms after it
let win = 2048, half = win / 2, log2n = vDSP_Length(11), hop = Int(sr * 0.010), binHz = sr / Double(win)
let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
var hann = [Float](repeating: 0, count: win); vDSP_hann_window(&hann, vDSP_Length(win), Int32(vDSP_HANN_NORM))
var w = [Float](repeating: 0, count: win), re = [Float](repeating: 0, count: half), im = re, mags = re
func spectrum(at pos: Int) -> [Float] {
    mono.withUnsafeBufferPointer { mp in vDSP_vmul(mp.baseAddress! + pos, 1, hann, 1, &w, 1, vDSP_Length(win)) }
    re.withUnsafeMutableBufferPointer { rp in im.withUnsafeMutableBufferPointer { ip in
        var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
        w.withUnsafeBufferPointer { wp in wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) } }
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(half))
    } }
    return mags.map { 10 * log10($0 + 1e-12) }
}
let steps = 48   // 20 ms .. 500 ms
var avg = [[Float]](repeating: [Float](repeating: 0, count: half), count: steps)
var used = 0
for b in bursts {
    guard b + Int(sr * 0.55) + win < n else { continue }
    for s in 0..<steps {
        let sp = spectrum(at: b + Int(sr * 0.020) + s * hop)
        for k in 0..<half { avg[s][k] += sp[k] }
    }
    used += 1
}
guard used > 0 else { print("  no usable bursts"); exit(0) }
for s in 0..<steps { for k in 0..<half { avg[s][k] /= Float(used) } }
// noise: the spectrum well after the last burst's ring-down (the quietest 10 ms frames overall are not needed; use 0.6-0.9 s after each burst)
var noise = [Float](repeating: 0, count: half)
for b in bursts where b + Int(sr * 0.95) + win < n { for s in 0..<10 { let sp = spectrum(at: b + Int(sr * 0.6) + s * hop); for k in 0..<half { noise[k] += sp[k] } } }
for k in 0..<half { noise[k] /= Float(10 * used) }
// early spectrum (20-120 ms) for mode finding
var early = [Float](repeating: 0, count: half)
for s in 0..<10 { for k in 0..<half { early[k] += avg[s][k] / 10 } }
let kLo = Int(80 / binHz), kHi = Int(8000 / binHz)
var modes: [(hz: Double, db: Float, above: Float, t60: Double)] = []
for k in (kLo + 2)..<(kHi - 2) where early[k] >= early[k - 1] && early[k] > early[k + 1] && early[k] == early[(k - 2)...(k + 2)].max() {
    let above = early[k] - noise[k]
    guard above > 12 else { continue }
    // decay: least-squares slope of dB over the frames where the mode is still 6 dB above noise
    var xs: [Double] = [], ys: [Double] = []
    for s in 0..<steps where avg[s][k] > noise[k] + 6 { xs.append(Double(s) * 0.010); ys.append(Double(avg[s][k])) }
    var t60 = 0.0
    if xs.count >= 4 {
        let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
        var num = 0.0, den = 0.0
        for j in 0..<xs.count { num += (xs[j] - mx) * (ys[j] - my); den += (xs[j] - mx) * (xs[j] - mx) }
        let slope = den > 0 ? num / den : 0        // dB per second, negative
        t60 = slope < -1 ? 60 / -slope : 9.99
    }
    modes.append((Double(k) * binHz, early[k], above, t60))
}
modes.sort { $0.db > $1.db }
print("  modes ringing after a burst (averaged over \(used) bursts), loudest first:")
print("    Hz     level   above noise   T60 (time to fade 60 dB)")
for m in modes.prefix(20) { print(String(format: "  %6.0f  %6.1f dB  %6.1f dB     %@", m.hz, m.db, m.above, m.t60 > 9 ? "longer than measured" : String(format: "%.2f s", m.t60))) }
