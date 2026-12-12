// pitchout: for each "t0 t1" window on stdin, the three strongest spectral peaks between 120 and 1200 Hz
// (parabolic interpolation), as CSV: t0,p1_hz,p1_db,p2_hz,p2_db,p3_hz,p3_db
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
print("t0,p1_hz,p1_db,p2_hz,p2_db,p3_hz,p3_db")
while let line = readLine() {
    let p = line.split(separator: " ").compactMap { Double($0) }
    guard p.count == 2 else { continue }
    let sp = avgSpectrum(p[0], p[1])
    let k0 = Int(120 / binHz), k1 = Int(1200 / binHz)
    var peaks: [(hz: Double, db: Float)] = []
    for k in (k0 + 1)..<k1 where sp[k] > sp[k - 1] && sp[k] >= sp[k + 1] {
        // local max over ±8 bins (±47 Hz) so one peak per resonance
        let lo = max(k0, k - 8), hi = min(k1, k + 8)
        if sp[k] == sp[lo...hi].max() {
            let a = Double(sp[k - 1]), b = Double(sp[k]), c = Double(sp[k + 1])
            let d = 0.5 * (a - c) / (a - 2 * b + c)
            peaks.append(((Double(k) + (d.isFinite ? d : 0)) * binHz, sp[k]))
        }
    }
    peaks.sort { $0.db > $1.db }
    var out = String(format: "%.2f", p[0])
    for i in 0..<3 { out += i < peaks.count ? String(format: ",%.1f,%.1f", peaks[i].hz, peaks[i].db) : ",," }
    print(out)
}
