import Foundation

/// A mono sound generator. One instance renders one channel.
public protocol SoundCore: AnyObject {
    func fill(_ out: UnsafeMutablePointer<Float>, count: Int)
}

// MARK: - Colored noise

final class WhiteCore: SoundCore {
    private var rng: Rand
    init(sr: Float, seed: UInt64) { rng = Rand(seed: seed) }

    func fill(_ out: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count { out[i] = rng.bipolar() }
    }
}

final class PinkCore: SoundCore {
    private var rng: Rand
    private var pink = PinkFilter()
    init(sr: Float, seed: UInt64) { rng = Rand(seed: seed) }

    func fill(_ out: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count { out[i] = pink.process(rng.bipolar()) }
    }
}

final class BrownCore: SoundCore {
    private var rng: Rand
    private var last: Float = 0
    init(sr: Float, seed: UInt64) { rng = Rand(seed: seed) }

    func fill(_ out: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            last = (last + 0.02 * rng.bipolar()) / 1.02
            out[i] = last
        }
    }
}

// MARK: - Rain

final class RainCore: SoundCore {
    private var rng: Rand
    private var hissLow: OnePole
    private var hissHigh: OnePole
    private var body: OnePole
    private var drops: SVF
    private let dropRate: Float

    init(sr: Float, seed: UInt64) {
        rng = Rand(seed: seed)
        hissLow = OnePole(cutoff: 9000, sr: sr)
        hissHigh = OnePole(cutoff: 1400, sr: sr)
        body = OnePole(cutoff: 600, sr: sr)
        drops = SVF(freq: 3600, damping: 0.4, sr: sr)
        dropRate = 380 / sr
    }

    func fill(_ out: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            let w = rng.bipolar()
            let hiss = hissHigh.hp(hissLow.lp(w))
            var impulse: Float = 0
            if rng.chance(dropRate) {
                let u = rng.unit()
                impulse = u * u * 2.2
            }
            drops.run(impulse)
            out[i] = hiss * 0.55 + body.lp(w) * 0.25 + drops.band * 0.6
        }
    }
}

// MARK: - Wind

final class WindCore: SoundCore {
    private var rng: Rand
    private var pink = PinkFilter()
    private var filter: SVF
    private var gustA: Osc
    private var gustB: Osc

    init(sr: Float, seed: UInt64) {
        rng = Rand(seed: seed)
        filter = SVF(freq: 400, damping: 0.5, sr: sr)
        gustA = Osc(hz: 0.071, sr: sr, phase: rng.unit())
        gustB = Osc(hz: 0.137, sr: sr, phase: rng.unit())
    }

    func fill(_ out: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            let gust = 0.5 + 0.5 * (0.6 * gustA.next() + 0.4 * gustB.next())
            filter.set(220 + 650 * gust)
            filter.run(pink.process(rng.bipolar()))
            out[i] = filter.band * (0.2 + 0.8 * gust * gust)
        }
    }
}

// MARK: - Waves

final class WavesCore: SoundCore {
    private var rng: Rand
    private var pink = PinkFilter()
    private var filter: SVF
    private var drift: Osc
    private var swell: Float
    private let period: Float
    private let sr: Float

    init(sr: Float, seed: UInt64) {
        rng = Rand(seed: seed)
        self.sr = sr
        filter = SVF(freq: 400, damping: 1.4, sr: sr)
        drift = Osc(hz: 0.043, sr: sr, phase: rng.unit())
        swell = rng.unit()
        period = 9.5
    }

    func fill(_ out: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            swell += (1 + 0.18 * drift.next()) / (period * sr)
            if swell >= 1 { swell -= 1 }
            let e0 = 0.5 + 0.5 * sinf(2 * Float.pi * swell - Float.pi / 2)
            let env = e0 * e0 * (0.55 + 0.45 * e0)
            filter.set(260 + 3400 * env)
            filter.run(pink.process(rng.bipolar()) + rng.bipolar() * 0.3)
            out[i] = filter.low * (0.1 + 0.9 * env)
        }
    }
}

// MARK: - Campfire

final class FireCore: SoundCore {
    private var rng: Rand
    private var rumble: OnePole
    private var hiss: OnePole
    private var crackHigh: OnePole
    private var popLow: OnePole
    private var crackEnv: Float = 0
    private var popEnv: Float = 0
    private var brown: Float = 0
    private let crackDecay: Float
    private let popDecay: Float
    private let crackRate: Float
    private let tickRate: Float
    private let popRate: Float

    init(sr: Float, seed: UInt64) {
        rng = Rand(seed: seed)
        rumble = OnePole(cutoff: 140, sr: sr)
        hiss = OnePole(cutoff: 3200, sr: sr)
        crackHigh = OnePole(cutoff: 1800, sr: sr)
        popLow = OnePole(cutoff: 2400, sr: sr)
        crackDecay = decayCoef(seconds: 0.012, sr: sr)
        popDecay = decayCoef(seconds: 0.03, sr: sr)
        crackRate = 16 / sr
        tickRate = 110 / sr
        popRate = 1.4 / sr
    }

    func fill(_ out: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            let w = rng.bipolar()
            if rng.chance(crackRate) {
                let u = rng.unit()
                crackEnv = max(crackEnv, 0.25 + 0.75 * u * u)
            }
            if rng.chance(tickRate) { crackEnv = max(crackEnv, 0.04 + 0.1 * rng.unit()) }
            if rng.chance(popRate) { popEnv = 0.6 + 0.4 * rng.unit() }

            brown = (brown + 0.04 * w) / 1.04
            let bed = rumble.lp(brown * 6 + w * 0.2) * 1.2 + hiss.lp(w) * 0.05
            let crack = crackHigh.hp(rng.bipolar()) * crackEnv
            let pop = popLow.lp(rng.bipolar()) * popEnv * 1.4
            crackEnv *= crackDecay
            popEnv *= popDecay
            out[i] = bed + crack * 0.45 + pop * 0.6
        }
    }
}

// MARK: - Thunder

final class ThunderCore: SoundCore {
    private var rng: Rand
    private var low1: OnePole
    private var low2: OnePole
    private var mid: OnePole
    private var env: Float = 0
    private var peak: Float = 0
    private var attacking = false
    private var level: Float = 0
    private var rolls = 0
    private var countdown: Int
    private var rollCountdown = 0
    private let attackCoef: Float
    private let decay: Float
    private let sr: Float

    init(sr: Float, seed: UInt64) {
        rng = Rand(seed: seed)
        self.sr = sr
        low1 = OnePole(cutoff: 120, sr: sr)
        low2 = OnePole(cutoff: 160, sr: sr)
        mid = OnePole(cutoff: 500, sr: sr)
        attackCoef = 1 - decayCoef(seconds: 0.35, sr: sr)
        decay = decayCoef(seconds: 2.4, sr: sr)
        countdown = Int(rng.range(3, 8) * sr)
    }

    func fill(_ out: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            countdown -= 1
            if countdown <= 0 {
                level = 0.55 + 0.45 * rng.unit()
                rolls = 2 + Int(rng.unit() * 3)
                rollCountdown = 0
                countdown = Int(rng.range(14, 38) * sr)
            }
            if rolls > 0 {
                rollCountdown -= 1
                if rollCountdown <= 0 {
                    peak = level * rng.range(0.6, 1.0)
                    attacking = true
                    level *= 0.78
                    rolls -= 1
                    rollCountdown = Int(rng.range(0.7, 2.2) * sr)
                }
            }
            if attacking {
                env += (peak - env) * attackCoef
                if env >= peak * 0.96 { attacking = false }
            } else {
                env *= decay
            }
            let w = rng.bipolar()
            let rumble = low2.lp(low1.lp(w))
            let texture = mid.lp(rng.bipolar())
            out[i] = (rumble * 6 + texture * 0.7) * (0.06 + env)
        }
    }
}

// MARK: - Forest

final class ForestCore: SoundCore {
    private var rng: Rand
    private var pink = PinkFilter()
    private var bed: OnePole
    private var rustle: OnePole
    private var gust: Osc
    private let sr: Float

    // Bird state
    private var gap: Int
    private var notesLeft = 0
    private var noteLen = 0
    private var notePos = 0
    private var f0: Float = 0
    private var f1: Float = 0
    private var phase: Float = 0
    private var inGap = true

    init(sr: Float, seed: UInt64) {
        rng = Rand(seed: seed)
        self.sr = sr
        bed = OnePole(cutoff: 800, sr: sr)
        rustle = OnePole(cutoff: 4500, sr: sr)
        gust = Osc(hz: 0.09, sr: sr, phase: rng.unit())
        gap = Int(rng.range(0.5, 3) * sr)
    }

    private func startBird() {
        notesLeft = 2 + Int(rng.unit() * 4)
        f0 = rng.range(2300, 4200)
        startNote()
    }

    private func startNote() {
        noteLen = Int(rng.range(0.05, 0.13) * sr)
        notePos = 0
        let dir: Float = rng.chance(0.5) ? 1 : -1
        f1 = f0 * (1 + dir * rng.range(0.1, 0.35))
        inGap = false
    }

    func fill(_ out: UnsafeMutablePointer<Float>, count: Int) {
        let twoPi = 2 * Float.pi
        for i in 0..<count {
            let g = 0.5 + 0.5 * gust.next()
            let w = rng.bipolar()
            var s = bed.lp(pink.process(w)) * (0.5 + 0.5 * g) * 1.4
            s += rustle.hp(w) * 0.02 * g * g

            if inGap {
                gap -= 1
                if gap <= 0 {
                    if notesLeft > 0 { startNote() } else { startBird() }
                }
            } else {
                let t = Float(notePos) / Float(noteLen)
                let f = f0 + (f1 - f0) * t
                phase += twoPi * f / sr
                if phase > twoPi { phase -= twoPi }
                let a = sinf(Float.pi * t)
                let env = a * a
                s += (sinf(phase) + 0.25 * sinf(phase * 2)) * env * 0.22
                notePos += 1
                if notePos >= noteLen {
                    notesLeft -= 1
                    inGap = true
                    if notesLeft > 0 {
                        f0 = f1
                        gap = Int(rng.range(0.03, 0.09) * sr)
                    } else {
                        gap = Int(rng.range(1.2, 6) * sr)
                    }
                }
            }
            out[i] = s
        }
    }
}

// MARK: - Coffee shop

final class CafeCore: SoundCore {
    private struct Voice {
        var filter: SVF
        var env: Float = 0
        var target: Float = 0
        var countdown: Int = 0
    }

    private var rng: Rand
    private var voices: [Voice]
    private var room: OnePole
    private var clinkEnv: Float = 0
    private var clinkFreq: Float = 3000
    private var clinkPhase: Float = 0
    private let envCoef: Float
    private let clinkDecay: Float
    private let clinkRate: Float
    private let sr: Float

    init(sr: Float, seed: UInt64) {
        rng = Rand(seed: seed)
        self.sr = sr
        let centers: [Float] = [320, 560, 900, 1500]
        voices = centers.map { Voice(filter: SVF(freq: $0, damping: 0.6, sr: sr)) }
        room = OnePole(cutoff: 500, sr: sr)
        envCoef = 1 - decayCoef(seconds: 0.03, sr: sr)
        clinkDecay = decayCoef(seconds: 0.05, sr: sr)
        clinkRate = 0.35 / sr
    }

    func fill(_ out: UnsafeMutablePointer<Float>, count: Int) {
        let twoPi = 2 * Float.pi
        for i in 0..<count {
            let w = rng.bipolar()
            var s = room.lp(w) * 0.12
            for v in 0..<voices.count {
                voices[v].countdown -= 1
                if voices[v].countdown <= 0 {
                    voices[v].countdown = Int(rng.range(0.07, 0.28) * sr)
                    voices[v].target = rng.chance(0.3) ? 0 : rng.unit()
                }
                voices[v].env += (voices[v].target - voices[v].env) * envCoef
                voices[v].filter.run(w)
                s += voices[v].filter.band * voices[v].env * 0.9
            }
            if rng.chance(clinkRate) {
                clinkEnv = 0.4 + 0.4 * rng.unit()
                clinkFreq = rng.range(2700, 5200)
            }
            if clinkEnv > 0.0005 {
                clinkPhase += twoPi * clinkFreq / sr
                if clinkPhase > twoPi { clinkPhase -= twoPi }
                s += (sinf(clinkPhase) + 0.4 * sinf(clinkPhase * 1.51)) * clinkEnv * 0.08
                clinkEnv *= clinkDecay
            }
            out[i] = s
        }
    }
}
