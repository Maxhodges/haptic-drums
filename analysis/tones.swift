// tones: reads "hz t0 t1" lines from stdin; for each window prints the level at hz (peak within ±4%), at 2hz and
// 3hz, the total 60 Hz-10 kHz, and the loudest frequency outside ±4% of hz, 2hz, 3hz. Usage: tones file.wav < windows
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
    if count == 0 { pos = Int(t0 * sr); if pos + win <= n { return avgSpectrum(t0, Double(pos + win + 1) / sr) } }
    return acc.map { 10 * log10($0 / Float(max(1, count)) + 1e-12) }
}
func peakNear(_ sp: [Float], _ hz: Double, _ tol: Double) -> (hz: Double, db: Float) {
    let k0 = max(1, Int(hz * (1 - tol) / binHz)), k1 = min(half - 2, Int(hz * (1 + tol) / binHz))
    var best = k0
    for k in k0...k1 where sp[k] > sp[best] { best = k }
    return (Double(best) * binHz, sp[best])
}
print("hz,t0,fund_hz,fund_db,h2_db,h3_db,total_db,other_hz,other_db")
while let line = readLine() {
    let p = line.split(separator: " ").compactMap { Double($0) }
    guard p.count == 3 else { continue }
    let (hz, t0, t1) = (p[0], p[1], p[2])
    let sp = avgSpectrum(t0, t1)
    let f = peakNear(sp, hz, 0.04), h2 = peakNear(sp, 2 * hz, 0.04), h3 = peakNear(sp, 3 * hz, 0.04)
    let k0 = Int(60 / binHz), k1 = Int(10000 / binHz)
    var tot: Float = 0
    for k in k0..<k1 { tot += pow(10, sp[k] / 10) }
    var best = -1, bestDb: Float = -200
    for k in k0..<k1 {
        let fk = Double(k) * binHz
        if abs(fk - hz) / hz < 0.04 || abs(fk - 2 * hz) / hz < 0.08 || abs(fk - 3 * hz) / hz < 0.12 { continue }
        if sp[k] > bestDb { bestDb = sp[k]; best = k }
    }
    print(String(format: "%.0f,%.2f,%.0f,%.1f,%.1f,%.1f,%.1f,%.0f,%.1f", hz, t0, f.hz, f.db, h2.db, h3.db, 10 * log10(tot), Double(best) * binHz, bestDb))
}
