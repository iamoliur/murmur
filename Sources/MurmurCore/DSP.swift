import Foundation

/// Fast xorshift random generator. Deterministic per seed, allocation free,
/// safe to use on the audio thread.
struct Rand {
    private var s: UInt64

    init(seed: UInt64) {
        s = (seed &+ 1) &* 0x9E37_79B9_7F4A_7C15 | 1
    }

    /// Uniform in -1...1
    @inline(__always) mutating func bipolar() -> Float {
        s ^= s << 13
        s ^= s >> 7
        s ^= s << 17
        return Float(Int32(truncatingIfNeeded: s >> 32)) * (1.0 / 2_147_483_648.0)
    }

    /// Uniform in 0...1
    @inline(__always) mutating func unit() -> Float { (bipolar() + 1) * 0.5 }

    /// Uniform in lo...hi
    @inline(__always) mutating func range(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * unit() }

    @inline(__always) mutating func chance(_ p: Float) -> Bool { unit() < p }
}

/// One-pole low/high-pass filter.
struct OnePole {
    var z: Float = 0
    var a: Float

    init(cutoff: Float, sr: Float) {
        a = 1 - expf(-2 * Float.pi * cutoff / sr)
    }

    mutating func setCutoff(_ cutoff: Float, sr: Float) {
        a = 1 - expf(-2 * Float.pi * min(cutoff, sr * 0.45) / sr)
    }

    @inline(__always) mutating func lp(_ x: Float) -> Float {
        z += a * (x - z)
        return z
    }

    @inline(__always) mutating func hp(_ x: Float) -> Float { x - lp(x) }
}

/// Chamberlin state-variable filter. Read `low` / `band` after `run`.
struct SVF {
    var low: Float = 0
    var band: Float = 0
    private(set) var f: Float = 0
    private var d: Float
    private let maxFreq: Float
    private let sr: Float

    init(freq: Float, damping: Float, sr: Float) {
        self.sr = sr
        d = damping
        maxFreq = sr * 0.16
        set(freq)
    }

    mutating func setDamping(_ damping: Float) { d = damping }

    var isQuiet: Bool { abs(band) + abs(low) < 1e-6 }

    @inline(__always) mutating func set(_ freq: Float) {
        f = 2 * sinf(Float.pi * min(freq, maxFreq) / sr)
    }

    @inline(__always) mutating func run(_ x: Float) {
        low += f * band
        let high = x - low - d * band
        band += f * high
    }
}

/// Paul Kellet's economy pink-noise filter (-3 dB/octave).
struct PinkFilter {
    private var b0: Float = 0, b1: Float = 0, b2: Float = 0
    private var b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0

    @inline(__always) mutating func process(_ w: Float) -> Float {
        b0 = 0.99886 * b0 + w * 0.0555179
        b1 = 0.99332 * b1 + w * 0.0750759
        b2 = 0.96900 * b2 + w * 0.1538520
        b3 = 0.86650 * b3 + w * 0.3104856
        b4 = 0.55000 * b4 + w * 0.5329522
        b5 = -0.7616 * b5 - w * 0.0168980
        let out = b0 + b1 + b2 + b3 + b4 + b5 + b6 + w * 0.5362
        b6 = w * 0.115926
        return out * 0.11
    }
}

/// Slow sine oscillator used for wind gusts, swells and drifting.
struct Osc {
    private var phase: Float
    private let inc: Float

    init(hz: Float, sr: Float, phase: Float) {
        self.phase = phase
        inc = hz / sr
    }

    @inline(__always) mutating func next() -> Float {
        phase += inc
        if phase >= 1 { phase -= 1 }
        return sinf(2 * Float.pi * phase)
    }
}

@inline(__always) func decayCoef(seconds: Float, sr: Float) -> Float {
    expf(-1 / (seconds * sr))
}


/// Smooth random control signal in about -1...1 that wanders at roughly `hz`.
/// Used instead of sine LFOs so gusts, swells and flicker never repeat.
struct Wander {
    private var rng: Rand
    private var a: Float
    private var b: Float
    private var t: Float
    private let inc: Float

    init(hz: Float, sr: Float, seed: UInt64) {
        rng = Rand(seed: seed)
        a = rng.bipolar()
        b = rng.bipolar()
        t = rng.unit()
        inc = hz / sr
    }

    @inline(__always) mutating func next() -> Float {
        t += inc
        if t >= 1 {
            t -= 1
            a = b
            b = rng.bipolar()
        }
        let s = t * t * (3 - 2 * t)
        return a + (b - a) * s
    }
}

/// Equal-power pan gains for a position in -1 (left) ... 1 (right).
@inline(__always) func panGains(_ p: Float) -> (l: Float, r: Float) {
    let a = (p + 1) * Float.pi / 4
    return (cosf(a), sinf(a))
}

/// Smooth saturation: unity slope near zero, hard ceiling at +-1.
@inline(__always) func softClip(_ x: Float) -> Float {
    let c = max(-3, min(3, x))
    return c * (27 + c * c) / (27 + 9 * c * c)
}
