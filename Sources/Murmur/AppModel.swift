import Foundation
import MurmurCore
import ServiceManagement

struct Mix: Identifiable {
    let name: String
    let levels: [Sound: Double]
    var id: String { name }
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var levels: [Sound: Double]
    @Published private(set) var isPlaying = false
    @Published private(set) var timerEnd: Date?
    @Published private(set) var remaining: TimeInterval = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var launchAtLogin = false

    static let timerOptions: [(label: String, minutes: Int)] = [
        ("15 minutes", 15), ("30 minutes", 30), ("1 hour", 60), ("2 hours", 120), ("4 hours", 240),
    ]

    static let mixes: [Mix] = [
        Mix(name: "Focus", levels: [.brown: 0.5, .rain: 0.25]),
        Mix(name: "Sleep", levels: [.rain: 0.45, .wind: 0.2, .brown: 0.3]),
        Mix(name: "Storm", levels: [.rain: 0.6, .thunder: 0.6, .wind: 0.3]),
        Mix(name: "Beach", levels: [.waves: 0.65, .wind: 0.2]),
        Mix(name: "Forest", levels: [.forest: 0.6, .wind: 0.15, .rain: 0.15]),
        Mix(name: "Coffee Shop", levels: [.cafe: 0.65, .rain: 0.15]),
    ]

    private let mixer = AudioMixer()
    private let defaults = UserDefaults.standard
    private var remembered: [Sound: Double] = [:]
    private var ticker: Timer?

    private enum Key {
        static let levels = "levels"
    }

    init() {
        var loaded: [Sound: Double] = [:]
        let stored = defaults.dictionary(forKey: Key.levels) as? [String: Double] ?? [:]
        for sound in Sound.allCases {
            loaded[sound] = min(max(stored[sound.rawValue] ?? 0, 0), 1)
        }
        levels = loaded
        for (sound, value) in loaded { mixer.setLevel(sound, Float(value)) }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    var hasActiveSounds: Bool { levels.values.contains { $0 > 0.001 } }

    func level(_ sound: Sound) -> Double { levels[sound] ?? 0 }

    // MARK: Playback

    func togglePlayback() {
        isPlaying ? pause() : play()
    }

    func play() {
        if !hasActiveSounds { apply(Self.mixes[0].levels) }
        isPlaying = mixer.setPlaying(true)
        errorMessage = isPlaying ? nil : (mixer.lastError ?? "Audio could not start.")
    }

    func pause() {
        mixer.setPlaying(false)
        isPlaying = false
        cancelTimer()
    }

    // MARK: Mixing

    func setLevel(_ sound: Sound, _ value: Double) {
        let clamped = min(max(value, 0), 1)
        levels[sound] = clamped
        if clamped > 0.001 { remembered[sound] = clamped }
        mixer.setLevel(sound, Float(clamped))
        persist()
        if clamped > 0.001, !isPlaying { play() }
    }

    func toggle(_ sound: Sound) {
        if level(sound) > 0.001 {
            setLevel(sound, 0)
        } else {
            setLevel(sound, remembered[sound] ?? 0.5)
        }
    }

    func apply(_ mix: [Sound: Double]) {
        for sound in Sound.allCases {
            let value = mix[sound] ?? 0
            levels[sound] = value
            mixer.setLevel(sound, Float(value))
        }
        persist()
        if !isPlaying { play() }
    }

    func resetMix() {
        for sound in Sound.allCases {
            levels[sound] = 0
            mixer.setLevel(sound, 0)
        }
        persist()
        pause()
    }

    private func persist() {
        var out: [String: Double] = [:]
        for (sound, value) in levels { out[sound.rawValue] = value }
        defaults.set(out, forKey: Key.levels)
    }

    // MARK: Sleep timer

    func startTimer(minutes: Int) {
        cancelTimer()
        timerEnd = Date().addingTimeInterval(Double(minutes) * 60)
        remaining = Double(minutes) * 60
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
        if !isPlaying { play() }
    }

    func cancelTimer() {
        ticker?.invalidate()
        ticker = nil
        timerEnd = nil
        remaining = 0
        if isPlaying { mixer.setMaster(1) }
    }

    private func tick() {
        guard let end = timerEnd else { return }
        remaining = max(0, end.timeIntervalSinceNow)
        let fade = 20.0
        if remaining <= fade { mixer.setMaster(Float(remaining / fade)) }
        if remaining <= 0 {
            mixer.setPlaying(false)
            isPlaying = false
            ticker?.invalidate()
            ticker = nil
            timerEnd = nil
        }
    }

    var remainingText: String {
        let total = Int(remaining.rounded(.up))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    // MARK: Login item

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            errorMessage = "Launch at login isn't available: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
