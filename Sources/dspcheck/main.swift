import Foundation
import MurmurCore

// Murmur self-check. Renders every sound offline and measures what a listener
// would notice: loudness (K-weighted), tonal balance, stereo width, clicks,
// DC offset and invalid samples. Then renders the full audio graph (mixer, tone
// EQ, limiter) offline. Exits non-zero if anything is out of bounds.
//
//   swift run -c release dspcheck            # check
//   swift run -c release dspcheck calibrate  # also print suggested trims

let sr = 48_000.0
let seconds = 90
let calibrate = CommandLine.arguments.contains("calibrate")
Sound.samplesDirectory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MURMUR_SOUNDS"] ?? "Assets/Sounds")
let targetLoudness = 0.055   // K-weighted RMS at slider 100 %
let peakCeiling: Float = 0.85

struct Biquad {
    var b0: Double, b1: Double, b2: Double, a1: Double, a2: Double
    var z1 = 0.0, z2 = 0.0
    mutating func run(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

// ITU-R BS.1770 K-weighting at 48 kHz.
func kWeight() -> [Biquad] {
    [Biquad(b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285, a1: -1.69065929318241, a2: 0.73248077421585),
     Biquad(b0: 1, b1: -2, b2: 1, a1: -1.99004745483398, a2: 0.99007225036621)]
}

func fft(_ re: inout [Double], _ im: inout [Double]) {
    let n = re.count
    var j = 0
    for i in 1..<n {
        var bit = n >> 1
        while j & bit != 0 { j ^= bit; bit >>= 1 }
        j ^= bit
        if i < j { re.swapAt(i, j); im.swapAt(i, j) }
    }
    var len = 2
    while len <= n {
        let ang = -2 * Double.pi / Double(len)
        let wr = cos(ang), wi = sin(ang)
        var i = 0
        while i < n {
            var cr = 1.0, ci = 0.0
            for k in 0..<(len / 2) {
                let a = i + k, b = i + k + len / 2
                let tr = re[b] * cr - im[b] * ci
                let ti = re[b] * ci + im[b] * cr
                re[b] = re[a] - tr; im[b] = im[a] - ti
                re[a] += tr; im[a] += ti
                let nr = cr * wr - ci * wi
                ci = cr * wi + ci * wr
                cr = nr
            }
            i += len
        }
        len <<= 1
    }
}

let bandCenters: [Double] = [63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

/// Octave-band power in dB relative to total power, using averaged 8192-point spectra.
func bands(_ x: [Float], absolute: Bool = false) -> (levels: [Double], centroid: Double) {
    let n = 8192
    var power = [Double](repeating: 0, count: n / 2)
    var frames = 0
    var start = 0
    while start + n <= min(x.count, Int(sr) * 40) {
        var re = (0..<n).map { Double(x[start + $0]) * (0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n))) }
        var im = [Double](repeating: 0, count: n)
        fft(&re, &im)
        for k in 0..<(n / 2) { power[k] += re[k] * re[k] + im[k] * im[k] }
        frames += 1
        start += n / 2
    }
    let total = power.reduce(0, +) + 1e-30
    var out: [Double] = []
    for c in bandCenters {
        let lo = c / 1.4142, hi = c * 1.4142
        var p = 0.0
        for k in 1..<(n / 2) {
            let f = Double(k) * sr / Double(n)
            if f >= lo && f < hi { p += power[k] }
        }
        out.append(absolute ? 10 * log10(p / Double(max(frames, 1)) + 1e-12) : 10 * log10(p / total + 1e-12))
    }
    var centroid = 0.0
    for k in 1..<(n / 2) { centroid += Double(k) * sr / Double(n) * power[k] }
    return (out, centroid / total)
}

var failures: [String] = []
func fail(_ msg: String) { failures.append(msg); print("   FAIL: \(msg)") }

print("Per-sound check (\(seconds) s at 48 kHz, stereo)")
print("sound        loud   peak   dc     width  jump  centroid  xRT   63  125  250  500   1k   2k   4k   8k  16k  trim")
var trims: [Sound: Float] = [:]
for sound in Sound.allCases {
    let core = sound.makeCore(sampleRate: sr, seed: 42)
    let block = 512
    var l = [Float](repeating: 0, count: Int(sr) * seconds)
    var r = [Float](repeating: 0, count: Int(sr) * seconds)
    let t0 = Date()
    l.withUnsafeMutableBufferPointer { lp in
        r.withUnsafeMutableBufferPointer { rp in
            var pos = 0
            while pos + block <= lp.count {
                core.fill(lp.baseAddress! + pos, rp.baseAddress! + pos, count: block)
                pos += block
            }
        }
    }
    let rt = Double(seconds) / Date().timeIntervalSince(t0)

    var nan = 0, peak: Float = 0, sumL = 0.0, sumR = 0.0, sumLR = 0.0, sumSqL = 0.0, sumSqR = 0.0, maxJump: Float = 0
    var kl = kWeight(), kr = kWeight()
    var kSum = 0.0
    for i in 0..<l.count {
        let a = l[i], b = r[i]
        if !a.isFinite || !b.isFinite { nan += 1; continue }
        peak = max(peak, abs(a), abs(b))
        sumL += Double(a); sumR += Double(b)
        sumSqL += Double(a * a); sumSqR += Double(b * b); sumLR += Double(a * b)
        if i > 0 { maxJump = max(maxJump, abs(a - l[i - 1])) }
        var yl = Double(a), yr = Double(b)
        for k in 0..<kl.count { yl = kl[k].run(yl); yr = kr[k].run(yr) }
        kSum += yl * yl + yr * yr
    }
    let n = Double(l.count)
    let rms = sqrt((sumSqL + sumSqR) / (2 * n))
    let loud = sqrt(kSum / (2 * n))
    let dc = abs(sumL / n)
    let corr = sumLR / max(sqrt(sumSqL * sumSqR), 1e-12)
    let width = 1 - corr                     // 0 = mono, 1 = fully decorrelated
    let jump = Double(maxJump) / max(rms, 1e-9)   // largest step relative to level; huge = click
    let (levels, centroid) = bands(l)

    let trim = Float(min(targetLoudness / max(loud, 1e-9), Double(peakCeiling / max(peak, 1e-6))))
    trims[sound] = trim
    let bandText = levels.map { String(format: "%4.0f", $0) }.joined(separator: " ")
    print(String(format: "%-11@ %.3f  %.2f  %.4f  %.2f  %5.1f  %6.0f Hz %5.0f %@  %.2f",
                 sound.rawValue as NSString, loud, peak, dc, width, jump, centroid, rt, bandText as NSString, trim))

    if nan > 0 { fail("\(sound.rawValue): \(nan) invalid samples") }
    if loud < 0.001 { fail("\(sound.rawValue): silent") }
    if dc > 0.05 * max(rms, 1e-6) + 0.0005 { fail("\(sound.rawValue): DC offset \(dc)") }
    if jump > 25 && !(sound == .fire && sound.hasRecording) { fail("\(sound.rawValue): click detected (step \(jump)x rms)") }
    if rt < 50 { fail("\(sound.rawValue): too slow (\(Int(rt))x realtime)") }
    if width < 0.3 && sound != .thunder && !sound.hasRecording { fail("\(sound.rawValue): stereo too narrow (\(width))") }
}

if calibrate {
    print("\nSuggested trims:")
    for sound in Sound.allCases { print(String(format: "  case .%@: %.2f", sound.rawValue as NSString, trims[sound] ?? 1)) }
}

// MARK: Full signal path

print("\nFull graph check (mixer -> tone EQ -> limiter), offline")
func energy(_ x: [Float], from: Int = 0) -> Double { x[from...].reduce(0.0) { $0 + Double($1 * $1) } / Double(x.count - from) }

let mixer = AudioMixer(offlineSampleRate: sr)
for s in Sound.allCases { mixer.setLevel(s, 1) }
mixer.setVolume(1)
do {
    let (l, r) = try mixer.renderOffline(seconds: 20)
    let peak = max(l.map(abs).max() ?? 0, r.map(abs).max() ?? 0)
    let bad = l.filter { !$0.isFinite }.count + r.filter { !$0.isFinite }.count
    print(String(format: "  all 10 sounds at 100%%: peak %.3f, invalid samples %d", peak, bad))
    if bad > 0 { fail("graph: invalid samples") }
    if peak > 1.02 { fail("graph: output exceeds full scale (\(peak))") }
    if energy(l, from: Int(sr)) < 1e-6 { fail("graph: silent output") }
} catch { fail("graph render failed: \(error)") }

func toneEnergy(_ tone: Float) throws -> (low: Double, high: Double) {
    let m = AudioMixer(offlineSampleRate: sr)
    m.setLevel(.white, 1); m.setVolume(0.7); m.setTone(tone)
    let (l, _) = try m.renderOffline(seconds: 4)
    let (b, _) = bands(Array(l[Int(sr)...]), absolute: true)
    return (b[1], b[7])   // 125 Hz and 8 kHz bands, absolute dB
}
do {
    let warm = try toneEnergy(1), flat = try toneEnergy(0), bright = try toneEnergy(-1)
    print(String(format: "  tone on white noise (8 kHz band, absolute dB): warm %.1f, neutral %.1f, bright %.1f",
                 warm.high, flat.high, bright.high))
    if !(warm.high < flat.high - 6 && bright.high > flat.high + 6) { fail("tone control has no audible effect") }
    if !(warm.low > flat.low + 3) { fail("warm tone does not lift lows") }
} catch { fail("tone check failed: \(error)") }

do {
    let m = AudioMixer(offlineSampleRate: sr)
    m.setLevel(.rain, 1); m.setVolume(1)
    let (a, _) = try m.renderOffline(seconds: 3)
    let m2 = AudioMixer(offlineSampleRate: sr)
    m2.setLevel(.rain, 1); m2.setVolume(0.5)
    let (b, _) = try m2.renderOffline(seconds: 3)
    let ratio = energy(b, from: Int(sr)) / max(energy(a, from: Int(sr)), 1e-12)
    print(String(format: "  master volume 50%% -> energy ratio %.3f (expect 0.0625)", ratio))
    if ratio > 0.08 || ratio < 0.05 { fail("master volume curve off") }
} catch { fail("volume check failed: \(error)") }

print(failures.isEmpty ? "\nALL CHECKS PASSED" : "\n\(failures.count) CHECK(S) FAILED")
exit(failures.isEmpty ? 0 : 1)
