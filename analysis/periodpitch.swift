// periodpitch: for each "t0 t1" window on stdin, the pitch by harmonic spacing (the candidate f0 whose
// harmonics 1..6 carry the most energy above the floor), plus the loudest peak. CSV: t0,f0_hz,f0_score,peak_hz,peak_db
import Foundation
import Accelerate
import AVFoundation
let file = try! AVAudioFile(forReading: URL(fileURLWithPath: CommandLine.arguments[1]))
let sr = file.processingFormat.sampleRate
let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
try! file.read(into: buf)
let n = Int(buf.frameLength), ch = Int(file.processingFormat.channelCount)
var mono = [Float](repeating: 0, count: n)
for c in 0..<ch { var s = Float(1) / Float(ch); vDSP_vsma(buf.floatChannelData![c], 1, &s, mono, 1, &mono, 1, vDSP_Length(n)) }
let win = 8192, half = win / 2, log2n = vDSP_Length(13), hop = win / 4, binHz = sr / Double(win)
let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
var hann = [Float](repeating: 0, count: win); vDSP_hann_window(&hann, vDSP_Length(win), Int32(vDSP_HANN_NORM))
var w = [Float](repeating: 0, count: win), re = [Float](repeating: 0, count: half), im = re, mags = re
func avgSpectrum(_ t0: Double, _ t1: Double) -> [Float] {
    var acc = [Float](repeating: 0, count: half); var count = 0
    var pos = Int(t0 * sr)
    while pos + win <= min(n, Int(t1 * sr)) {
        mono.withUnsafeBufferPointer { mp in vDSP_vmul(mp.baseAddress! + pos, 1, hann, 1, &w, 1, vDSP_Length(win)) }
        re.withUnsafeMutableBufferPointer { rp in im.withUnsafeMutableBufferPointer { ip in
            var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
            w.withUnsafeBufferPointer { wp in wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) } }
            vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
            vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(half))
        } }
        for k in 0..<half { acc[k] += mags[k] }
        count += 1; pos += hop
    }
    return acc.map { 10 * log10($0 / Float(max(1, count)) + 1e-12) }
}
print("t0,f0_hz,f0_score,peak_hz,peak_db")
while let line = readLine() {
    let p = line.split(separator: " ").compactMap { Double($0) }
    guard p.count == 2 else { continue }
    let sp = avgSpectrum(p[0], p[1])
    let floor = sp[Int(100 / binHz)..<Int(3000 / binHz)].sorted()[Int(Double(Int(3000 / binHz) - Int(100 / binHz)) * 0.5)]
    func level(_ hz: Double) -> Float {   // best bin within ±1.5% of hz, above the floor
        let k0 = max(1, Int(hz * 0.992 / binHz)), k1 = min(half - 1, Int(hz * 1.008 / binHz) + 1)
        return max(0, sp[k0...k1].max()! - floor)
    }
    // score every candidate, then take the middle of the plateau at the top so the estimate is not biased low
    var scores: [(f: Double, s: Float)] = []
    var f = 100.0
    while f <= 700 {
        var s: Float = 0
        for h in 1...6 { s += level(f * Double(h)) * (h == 1 ? 1.5 : 1) }
        scores.append((f, s)); f += 0.5
    }
    let top = scores.map(\.s).max()!
    let plateau = scores.filter { $0.s >= top - 0.5 }
    let best = plateau[plateau.count / 2]
    var pk = Int(120 / binHz)
    for k in Int(120 / binHz)..<Int(1200 / binHz) where sp[k] > sp[pk] { pk = k }
    print(String(format: "%.2f,%.1f,%.1f,%.1f,%.1f", p[0], best.f, best.s, Double(pk) * binHz, sp[pk]))
}
