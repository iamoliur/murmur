import AVFoundation
import AudioToolbox
import Foundation

/// Plays any mix of `Sound`s through a single AVAudioEngine.
///
/// Signal path: one source node per sound -> main mixer -> tone EQ -> peak limiter -> output.
///
/// Levels are shared with the audio thread through raw pointers (single Float
/// reads/writes), so the UI never blocks audio and audio never takes a lock.
public final class AudioMixer {
    private let engine = AVAudioEngine()
    private let eq = AVAudioUnitEQ(numberOfBands: 2)
    private let limiter: AVAudioUnitEffect
    private var voices: [Voice] = []
    private var builtSampleRate: Double = 0
    private let levels: [Sound: UnsafeMutablePointer<Float>]
    private let master: UnsafeMutablePointer<Float>
    private let volume: UnsafeMutablePointer<Float>
    private var wantsPlaying = false
    private var pendingStop: DispatchWorkItem?
    private var configObserver: NSObjectProtocol?
    private let fixedRate: Double?

    public private(set) var lastError: String?

    /// - Parameter offlineSampleRate: when set, the engine renders to memory instead of
    ///   a speaker. Used by the self-check tool to test the whole signal path.
    public init(offlineSampleRate: Double? = nil) {
        fixedRate = offlineSampleRate
        var map: [Sound: UnsafeMutablePointer<Float>] = [:]
        for sound in Sound.allCases {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: 1)
            p.initialize(to: 0)
            map[sound] = p
        }
        levels = map
        master = .allocate(capacity: 1)
        master.initialize(to: 0)
        volume = .allocate(capacity: 1)
        volume.initialize(to: 0.8)

        let desc = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0)
        limiter = AVAudioUnitEffect(audioComponentDescription: desc)

        eq.bands[0].filterType = .lowShelf
        eq.bands[0].frequency = 220
        eq.bands[0].bypass = false
        eq.bands[1].filterType = .highShelf
        eq.bands[1].frequency = 3500
        eq.bands[1].bypass = false
        engine.attach(eq)
        engine.attach(limiter)

        if let rate = offlineSampleRate, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) {
            try? engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        } else {
            configObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
            ) { [weak self] _ in
                guard let self, self.wantsPlaying else { return }
                self.restart()
            }
        }
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        engine.stop()
        levels.values.forEach { $0.deallocate() }
        master.deallocate()
        volume.deallocate()
    }

    // MARK: Control

    /// Level 0...1 for one sound.
    public func setLevel(_ sound: Sound, _ value: Float) {
        levels[sound]?.pointee = min(max(value, 0), 1)
    }

    /// Overall output volume 0...1 (the user's master slider).
    public func setVolume(_ value: Float) {
        volume.pointee = min(max(value, 0), 1)
    }

    /// Overall fade 0...1 (used by the sleep timer).
    public func setMaster(_ value: Float) {
        master.pointee = min(max(value, 0), 1)
    }

    /// Tone -1 (bright) ... 0 (neutral) ... +1 (warm).
    public func setTone(_ value: Float) {
        let t = min(max(value, -1), 1)
        eq.bands[0].gain = 5 * t
        eq.bands[1].gain = -9 * t
    }

    @discardableResult
    public func setPlaying(_ playing: Bool) -> Bool {
        wantsPlaying = playing
        pendingStop?.cancel()
        pendingStop = nil

        if playing {
            do {
                try startEngineIfNeeded()
                master.pointee = 1
                lastError = nil
                return true
            } catch {
                lastError = error.localizedDescription
                wantsPlaying = false
                return false
            }
        } else {
            master.pointee = 0
            // Let the fade-out finish, then stop the engine so idle CPU is zero.
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.wantsPlaying else { return }
                self.engine.stop()
            }
            pendingStop = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
            return true
        }
    }

    // MARK: Offline rendering (self-check)

    /// Renders `seconds` of the current mix through the full signal path.
    public func renderOffline(seconds: Double) throws -> (left: [Float], right: [Float]) {
        guard let rate = fixedRate,
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else {
            throw NSError(domain: "Murmur", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not an offline mixer"])
        }
        try startEngineIfNeeded()
        master.pointee = 1
        var left: [Float] = [], right: [Float] = []
        let total = Int(seconds * rate)
        left.reserveCapacity(total)
        right.reserveCapacity(total)
        while left.count < total {
            let n = AVAudioFrameCount(min(4096, total - left.count))
            let status = try engine.renderOffline(n, to: buffer)
            guard status == .success, let data = buffer.floatChannelData else { break }
            left.append(contentsOf: UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
            right.append(contentsOf: UnsafeBufferPointer(start: data[1], count: Int(buffer.frameLength)))
        }
        engine.stop()
        return (left, right)
    }

    // MARK: Engine

    private func startEngineIfNeeded() throws {
        guard !engine.isRunning else { return }
        let rate = fixedRate ?? engine.outputNode.outputFormat(forBus: 0).sampleRate
        let sampleRate = rate > 0 ? rate : 48_000
        if voices.isEmpty || sampleRate != builtSampleRate {
            rebuildGraph(sampleRate: sampleRate)
        }
        engine.prepare()
        try engine.start()
    }

    private func rebuildGraph(sampleRate: Double) {
        for voice in voices {
            engine.disconnectNodeOutput(voice.node)
            engine.detach(voice.node)
        }
        voices.removeAll()

        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { return }
        for (index, sound) in Sound.allCases.enumerated() {
            guard let level = levels[sound] else { continue }
            let voice = Voice(sound: sound, format: format, level: level, master: master, volume: volume,
                              seed: UInt64(index) * 7919)
            engine.attach(voice.node)
            engine.connect(voice.node, to: engine.mainMixerNode, format: format)
            voices.append(voice)
        }
        engine.connect(engine.mainMixerNode, to: eq, format: format)
        engine.connect(eq, to: limiter, format: format)
        engine.connect(limiter, to: engine.outputNode, format: format)
        builtSampleRate = sampleRate
    }

    private func restart() {
        engine.stop()
        do {
            try startEngineIfNeeded()
        } catch {
            lastError = error.localizedDescription
        }
    }
}

// MARK: - Voice

private final class Voice {
    let node: AVAudioSourceNode

    init(sound: Sound, format: AVAudioFormat, level: UnsafeMutablePointer<Float>,
         master: UnsafeMutablePointer<Float>, volume: UnsafeMutablePointer<Float>, seed: UInt64) {
        let sr = format.sampleRate
        let core = sound.makeCore(sampleRate: sr, seed: seed &* 2 &+ 1)
        let trim = sound.trimValue
        let coef = 1 - expf(-1 / (0.06 * Float(sr)))
        var smoothed: Float = 0

        node = AVAudioSourceNode(format: format) { isSilence, _, frames, bufferList in
            let list = UnsafeMutableAudioBufferListPointer(bufferList)
            guard list.count >= 2,
                  let l = list[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = list[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let n = Int(frames)

            let amount = level.pointee
            let vol = volume.pointee
            let target = amount * amount * vol * vol * master.pointee * trim

            if target == 0 && smoothed < 0.000_001 {
                smoothed = 0
                memset(l, 0, n * MemoryLayout<Float>.size)
                memset(r, 0, n * MemoryLayout<Float>.size)
                isSilence.pointee = true
                return noErr
            }

            core.fill(l, r, count: n)
            for i in 0..<n {
                smoothed += (target - smoothed) * coef
                l[i] = softClip(l[i] * smoothed)
                r[i] = softClip(r[i] * smoothed)
            }
            return noErr
        }
    }
}
