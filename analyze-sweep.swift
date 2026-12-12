// analyze-sweep · turns a recording of haptic-sweep into the motor's frequency response.
//
//   analyze-sweep recording.m4a [--seconds 60] [--from 50] [--to 6000] [--refs 100,200,...] [--out response]
//   --start <s>: where the sweep begins in the recording, when the automatic search gets it wrong
//
// Finds where the sweep sits in the recording (the time offset at which a spectrogram is brightest along the
// expected sweep path), then reads the level along that path, the 2nd and 3rd harmonics riding on it, the
// level of each reference tone, and the noise floor from the gaps. Writes <out>.csv and <out>.svg and prints
// a summary. The recording can be any format macOS reads; the microphone and the room are part of the result.

import Foundation
import Accelerate
import AVFoundation

var seconds = 60.0, lo = 50.0, hi = 6000.0, outName = "response", startOverride: Double? = nil
var refs: [Double] = [100, 150, 200, 300, 400, 500, 700, 1000, 1500, 2000, 3000, 4000, 5000]
var path: String?
var args = Array(CommandLine.arguments.dropFirst())
func fail(_ m: String) -> Never { FileHandle.standardError.write("\n  analyze-sweep: \(m)\n\n".data(using: .utf8)!); exit(1) }
func num(_ f: String) -> Double { guard let s = args.first, let v = Double(s) else { fail("\(f) needs a number.") }; args.removeFirst(); return v }
while let a = args.first {
    args.removeFirst()
    switch a {
    case "--seconds": seconds = num(a)
    case "--from": lo = num(a)
    case "--to": hi = num(a)
    case "--refs": guard let s = args.first else { fail("--refs needs a list like 20,40,80.") }; refs = s.split(separator: ",").compactMap { Double($0) }; args.removeFirst()
    case "--start": startOverride = num(a)
    case "--out": guard let s = args.first else { fail("--out needs a name.") }; outName = s; args.removeFirst()
    default: if a.hasPrefix("-") { fail("unknown option \(a)") } else { path = a }
    }
}
guard let path else { fail("give it a recording: analyze-sweep recording.m4a") }

// MARK: - Decode to mono

let file: AVAudioFile
do { file = try AVAudioFile(forReading: URL(fileURLWithPath: path)) } catch { fail("couldn't open \(path): \(error.localizedDescription)") }
let sr = file.processingFormat.sampleRate
guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { fail("couldn't allocate the recording.") }
do { try file.read(into: buf) } catch { fail("couldn't read \(path): \(error.localizedDescription)") }
let n = Int(buf.frameLength), ch = Int(file.processingFormat.channelCount)
var mono = [Float](repeating: 0, count: n)
if let data = buf.floatChannelData {
    for c in 0..<ch { var scale = Float(1) / Float(ch); vDSP_vsma(data[c], 1, &scale, mono, 1, &mono, 1, vDSP_Length(n)) }
} else { fail("the recording isn't float PCM after decoding.") }
let duration = Double(n) / sr
print(String(format: "  %@: %.1f s, %.0f Hz, %d channel(s)", path, duration, sr, ch))

// MARK: - Spectrogram (power, dB), 4096-point Hann, 10 ms hop

let win = 4096, half = win / 2, log2n = vDSP_Length(12)
let hop = Int(sr * 0.010)
let binHz = sr / Double(win)
let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
var hann = [Float](repeating: 0, count: win); vDSP_hann_window(&hann, vDSP_Length(win), Int32(vDSP_HANN_NORM))
let frames = max(1, (n - win) / hop)
var spec = [Float](repeating: -120, count: frames * half)       // dB, frame-major
var totalDb = [Float](repeating: -120, count: frames)             // everything from 40 Hz to 10 kHz, dB
let kLoTot = Int(40 / binHz), kHiTot = min(half - 1, Int(10000 / binHz))
var windowed = [Float](repeating: 0, count: win), re = [Float](repeating: 0, count: half), im = re, mags = re
for f in 0..<frames {
    mono.withUnsafeBufferPointer { mp in vDSP_vmul(mp.baseAddress! + f * hop, 1, hann, 1, &windowed, 1, vDSP_Length(win)) }
    re.withUnsafeMutableBufferPointer { rp in im.withUnsafeMutableBufferPointer { ip in
        var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
        windowed.withUnsafeBufferPointer { wp in wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) } }
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(half))
    } }
    var floor: Float = 1e-12, one: Float = 1
    var tot: Float = 0
    mags.withUnsafeBufferPointer { mp in vDSP_sve(mp.baseAddress! + kLoTot, 1, &tot, vDSP_Length(kHiTot - kLoTot)) }
    totalDb[f] = 10 * log10(max(tot, 1e-12))
    vDSP_vsadd(mags, 1, &floor, &mags, 1, vDSP_Length(half))
    spec.withUnsafeMutableBufferPointer { sp in vDSP_vdbcon(mags, 1, &one, sp.baseAddress! + f * half, 1, vDSP_Length(half), 0) }  // 10 log10
}
func level(frame f: Int, hz: Double) -> Float {
    // Peak of the three bins around hz, so a tone a little off-bin still counts fully.
    let k = Int((hz / binHz).rounded())
    guard f >= 0, f < frames, k >= 1, k < half - 1 else { return -120 }
    return max(spec[f * half + k - 1], spec[f * half + k], spec[f * half + k + 1])
}
let octaves = log2(hi / lo)
func sweepHz(_ x: Double) -> Double { lo * pow(2, octaves * x / seconds) }

// MARK: - Find the sweep: the offset where the spectrogram is brightest along its path

let sweepFrames = Int(seconds / 0.010)
let pathFrames = stride(from: 0, to: sweepFrames, by: 5).map { i -> (Int, Double) in (i, sweepHz(Double(i) * 0.010)) }
// Reference tones at their schedule offsets from the sweep start: (frame offset of the tone's middle, hz).
// Scoring them against the gap after each pins the offset down when the sweep itself is harmonically messy.
var refFrames: [(tone: Int, gap: Int, hz: Double)] = []
do {
    var tRef = seconds + 1.5
    for hz in refs { refFrames.append((Int((tRef + 0.5) / 0.010), Int((tRef + 1.25) / 0.010), hz)); tRef += 1.5 }
}
var best = (score: -Float.infinity, frame: 0)
if frames > sweepFrames / 2 {
    for off in 0..<(frames - sweepFrames / 2) {
        var s: Float = 0, count = 0
        for (i, hz) in pathFrames where off + i < frames { s += level(frame: off + i, hz: hz); count += 1 }
        var r: Float = 0
        for ref in refFrames where off + ref.gap < frames {
            let tone = (-20...20).map { level(frame: off + ref.tone + $0, hz: ref.hz) }.reduce(0, +) / 41
            let gap = (-10...10).map { level(frame: off + ref.gap + $0, hz: ref.hz) }.reduce(0, +) / 21
            r += max(0, tone - gap)
        }
        let score = s / Float(max(1, count)) + 2 * r / Float(max(1, refFrames.count))
        if score > best.score { best = (score, off) }
    }
}
let sweepT0 = startOverride ?? Double(best.frame) * 0.010           // seconds into the recording where the sweep starts
if startOverride != nil { best.frame = Int(sweepT0 / 0.010) }
let scheduleT0 = sweepT0 - 2.0                      // the schedule's 0.00 s: the first clicks
print(String(format: "  sweep found starting %.2f s into the recording (schedule zero at %.2f s)", sweepT0, scheduleT0))
guard sweepT0 >= 0, sweepT0 + seconds <= duration + 1 else { fail("the recording doesn't seem to contain the whole sweep.") }

// MARK: - Response along the sweep, harmonics, reference tones, noise

struct Point { var hz: Double; var db: Float; var h2: Float; var h3: Float; var tot: Float }
var points: [Point] = []
for i in stride(from: 0, to: sweepFrames, by: 2) {
    let f = best.frame + i
    let hz = sweepHz(Double(i) * 0.010)
    let fund = level(frame: f, hz: hz)
    points.append(Point(hz: hz, db: fund, h2: 2 * hz < sr / 2 ? level(frame: f, hz: 2 * hz) : -120, h3: 3 * hz < sr / 2 ? level(frame: f, hz: 3 * hz) : -120, tot: f < frames ? totalDb[f] : -120))
}
// Smooth over about a twelfth of an octave.
func smooth(_ v: [Float], _ w: Int) -> [Float] { v.indices.map { i in let a = max(0, i - w), b = min(v.count - 1, i + w); return v[a...b].reduce(0, +) / Float(b - a + 1) } }
let dbS = smooth(points.map(\.db), 6), h2S = smooth(points.map(\.h2), 6), h3S = smooth(points.map(\.h3), 6), totS = smooth(points.map(\.tot), 6)
// Noise floor: the gaps between reference tones (0.5 s each after each tone) and the 1.5 s after the sweep.
var noise: [Float] = []
var refT = sweepT0 + seconds + 1.5
var refLevels: [(hz: Double, db: Float, noise: Float)] = []
for hz in refs {
    let f0 = Int((refT + 0.2) / 0.010), f1 = Int((refT + 0.8) / 0.010)
    let tone = (f0...max(f0, f1)).map { level(frame: $0, hz: hz) }.sorted()
    let g0 = Int((refT + 1.1) / 0.010), g1 = Int((refT + 1.4) / 0.010)
    let gap = (g0...max(g0, g1)).map { level(frame: $0, hz: hz) }.sorted()
    refLevels.append((hz, tone[tone.count / 2], gap[gap.count / 2]))
    noise.append(contentsOf: gap)
    refT += 1.5
}
let peak = dbS.max() ?? 0
let noiseMedian = noise.sorted()[noise.count / 2]

// Band edges: where the smoothed response first and last comes within 10 dB of the peak, and bumps (local maxima).
let idx = dbS.indices
let firstIn = idx.first { dbS[$0] >= peak - 10 }, lastIn = idx.last { dbS[$0] >= peak - 10 }
// A bump is a local maximum that stands at least 3 dB above the lowest point within a third of an octave
// on each side.
var bumps: [(hz: Double, db: Float)] = []
let w = max(5, Int(Double(dbS.count) / octaves / 3))      // a third of an octave in samples
for i in w..<(dbS.count - w) where dbS[i] >= peak - 25 && dbS[i] == dbS[(i - w)...(i + w)].max() {
    let left = dbS[(i - w)..<i].min()!, right = dbS[(i + 1)...(i + w)].min()!
    if dbS[i] - max(left, right) >= 3 { bumps.append((points[i].hz, dbS[i])) }
}

// MARK: - Report

print("")
print(String(format: "  loudest at %.0f Hz. Within 10 dB of that from %.0f Hz to %.0f Hz. Noise floor (gaps) %.0f dB, so the peak sits %.0f dB above it.",
             points[dbS.firstIndex(of: peak)!].hz, points[firstIn ?? 0].hz, points[lastIn ?? 0].hz, noiseMedian, peak - noiseMedian))
print("  bumps (local maxima within 20 dB of the peak): " + bumps.map { String(format: "%.0f Hz (%.0f dB)", $0.hz, $0.db - peak) }.joined(separator: ", "))
print("")
print("  response in third-octave steps, dB relative to the peak. total: everything the motor put out at that moment")
print("  (40 Hz to 10 kHz), on the same scale. The gap between total and the fundamental is how much is not the note.")
print("  h2, h3: 2nd and 3rd harmonic relative to the fundamental.")
var hz = lo
while hz <= hi {
    if let i = points.firstIndex(where: { $0.hz >= hz }) {
        let bar = String(repeating: "█", count: max(0, min(40, Int((dbS[i] - noiseMedian) / 2))))
        print(String(format: "  %5.0f Hz  %6.1f dB  total %6.1f  h2 %6.1f  h3 %6.1f  %@", hz, dbS[i] - peak, totS[i] - peak, h2S[i] - dbS[i], h3S[i] - dbS[i], bar))
    }
    hz *= pow(2, 1.0 / 3)
}
print("")
print("  reference tones, dB relative to the peak (and how far above the gap after each):")
for r in refLevels { print(String(format: "  %5.0f Hz  %6.1f dB   %+.0f dB over the gap", r.hz, r.db - peak, r.db - r.noise)) }

// CSV and SVG
var csv = "hz,db_rel_peak,total_rel_peak,h2_rel_fund,h3_rel_fund\n"
for (i, p) in points.enumerated() { csv += String(format: "%.1f,%.2f,%.2f,%.2f,%.2f\n", p.hz, dbS[i] - peak, totS[i] - peak, h2S[i] - dbS[i], h3S[i] - dbS[i]) }
try? csv.write(toFile: outName + ".csv", atomically: true, encoding: .utf8)

let W = 900.0, H = 420.0, L = 60.0, R = 20.0, T = 30.0, B = 50.0
func x(_ hz: Double) -> Double { L + (W - L - R) * log2(hz / lo) / octaves }
func y(_ db: Float) -> Double { T + (H - T - B) * Double(max(0, min(70, peak + 5 - db))) / 70 }
var svg = "<svg xmlns='http://www.w3.org/2000/svg' width='\(Int(W))' height='\(Int(H))' font-family='Helvetica, Arial, sans-serif' font-size='11'>\n<rect width='100%' height='100%' fill='white'/>\n"
for g in [50.0, 100, 200, 500, 1000, 2000, 4000, 6000] where g >= lo && g <= hi {
    svg += "<line x1='\(x(g))' y1='\(T)' x2='\(x(g))' y2='\(H - B)' stroke='#ddd'/><text x='\(x(g))' y='\(H - B + 16)' text-anchor='middle'>\(Int(g)) Hz</text>\n"
}
for d in stride(from: 0, through: -60, by: -10) {
    svg += "<line x1='\(L)' y1='\(y(peak + Float(d)))' x2='\(W - R)' y2='\(y(peak + Float(d)))' stroke='#eee'/><text x='\(L - 6)' y='\(y(peak + Float(d)) + 4)' text-anchor='end'>\(d) dB</text>\n"
}
svg += "<line x1='\(L)' y1='\(y(noiseMedian))' x2='\(W - R)' y2='\(y(noiseMedian))' stroke='#c66' stroke-dasharray='4 3'/><text x='\(W - R)' y='\(y(noiseMedian) - 4)' text-anchor='end' fill='#c66'>noise floor</text>\n"
func poly(_ v: [Float], _ color: String, _ width: Double) -> String {
    "<polyline fill='none' stroke='\(color)' stroke-width='\(width)' points='" + points.indices.map { String(format: "%.1f,%.1f", x(points[$0].hz), y(v[$0])) }.joined(separator: " ") + "'/>\n"
}
svg += poly(totS, "#bbb", 1.5) + poly(h3S, "#9cf", 1) + poly(h2S, "#69c", 1) + poly(dbS, "#222", 2)
for r in refLevels { svg += "<circle cx='\(x(r.hz))' cy='\(y(r.db))' r='4' fill='#e63'/>\n" }
svg += "<text x='\(L)' y='18' font-size='13'>Trackpad motor response from \(path.split(separator: "/").last ?? ""): fundamental (black), total output (grey), 2nd harmonic (blue), 3rd (light blue), reference tones (orange)</text>\n</svg>\n"
try? svg.write(toFile: outName + ".svg", atomically: true, encoding: .utf8)
print("\n  wrote \(outName).csv and \(outName).svg\n")
