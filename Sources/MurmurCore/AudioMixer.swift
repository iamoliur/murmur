import AVFoundation
import Foundation

/// Plays any mix of `Sound`s through a single AVAudioEngine.
///
/// Levels are shared with the audio thread through raw pointers (single Float
/// reads/writes), so the UI never blocks audio and audio never takes a lock.
public final class AudioMixer {
    private let engine = AVAudioEngine()
    private var voices: [Voice] = []
    private var builtSampleRate: Double = 0
    private let levels: [Sound: UnsafeMutablePointer<Float>]
    private let master: UnsafeMutablePointer<Float>
    private var wantsPlaying = false
    private var pendingStop: DispatchWorkItem?
    private var configObserver: NSObjectProtocol?

    public private(set) var lastError: String?

    public init() {
        var map: [Sound: UnsafeMutablePointer<Float>] = [:]
        for sound in Sound.allCases {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: 1)
            p.initialize(to: 0)
            map[sound] = p
        }
        levels = map
        master = .allocate(capacity: 1)
        master.initialize(to: 0)

        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            guard let self, self.wantsPlaying else { return }
            self.restart()
        }
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        engine.stop()
        levels.values.forEach { $0.deallocate() }
        master.deallocate()
    }

    // MARK: Control

    /// Level 0...1 for one sound.
    public func setLevel(_ sound: Sound, _ value: Float) {
        levels[sound]?.pointee = min(max(value, 0), 1)
    }

    /// Overall fade 0...1 (used by the sleep timer).
    public func setMaster(_ value: Float) {
        master.pointee = min(max(value, 0), 1)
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

    // MARK: Engine

    private func startEngineIfNeeded() throws {
        guard !engine.isRunning else { return }
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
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
            let voice = Voice(sound: sound, format: format, level: level, master: master, seed: UInt64(index) * 7919)
            engine.attach(voice.node)
            engine.connect(voice.node, to: engine.mainMixerNode, format: format)
            voices.append(voice)
        }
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
         master: UnsafeMutablePointer<Float>, seed: UInt64) {
        let sr = format.sampleRate
        let left = sound.makeCore(sampleRate: sr, seed: seed &* 2 &+ 1)
        let right = sound.makeCore(sampleRate: sr, seed: seed &* 2 &+ 2)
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
            let target = amount * amount * master.pointee * trim

            if target == 0 && smoothed < 0.000_001 {
                smoothed = 0
                memset(l, 0, n * MemoryLayout<Float>.size)
                memset(r, 0, n * MemoryLayout<Float>.size)
                isSilence.pointee = true
                return noErr
            }

            left.fill(l, count: n)
            right.fill(r, count: n)
            for i in 0..<n {
                smoothed += (target - smoothed) * coef
                l[i] = max(-1, min(1, l[i] * smoothed))
                r[i] = max(-1, min(1, r[i] * smoothed))
            }
            return noErr
        }
    }
}
