// Builds seamless looping AAC files from the source recordings in Assets/source.
// usage: swift scripts/make_loops.swift Assets/source Assets/Sounds
import AVFoundation

let args = CommandLine.arguments
let srcDir = URL(fileURLWithPath: args[1]), outDir = URL(fileURLWithPath: args[2])
let sr = 44_100.0
let maxSeconds = 48.0, fadeSeconds = 4.0
let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 2, interleaved: false)!

func load(_ url: URL) -> [[Float]] {
    let f = try! AVAudioFile(forReading: url)
    let conv = AVAudioConverter(from: f.processingFormat, to: fmt)!
    let inBuf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
    try! f.read(into: inBuf)
    let outCap = AVAudioFrameCount(Double(f.length) * sr / f.processingFormat.sampleRate) + 4096
    let outBuf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: outCap)!
    var given = false
    var err: NSError?
    conv.convert(to: outBuf, error: &err) { _, status in
        if given { status.pointee = .endOfStream; return nil }
        given = true; status.pointee = .haveData; return inBuf
    }
    if let err { fatalError("\(err)") }
    let n = Int(outBuf.frameLength)
    return (0..<2).map { Array(UnsafeBufferPointer(start: outBuf.floatChannelData![$0], count: n)) }
}

try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
for file in try! FileManager.default.contentsOfDirectory(at: srcDir, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) where file.pathExtension == "mp3" {
    var ch = load(file)
    let skip = Int(1.0 * sr)                                 // skip fade-in / handling noise
    let total = ch[0].count
    let take = min(total - skip, Int(maxSeconds * sr))
    let start = total > Int((maxSeconds + 2) * sr) ? (total - take) / 2 : skip   // middle of long files
    ch = ch.map { Array($0[start..<(start + take)]) }
    let x = Int(fadeSeconds * sr), len = take - x
    var out = [[Float]](repeating: [Float](repeating: 0, count: len), count: 2)
    for c in 0..<2 {
        for i in 0..<len { out[c][i] = ch[c][i] }
        for i in 0..<x {   // equal-power blend of the tail into the head
            let a = Float(i) / Float(x) * .pi / 2
            out[c][i] = ch[c][i] * sinf(a) + ch[c][len + i] * cosf(a)
        }
    }
    // normalise to a common RMS (-24 dBFS), cap the peak
    var sum: Double = 0
    for c in 0..<2 { for v in out[c] { sum += Double(v * v) } }
    let rms = Float(sqrt(sum / Double(len * 2)))
    var g = 0.063 / max(rms, 1e-6)
    let peak = out.flatMap { $0 }.map { abs($0) }.max() ?? 1
    g = min(g, 0.9 / peak)
    // soft-limit peaks: crackle-heavy campfire hard (2.5x RMS), everything else gently (7x RMS)
    let name = file.deletingPathExtension().lastPathComponent
    let ceiling: Float = (name == "fire" ? 2.5 : 7) * 0.063
    for c in 0..<2 { for i in 0..<len {
        let v = out[c][i] * g
        out[c][i] = ceiling * tanhf(v / ceiling) / g
    } }
    let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(len))!
    buf.frameLength = AVAudioFrameCount(len)
    for c in 0..<2 { for i in 0..<len { buf.floatChannelData![c][i] = out[c][i] * g } }
    let dst = outDir.appendingPathComponent(file.deletingPathExtension().lastPathComponent + ".m4a")
    try? FileManager.default.removeItem(at: dst)
    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sr, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000]
    let w = try! AVAudioFile(forWriting: dst, settings: settings)
    try! w.write(from: buf)
    print("\(dst.lastPathComponent): \(Double(len)/sr) s, gain \(g), rms was \(rms)")
}
