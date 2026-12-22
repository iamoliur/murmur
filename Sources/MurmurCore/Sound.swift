import Foundation

/// Every sound Murmur can play. All are synthesized in real time.
public enum Sound: String, CaseIterable, Identifiable, Sendable {
    case rain, thunder, wind, waves, fire, forest, cafe, white, pink, brown

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .rain: "Rain"
        case .thunder: "Thunder"
        case .wind: "Wind"
        case .waves: "Waves"
        case .fire: "Campfire"
        case .forest: "Forest"
        case .cafe: "Coffee Shop"
        case .white: "White Noise"
        case .pink: "Pink Noise"
        case .brown: "Brown Noise"
        }
    }

    public var symbol: String {
        switch self {
        case .rain: "cloud.rain"
        case .thunder: "cloud.bolt"
        case .wind: "wind"
        case .waves: "water.waves"
        case .fire: "flame"
        case .forest: "tree"
        case .cafe: "cup.and.saucer"
        case .white: "waveform"
        case .pink: "waveform.path"
        case .brown: "waveform.badge.minus"
        }
    }

    /// Loudness trim so every sound sits at a similar perceived level at the same slider position.
    var trim: Float {
        switch self {
        case .rain: 0.49
        case .thunder: 1.3
        case .wind: 1.9
        case .waves: 1.0
        case .fire: 0.33
        case .forest: 0.6
        case .cafe: 0.5
        case .white: 0.17
        case .pink: 0.51
        case .brown: 2.2
        }
    }

    public func makeCore(sampleRate: Double, seed: UInt64) -> SoundCore {
        let sr = Float(sampleRate)
        switch self {
        case .rain: return RainCore(sr: sr, seed: seed)
        case .thunder: return ThunderCore(sr: sr, seed: seed)
        case .wind: return WindCore(sr: sr, seed: seed)
        case .waves: return WavesCore(sr: sr, seed: seed)
        case .fire: return FireCore(sr: sr, seed: seed)
        case .forest: return ForestCore(sr: sr, seed: seed)
        case .cafe: return CafeCore(sr: sr, seed: seed)
        case .white: return WhiteCore(sr: sr, seed: seed)
        case .pink: return PinkCore(sr: sr, seed: seed)
        case .brown: return BrownCore(sr: sr, seed: seed)
        }
    }

    public var trimValue: Float { trim }
}
