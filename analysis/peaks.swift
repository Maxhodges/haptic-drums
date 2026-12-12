// peaks: for every 50 ms of a recording, the strongest frequency above 60 Hz, its level, and the total level.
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
let win = 8192, half = win / 2, log2n = vDSP_Length(13), hop = Int(sr * 0.05), binHz = sr / Double(win)
let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
var hann = [Float](repeating: 0, count: win); vDSP_hann_window(&hann, vDSP_Length(win), Int32(vDSP_HANN_NORM))
var w = [Float](repeating: 0, count: win), re = [Float](repeating: 0, count: half), im = re, mags = re
print("t,peak_hz,peak_db,total_db")
var pos = 0
while pos + win <= n {
    mono.withUnsafeBufferPointer { mp in vDSP_vmul(mp.baseAddress! + pos, 1, hann, 1, &w, 1, vDSP_Length(win)) }
    re.withUnsafeMutableBufferPointer { rp in im.withUnsafeMutableBufferPointer { ip in
        var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
        w.withUnsafeBufferPointer { wp in wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) } }
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(half))
    } }
    let k0 = Int(60 / binHz), k1 = min(half - 2, Int(20000 / binHz))
    var best = k0
    for k in k0...k1 where mags[k] > mags[best] { best = k }
    // parabolic interpolation on log magnitude
    let a = log(Double(mags[best - 1]) + 1e-12), b = log(Double(mags[best]) + 1e-12), c = log(Double(mags[best + 1]) + 1e-12)
    let d = a - 2 * b + c
    let p = d < 0 ? max(-0.5, min(0.5, 0.5 * (a - c) / d)) : 0
    var tot: Float = 0
    mags.withUnsafeBufferPointer { mp in vDSP_sve(mp.baseAddress! + k0, 1, &tot, vDSP_Length(k1 - k0)) }
    print(String(format: "%.2f,%.1f,%.1f,%.1f", Double(pos) / sr, (Double(best) + p) * binHz, 10 * log10(Double(mags[best]) + 1e-12), 10 * log10(Double(tot) + 1e-12)))
    pos += hop
}
