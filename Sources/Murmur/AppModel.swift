import Foundation
import MurmurCore
import ServiceManagement

struct Mix: Identifiable, Equatable {
    let name: String
    let levels: [Sound: Double]
    var isCustom = false
    var id: String { (isCustom ? "custom-" : "") + name }
}

private struct StoredMix: Codable {
    var name: String
    var levels: [String: Double]
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var levels: [Sound: Double]
    @Published private(set) var isPlaying = false
    @Published private(set) var volume: Double
    @Published private(set) var tone: Double          // -1 bright ... 0 neutral ... +1 warm
    @Published private(set) var customMixes: [Mix] = []
    @Published private(set) var timerEnd: Date?
    @Published private(set) var timerTotal: TimeInterval = 0
    @Published private(set) var remaining: TimeInterval = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var launchAtLogin = false

    static let timerOptions: [(label: String, minutes: Int)] = [
        ("15 minutes", 15), ("30 minutes", 30), ("45 minutes", 45),
        ("1 hour", 60), ("2 hours", 120), ("4 hours", 240),
    ]

    static let builtInMixes: [Mix] = [
        Mix(name: "Focus", levels: [.brown: 0.55, .rain: 0.3]),
        Mix(name: "Sleep", levels: [.rain: 0.5, .wind: 0.25, .brown: 0.35]),
        Mix(name: "Storm", levels: [.rain: 0.65, .thunder: 0.7, .wind: 0.3]),
        Mix(name: "Beach", levels: [.waves: 0.7, .wind: 0.2]),
        Mix(name: "Forest", levels: [.forest: 0.7, .wind: 0.15, .rain: 0.2]),
        Mix(name: "Fireside", levels: [.fire: 0.7, .rain: 0.2]),
        Mix(name: "Coffee Shop", levels: [.cafe: 0.7, .rain: 0.15]),
    ]

    private let mixer = AudioMixer()
    private let defaults = UserDefaults.standard
    private var remembered: [Sound: Double] = [:]
    private var ticker: Timer?

    private enum Key {
        static let levels = "levels"
        static let volume = "volume"
        static let tone = "tone"
        static let customMixes = "customMixes"
    }

    init() {
        var loaded: [Sound: Double] = [:]
        let stored = defaults.dictionary(forKey: Key.levels) as? [String: Double] ?? [:]
        for sound in Sound.allCases {
            loaded[sound] = min(max(stored[sound.rawValue] ?? 0, 0), 1)
        }
        levels = loaded
        volume = defaults.object(forKey: Key.volume) as? Double ?? 0.8
        tone = defaults.object(forKey: Key.tone) as? Double ?? 0
        for (sound, value) in loaded { mixer.setLevel(sound, Float(value)) }
        mixer.setVolume(Float(volume))
        mixer.setTone(Float(tone))
        launchAtLogin = SMAppService.mainApp.status == .enabled

        if let data = defaults.data(forKey: Key.customMixes),
           let decoded = try? JSONDecoder().decode([StoredMix].self, from: data) {
            customMixes = decoded.map { stored in
                var map: [Sound: Double] = [:]
                for (key, value) in stored.levels { if let s = Sound(rawValue: key) { map[s] = value } }
                return Mix(name: stored.name, levels: map, isCustom: true)
            }
        }
    }

    var hasActiveSounds: Bool { levels.values.contains { $0 > 0.001 } }
    var activeCount: Int { levels.values.filter { $0 > 0.001 }.count }
    var allMixes: [Mix] { Self.builtInMixes + customMixes }

    func level(_ sound: Sound) -> Double { levels[sound] ?? 0 }

    /// The mix whose levels match the current sliders, if any.
    var currentMix: Mix? {
        allMixes.first { mix in
            Sound.allCases.allSatisfy { abs((mix.levels[$0] ?? 0) - level($0)) < 0.015 }
        }
    }

    // MARK: Playback

    func togglePlayback() {
        isPlaying ? pause() : play()
    }

    func play() {
        if !hasActiveSounds { apply(Self.builtInMixes[0].levels, startPlaying: false) }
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

    /// Play only this sound (keeps its level, or 50 % if it was off).
    func solo(_ sound: Sound) {
        let keep = level(sound) > 0.001 ? level(sound) : (remembered[sound] ?? 0.5)
        for other in Sound.allCases where other != sound { levels[other] = 0; mixer.setLevel(other, 0) }
        setLevel(sound, keep)
    }

    func apply(_ mix: [Sound: Double], startPlaying: Bool = true) {
        for sound in Sound.allCases {
            let value = mix[sound] ?? 0
            levels[sound] = value
            if value > 0.001 { remembered[sound] = value }
            mixer.setLevel(sound, Float(value))
        }
        persist()
        if startPlaying, !isPlaying { play() }
    }

    func resetMix() {
        for sound in Sound.allCases {
            levels[sound] = 0
            mixer.setLevel(sound, 0)
        }
        persist()
        pause()
    }

    // MARK: Volume and tone

    func setVolume(_ value: Double) {
        volume = min(max(value, 0), 1)
        mixer.setVolume(Float(volume))
        defaults.set(volume, forKey: Key.volume)
    }

    func stepVolume(_ delta: Double) { setVolume(volume + delta) }

    func setTone(_ value: Double) {
        tone = min(max(value, -1), 1)
        mixer.setTone(Float(tone))
        defaults.set(tone, forKey: Key.tone)
    }

    // MARK: Saved mixes

    @discardableResult
    func saveCurrentMix(named name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, hasActiveSounds else { return false }
        var map: [Sound: Double] = [:]
        for sound in Sound.allCases where level(sound) > 0.001 { map[sound] = level(sound) }
        customMixes.removeAll { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
        customMixes.append(Mix(name: trimmed, levels: map, isCustom: true))
        persistMixes()
        return true
    }

    func deleteMix(_ mix: Mix) {
        customMixes.removeAll { $0.id == mix.id }
        persistMixes()
    }

    var nextMixName: String {
        var n = customMixes.count + 1
        while customMixes.contains(where: { $0.name == "My Mix \(n)" }) { n += 1 }
        return "My Mix \(n)"
    }

    private func persist() {
        var out: [String: Double] = [:]
        for (sound, value) in levels { out[sound.rawValue] = value }
        defaults.set(out, forKey: Key.levels)
    }

    private func persistMixes() {
        let stored = customMixes.map { mix in
            var map: [String: Double] = [:]
            for (sound, value) in mix.levels { map[sound.rawValue] = value }
            return StoredMix(name: mix.name, levels: map)
        }
        if let data = try? JSONEncoder().encode(stored) { defaults.set(data, forKey: Key.customMixes) }
    }

    // MARK: Sleep timer

    /// Fade length: up to a minute, never more than a quarter of the timer.
    private var fadeSeconds: Double { min(60, timerTotal * 0.25) }

    func startTimer(minutes: Int) {
        cancelTimer()
        timerTotal = Double(minutes) * 60
        timerEnd = Date().addingTimeInterval(timerTotal)
        remaining = timerTotal
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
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
        timerTotal = 0
        remaining = 0
        if isPlaying { mixer.setMaster(1) }
    }

    private func tick() {
        guard let end = timerEnd else { return }
        remaining = max(0, end.timeIntervalSinceNow)
        let fade = fadeSeconds
        if remaining <= fade, fade > 0 {
            // Quarter-sine curve: the fade sounds even instead of dropping off at the end.
            mixer.setMaster(Float(sin(.pi / 2 * remaining / fade)))
        }
        if remaining <= 0 {
            mixer.setPlaying(false)
            isPlaying = false
            ticker?.invalidate()
            ticker = nil
            timerEnd = nil
            timerTotal = 0
        }
    }

    var timerProgress: Double {
        timerTotal > 0 ? min(max(remaining / timerTotal, 0), 1) : 0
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
