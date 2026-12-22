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

    /// Loudness trim so every sound sits at the same perceived level (K-weighted, see `dspcheck calibrate`)
    /// at the same slider position.
    var trim: Float {
        switch self {
        case .rain: 0.32
        case .thunder: 1.27
        case .wind: 1.03
        case .waves: 0.66
        case .fire: 0.45
        case .forest: 0.73
        case .cafe: 0.84
        case .white: 0.06
        case .pink: 0.27
        case .brown: 1.05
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

    /// Sounds in the same group sit together in the list.
    public var isNoiseColor: Bool { self == .white || self == .pink || self == .brown }
}
