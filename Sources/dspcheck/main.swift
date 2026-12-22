import Foundation
import MurmurCore

// Renders each sound offline and reports level, peak, NaNs and CPU cost.
let sr = 48_000.0
let seconds = 60
let block = 512
let target: Float = 0.1   // desired RMS at full slider before the level curve

print("sound        rms     peak    nan  xRealtime  suggestedTrim")
var failed = false
for sound in Sound.allCases {
    let core = sound.makeCore(sampleRate: sr, seed: 42)
    var buf = [Float](repeating: 0, count: block)
    var sum = 0.0, peak: Float = 0, nans = 0, total = 0
    let start = Date()
    buf.withUnsafeMutableBufferPointer { p in
        for _ in 0..<(Int(sr) * seconds / block) {
            core.fill(p.baseAddress!, count: block)
            for v in p {
                if !v.isFinite { nans += 1; continue }
                sum += Double(v * v); peak = max(peak, abs(v)); total += 1
            }
        }
    }
    let elapsed = Date().timeIntervalSince(start)
    let rms = Float(sqrt(sum / Double(total)))
    let rt = Double(seconds) / elapsed
    if nans > 0 || rms == 0 { failed = true }
    print(String(format: "%-11@ %.4f  %.3f  %4d  %8.0fx  %.2f", sound.rawValue as NSString, rms, peak, nans, rt, target / max(rms, 1e-6)))
}
exit(failed ? 1 : 0)
