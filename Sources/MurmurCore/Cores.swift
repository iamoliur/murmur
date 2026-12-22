import Foundation
import AVFoundation

/// A stereo sound generator. Everything here runs on the audio thread:
/// no allocation, no locks, no Objective-C.
public protocol SoundCore: AnyObject {
    func fill(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int)
}

// MARK: - Colored noise

final class WhiteCore: SoundCore {
    private var rl: Rand, rr: Rand
    init(sr: Float, seed: UInt64) { rl = Rand(seed: seed); rr = Rand(seed: seed &+ 101) }

    func fill(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count { l[i] = rl.bipolar(); r[i] = rr.bipolar() }
    }
}

final class PinkCore: SoundCore {
    private var rl: Rand, rr: Rand
    private var pl = PinkFilter(), pr = PinkFilter()
    init(sr: Float, seed: UInt64) { rl = Rand(seed: seed); rr = Rand(seed: seed &+ 101) }

    func fill(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count { l[i] = pl.process(rl.bipolar()); r[i] = pr.process(rr.bipolar()) }
    }
}

final class BrownCore: SoundCore {
    private var rl: Rand, rr: Rand
    private var zl: Float = 0, zr: Float = 0
    init(sr: Float, seed: UInt64) { rl = Rand(seed: seed); rr = Rand(seed: seed &+ 101) }

    func fill(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            zl = (zl + 0.02 * rl.bipolar()) / 1.02
            zr = (zr + 0.02 * rr.bipolar()) / 1.02
            l[i] = zl
            r[i] = zr
        }
    }
}

// MARK: - Rain

/// Rain = a dense sheet of noise, thousands of tiny drops, a few heavier drops
/// that ring, and slow intensity changes. Drops are placed across the stereo field.
final class RainCore: SoundCore {
    private struct Drop {
        var filter: SVF
        var gl: Float = 0.7
        var gr: Float = 0.7
    }

    private var rng: Rand
    private var rl: Rand, rr: Rand
    private var pinkL = PinkFilter(), pinkR = PinkFilter()
    private var sheetHpL: OnePole, sheetHpR: OnePole
    private var sheetLpL: OnePole, sheetLpR: OnePole
    private var airL: OnePole, airR: OnePole
    private var intensity: Wander
    private var drops: [Drop]
    private var next = 0
    private let fineRate: Float, mediumRate: Float, closeRate: Float

    init(sr: Float, seed: UInt64) {
        rng = Rand(seed: seed)
        rl = Rand(seed: seed &+ 11)
        rr = Rand(seed: seed &+ 23)
        sheetHpL = OnePole(cutoff: 350, sr: sr); sheetHpR = OnePole(cutoff: 350, sr: sr)
        sheetLpL = OnePole(cutoff: 9_000, sr: sr); sheetLpR = OnePole(cutoff: 9_000, sr: sr)
        airL = OnePole(cutoff: 3_500, sr: sr); airR = OnePole(cutoff: 3_500, sr: sr)
        intensity = Wander(hz: 0.05, sr: sr, seed: seed &+ 5)
        drops = (0..<10).map { _ in Drop(filter: SVF(freq: 3000, damping: 0.3, sr: sr)) }
        fineRate = 340 / sr
        mediumRate = 48 / sr
        closeRate = 2.4 / sr
    }

    private func trigger(freq: ClosedRange<Float>, damping: Float, amp: Float) -> (Int, Float) {
        let idx = next
        next = (next + 1) % drops.count
        let f = rng.range(freq.lowerBound, freq.upperBound)
        drops[idx].filter.set(f)
        drops[idx].filter.setDamping(damping)
        let g = panGains(rng.bipolar() * 0.9)
        drops[idx].gl = g.l
        drops[idx].gr = g.r
        // Normalise so the ring peaks at about `amp` regardless of frequency.
        return (idx, amp / max(drops[idx].filter.f, 0.05))
    }

    private func rollDrops() -> (Int, Float)? {
        if rng.chance(fineRate) {
            let u = rng.unit()
            return trigger(freq: 2600...7000, damping: 0.45, amp: 0.05 + 0.2 * u * u)
        }
        if rng.chance(mediumRate) {
            return trigger(freq: 1300...3200, damping: 0.22, amp: 0.15 + 0.35 * rng.unit())
        }
        if rng.chance(closeRate) {
            return trigger(freq: 700...1700, damping: 0.07, amp: 0.45 + 0.4 * rng.unit())
        }
        return nil
    }

    func fill(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            let gain = 1 + 0.18 * intensity.next()
            let wl = rl.bipolar(), wr = rr.bipolar()
            var outL = (sheetLpL.lp(sheetHpL.hp(pinkL.process(wl))) * 1.1 + airL.hp(wl) * 0.035) * gain
            var outR = (sheetLpR.lp(sheetHpR.hp(pinkR.process(wr))) * 1.1 + airR.hp(wr) * 0.035) * gain

            var hit = -1
            var hitAmp: Float = 0
            if let (idx, a) = rollDrops() { hit = idx; hitAmp = a }
            for v in 0..<drops.count {
                let x: Float = v == hit ? hitAmp : 0
                if x == 0 && drops[v].filter.isQuiet { continue }
                drops[v].filter.run(x)
                let s = drops[v].filter.band
                outL += s * drops[v].gl
                outR += s * drops[v].gr
            }
            l[i] = outL
            r[i] = outR
        }
    }
}

// MARK: - Wind

final class WindCore: SoundCore {
    private var rl: Rand, rr: Rand
    private var pinkL = PinkFilter(), pinkR = PinkFilter()
    private var fl: SVF, fr: SVF
    private var whistle: SVF
    private var gustCommon: Wander, gustFast: Wander
    private var gustL: Wander, gustR: Wander
    private var whistlePitch: Wander
    private var whistleNoise: Rand

    init(sr: Float, seed: UInt64) {
        rl = Rand(seed: seed)
        rr = Rand(seed: seed &+ 7)
        whistleNoise = Rand(seed: seed &+ 13)
        fl = SVF(freq: 400, damping: 0.5, sr: sr)
        fr = SVF(freq: 400, damping: 0.5, sr: sr)
        whistle = SVF(freq: 1000, damping: 0.06, sr: sr)
        gustCommon = Wander(hz: 0.09, sr: sr, seed: seed &+ 1)
        gustFast = Wander(hz: 0.4, sr: sr, seed: seed &+ 2)
        gustL = Wander(hz: 0.17, sr: sr, seed: seed &+ 3)
        gustR = Wander(hz: 0.17, sr: sr, seed: seed &+ 4)
        whistlePitch = Wander(hz: 0.11, sr: sr, seed: seed &+ 5)
    }

    func fill(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            let common = 0.7 * gustCommon.next() + 0.3 * gustFast.next()
            let gl = min(max(0.5 + 0.8 * (common * 0.75 + gustL.next() * 0.25), 0), 1)
            let gr = min(max(0.5 + 0.8 * (common * 0.75 + gustR.next() * 0.25), 0), 1)

            fl.set(200 + 700 * gl)
            fr.set(200 + 700 * gr)
            fl.run(pinkL.process(rl.bipolar()))
            fr.run(pinkR.process(rr.bipolar()))

            // A faint, slowly moving whistle that only speaks up in strong gusts.
            whistle.set(780 + 520 * (0.5 + 0.5 * whistlePitch.next()))
            whistle.run(whistleNoise.bipolar() * 0.05)
            let gMax = max(gl, gr)
            let w = whistle.band * gMax * gMax * gMax * 0.12

            l[i] = fl.band * (0.15 + 0.85 * gl * gl) + w
            r[i] = fr.band * (0.15 + 0.85 * gr * gr) + w * 0.8
        }
    }
}

// MARK: - Waves

/// Swells with a different amplitude each time, a foam hiss that follows the
/// crest, and a small delay between the left and right ear so waves travel.
final class WavesCore: SoundCore {
    private var rl: Rand, rr: Rand, rf: Rand
    private var pinkL = PinkFilter(), pinkR = PinkFilter()
    private var fl: SVF, fr: SVF
    private var foamHpL: OnePole, foamHpR: OnePole
    private var foamLpL: OnePole, foamLpR: OnePole
    private var period: Wander
    private var phase: Float
    private var amp: Float = 0.8
    private let sr: Float
    private let baseSeconds: Float = 9

    init(sr: Float, seed: UInt64) {
        self.sr = sr
        rl = Rand(seed: seed)
        rr = Rand(seed: seed &+ 3)
        rf = Rand(seed: seed &+ 9)
        fl = SVF(freq: 400, damping: 1.4, sr: sr)
        fr = SVF(freq: 400, damping: 1.4, sr: sr)
        foamHpL = OnePole(cutoff: 1800, sr: sr); foamHpR = OnePole(cutoff: 1800, sr: sr)
        foamLpL = OnePole(cutoff: 7000, sr: sr); foamLpR = OnePole(cutoff: 7000, sr: sr)
        period = Wander(hz: 0.03, sr: sr, seed: seed &+ 2)
        var start = Rand(seed: seed &+ 4)
        phase = start.unit()
    }

    @inline(__always) private func envelope(_ p: Float) -> Float {
        var q = p
        if q < 0 { q += 1 }
        let e0 = 0.5 + 0.5 * sinf(2 * Float.pi * q - Float.pi / 2)
        return e0 * e0 * (0.55 + 0.45 * e0)
    }

    func fill(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            phase += 1 / ((baseSeconds * (1 + 0.22 * period.next())) * sr)
            if phase >= 1 {
                phase -= 1
                amp = 0.55 + 0.45 * rf.unit()
            }
            let envL = envelope(phase) * amp
            let envR = envelope(phase - 0.06) * amp
            let foamEnvL = envelope(phase - 0.14) * amp
            let foamEnvR = envelope(phase - 0.2) * amp

            fl.set(240 + 3200 * envL)
            fr.set(240 + 3200 * envR)
            fl.run(pinkL.process(rl.bipolar()) + rl.bipolar() * 0.25)
            fr.run(pinkR.process(rr.bipolar()) + rr.bipolar() * 0.25)

            let foamL = foamLpL.lp(foamHpL.hp(rf.bipolar()))
            let foamR = foamLpR.lp(foamHpR.hp(rf.bipolar()))
            l[i] = fl.low * (0.1 + 0.9 * envL) + foamL * foamEnvL * foamEnvL * 0.35
            r[i] = fr.low * (0.1 + 0.9 * envR) + foamR * foamEnvR * foamEnvR * 0.35
        }
    }
}

// MARK: - Campfire

/// A warm breathing bed with individual crackles. Each crackle is its own
/// band-limited burst with its own tone, length and position.
final class FireCore: SoundCore {
    private struct Crack {
        var env: Float = 0
        var decay: Float = 0.99
        var hp: OnePole
        var lp: OnePole
        var gl: Float = 0.7
        var gr: Float = 0.7
    }

    private var rng: Rand
    private var rl: Rand, rr: Rand
    private var rumbleL: OnePole, rumbleR: OnePole
    private var hissL: OnePole, hissR: OnePole
    private var brownL: Float = 0, brownR: Float = 0
    private var flicker: Wander
    private var cracks: [Crack]
    private var next = 0
    private var burstLeft = 0
    private var burstCountdown = 0
    private let sr: Float
    private let crackRate: Float, tickRate: Float, popRate: Float

    init(sr: Float, seed: UInt64) {
        self.sr = sr
        rng = Rand(seed: seed)
        rl = Rand(seed: seed &+ 5)
        rr = Rand(seed: seed &+ 17)
        rumbleL = OnePole(cutoff: 150, sr: sr)
        rumbleR = OnePole(cutoff: 150, sr: sr)
        hissL = OnePole(cutoff: 3000, sr: sr)
        hissR = OnePole(cutoff: 3000, sr: sr)
        flicker = Wander(hz: 1.3, sr: sr, seed: seed &+ 2)
        cracks = (0..<8).map { _ in Crack(hp: OnePole(cutoff: 1500, sr: sr), lp: OnePole(cutoff: 5000, sr: sr)) }
        crackRate = 9 / sr
        tickRate = 80 / sr
        popRate = 1.1 / sr
    }

    private func spawn(kind: Int) {
        let idx = next
        next = (next + 1) % cracks.count
        let u = rng.unit()
        switch kind {
        case 0: // sharp crackle
            let hp = rng.range(900, 3200)
            cracks[idx].hp.setCutoff(hp, sr: sr)
            cracks[idx].lp.setCutoff(min(hp * rng.range(1.8, 3.2), 6500), sr: sr)
            cracks[idx].decay = decayCoef(seconds: rng.range(0.004, 0.02), sr: sr)
            cracks[idx].env = 0.25 + 0.75 * u * u
        case 1: // tiny tick
            cracks[idx].hp.setCutoff(rng.range(1800, 3400), sr: sr)
            cracks[idx].lp.setCutoff(6500, sr: sr)
            cracks[idx].decay = decayCoef(seconds: rng.range(0.001, 0.004), sr: sr)
            cracks[idx].env = 0.05 + 0.12 * u
        default: // woody pop
            cracks[idx].hp.setCutoff(rng.range(150, 350), sr: sr)
            cracks[idx].lp.setCutoff(rng.range(900, 1700), sr: sr)
            cracks[idx].decay = decayCoef(seconds: rng.range(0.03, 0.07), sr: sr)
            cracks[idx].env = 0.6 + 0.4 * u
        }
        let g = panGains(rng.bipolar() * 0.85)
        cracks[idx].gl = g.l
        cracks[idx].gr = g.r
    }

    func fill(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            if rng.chance(crackRate) {
                spawn(kind: 0)
                if rng.chance(0.4) {
                    burstLeft = 1 + Int(rng.unit() * 3)
                    burstCountdown = Int(rng.range(0.004, 0.03) * sr)
                }
            }
            if rng.chance(tickRate) { spawn(kind: 1) }
            if rng.chance(popRate) { spawn(kind: 2) }
            if burstLeft > 0 {
                burstCountdown -= 1
                if burstCountdown <= 0 {
                    spawn(kind: 0)
                    cracks[(next + cracks.count - 1) % cracks.count].env *= 0.5
                    burstLeft -= 1
                    burstCountdown = Int(rng.range(0.004, 0.035) * sr)
                }
            }

            let wl = rl.bipolar(), wr = rr.bipolar()
            brownL = (brownL + 0.04 * wl) / 1.04
            brownR = (brownR + 0.04 * wr) / 1.04
            let breathe = 1 + 0.25 * flicker.next()
            var outL = (rumbleL.lp(brownL * 6 + wl * 0.15) * 0.5 + hissL.lp(wl) * 0.07) * breathe
            var outR = (rumbleR.lp(brownR * 6 + wr * 0.15) * 0.5 + hissR.lp(wr) * 0.07) * breathe

            for c in 0..<cracks.count {
                if cracks[c].env < 0.0004 { continue }
                let n = rng.bipolar()
                let s = cracks[c].lp.lp(cracks[c].hp.hp(n)) * cracks[c].env
                cracks[c].env *= cracks[c].decay
                outL += s * cracks[c].gl * 0.9
                outR += s * cracks[c].gr * 0.9
            }
            l[i] = outL
            r[i] = outR
        }
    }
}

// MARK: - Thunder

/// Distant storms: a sharp crack when close, then rolling, uneven rumble
/// that is wide in the stereo field.
final class ThunderCore: SoundCore {
    private var rng: Rand
    private var rl: Rand, rr: Rand, rc: Rand
    private var low1L: OnePole, low2L: OnePole, midL: OnePole
    private var low1R: OnePole, low2R: OnePole, midR: OnePole
    private var crackHp: OnePole, crackLp: OnePole
    private var rough: Wander
    private var env: Float = 0
    private var peak: Float = 0
    private var attacking = false
    private var level: Float = 0
    private var rolls = 0
    private var countdown: Int
    private var rollCountdown = 0
    private var crackEnv: Float = 0
    private var crackGain: (l: Float, r: Float) = (0.7, 0.7)
    private var attackCoef: Float
    private let decay: Float
    private let crackDecay: Float
    private let sr: Float
    private var closeness: Float = 0

    init(sr: Float, seed: UInt64) {
        self.sr = sr
        rng = Rand(seed: seed)
        rl = Rand(seed: seed &+ 3)
        rr = Rand(seed: seed &+ 7)
        rc = Rand(seed: seed &+ 11)
        low1L = OnePole(cutoff: 120, sr: sr); low2L = OnePole(cutoff: 160, sr: sr); midL = OnePole(cutoff: 500, sr: sr)
        low1R = OnePole(cutoff: 120, sr: sr); low2R = OnePole(cutoff: 160, sr: sr); midR = OnePole(cutoff: 500, sr: sr)
        crackHp = OnePole(cutoff: 600, sr: sr)
        crackLp = OnePole(cutoff: 3200, sr: sr)
        rough = Wander(hz: 0.9, sr: sr, seed: seed &+ 5)
        attackCoef = 1 - decayCoef(seconds: 0.35, sr: sr)
        decay = decayCoef(seconds: 2.6, sr: sr)
        crackDecay = decayCoef(seconds: 0.07, sr: sr)
        countdown = Int(rng.range(2.5, 6) * sr)
    }

    func fill(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            countdown -= 1
            if countdown <= 0 {
                level = 0.55 + 0.45 * rng.unit()
                closeness = rng.unit()
                rolls = 2 + Int(rng.unit() * 3)
                rollCountdown = 0
                countdown = Int(rng.range(14, 38) * sr)
                let a = panGains(rng.bipolar() * 0.7)
                crackGain = (a.l, a.r)
                attackCoef = 1 - decayCoef(seconds: 0.08 + 0.3 * (1 - closeness), sr: sr)
                midL.setCutoff(300 + 900 * closeness, sr: sr)
                midR.setCutoff(300 + 900 * closeness, sr: sr)
            }
            if rolls > 0 {
                rollCountdown -= 1
                if rollCountdown <= 0 {
                    peak = level * rng.range(0.6, 1.0)
                    attacking = true
                    if closeness > 0.55 && rolls >= 2 { crackEnv = (closeness - 0.4) * 1.6 }
                    level *= 0.76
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

            let wobble = 0.82 + 0.18 * rough.next()
            let shape = (0.05 + env) * wobble
            let wl = rl.bipolar(), wr = rr.bipolar()
            let rumbleL = low2L.lp(low1L.lp(wl))
            let rumbleR = low2R.lp(low1R.lp(wr))
            var outL = (rumbleL * 6 + midL.lp(rl.bipolar()) * 0.7) * shape
            var outR = (rumbleR * 6 + midR.lp(rr.bipolar()) * 0.7) * shape

            if crackEnv > 0.0005 {
                let c = crackLp.lp(crackHp.hp(rc.bipolar())) * crackEnv
                crackEnv *= crackDecay
                outL += c * crackGain.l * 0.9
                outR += c * crackGain.r * 0.9
            }
            l[i] = outL
            r[i] = outR
        }
    }
}

// MARK: - Forest

/// Wind in leaves plus three birds at different distances, each with its own
/// phrases (slurred whistles, quick trills, two-note calls).
final class ForestCore: SoundCore {
    private struct Bird {
        var distance: Float          // 0 near ... 1 far
        var gl: Float, gr: Float
        var lp: OnePole
        var gap: Int
        var notesLeft = 0
        var noteLen = 1
        var notePos = 0
        var f0: Float = 3000
        var f1: Float = 3000
        var phase: Float = 0
        var vib: Float = 0
        var vibDepth: Float = 0
        var kind = 0
        var inGap = true
    }

    private var rng: Rand
    private var rl: Rand, rr: Rand
    private var pinkL = PinkFilter(), pinkR = PinkFilter()
    private var bedL: OnePole, bedR: OnePole
    private var rustleL: OnePole, rustleR: OnePole
    private var gustL: Wander, gustR: Wander
    private var birds: [Bird]
    private let sr: Float

    init(sr: Float, seed: UInt64) {
        self.sr = sr
        rng = Rand(seed: seed)
        rl = Rand(seed: seed &+ 3)
        rr = Rand(seed: seed &+ 9)
        bedL = OnePole(cutoff: 800, sr: sr)
        bedR = OnePole(cutoff: 800, sr: sr)
        rustleL = OnePole(cutoff: 4500, sr: sr)
        rustleR = OnePole(cutoff: 4500, sr: sr)
        gustL = Wander(hz: 0.11, sr: sr, seed: seed &+ 1)
        gustR = Wander(hz: 0.11, sr: sr, seed: seed &+ 2)
        var setup = Rand(seed: seed &+ 99)
        let placements: [(Float, Float)] = [(-0.75, 0.15), (0.6, 0.45), (0.05, 0.9)]
        birds = placements.map { pos, dist in
            let g = panGains(pos)
            return Bird(distance: dist, gl: g.l, gr: g.r,
                        lp: OnePole(cutoff: 4800 - 3000 * dist, sr: sr),
                        gap: Int(setup.range(1.5, 8) * sr))
        }
    }

    private func startPhrase(_ b: inout Bird) {
        b.kind = Int(rng.unit() * 2.999)
        switch b.kind {
        case 0:  // slurred whistles
            b.notesLeft = 2 + Int(rng.unit() * 4)
            b.f0 = rng.range(1900, 3200)
            b.vibDepth = 0
        case 1:  // trill
            b.notesLeft = 4 + Int(rng.unit() * 4)
            b.f0 = rng.range(2600, 3800)
            b.vibDepth = 0
        default: // two-note call
            b.notesLeft = 2
            b.f0 = rng.range(1300, 2000)
            b.vibDepth = 0.012
        }
        startNote(&b)
    }

    private func startNote(_ b: inout Bird) {
        b.notePos = 0
        b.inGap = false
        switch b.kind {
        case 0:
            b.noteLen = Int(rng.range(0.09, 0.2) * sr)
            let dir: Float = rng.chance(0.5) ? 1 : -1
            b.f1 = b.f0 * (1 + dir * rng.range(0.1, 0.35))
        case 1:
            b.noteLen = Int(rng.range(0.035, 0.055) * sr)
            b.f1 = b.f0 * 1.04
        default:
            b.noteLen = Int(rng.range(0.16, 0.26) * sr)
            b.f1 = b.f0 * (b.notesLeft == 2 ? 0.98 : 0.8)
        }
    }

    func fill(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int) {
        let twoPi = 2 * Float.pi
        for i in 0..<count {
            let gl = 0.5 + 0.5 * gustL.next()
            let gr = 0.5 + 0.5 * gustR.next()
            let wl = rl.bipolar(), wr = rr.bipolar()
            var outL = bedL.lp(pinkL.process(wl)) * (0.5 + 0.5 * gl) * 0.9 + rustleL.hp(wl) * 0.02 * gl * gl
            var outR = bedR.lp(pinkR.process(wr)) * (0.5 + 0.5 * gr) * 0.9 + rustleR.hp(wr) * 0.02 * gr * gr

            for k in 0..<birds.count {
                var s: Float = 0
                if birds[k].inGap {
                    birds[k].gap -= 1
                    if birds[k].gap <= 0 {
                        if birds[k].notesLeft > 0 { startNote(&birds[k]) } else { startPhrase(&birds[k]) }
                    }
                } else {
                    let t = Float(birds[k].notePos) / Float(birds[k].noteLen)
                    birds[k].vib += twoPi * 24 / sr
                    if birds[k].vib > twoPi { birds[k].vib -= twoPi }
                    let f = (birds[k].f0 + (birds[k].f1 - birds[k].f0) * t) * (1 + birds[k].vibDepth * sinf(birds[k].vib))
                    birds[k].phase += twoPi * f / sr
                    if birds[k].phase > twoPi { birds[k].phase -= twoPi }
                    let a = sinf(Float.pi * t)
                    let env = a * a
                    s = (sinf(birds[k].phase) + 0.08 * sinf(birds[k].phase * 2)) * env * (0.17 - 0.1 * birds[k].distance)
                    birds[k].notePos += 1
                    if birds[k].notePos >= birds[k].noteLen {
                        birds[k].notesLeft -= 1
                        birds[k].inGap = true
                        if birds[k].notesLeft > 0 {
                            switch birds[k].kind {
                            case 0:
                                birds[k].f0 = birds[k].f1
                                birds[k].gap = Int(rng.range(0.03, 0.09) * sr)
                            case 1:
                                birds[k].gap = Int(rng.range(0.04, 0.07) * sr)
                            default:
                                birds[k].f0 = birds[k].f1
                                birds[k].gap = Int(rng.range(0.1, 0.25) * sr)
                            }
                        } else {
                            birds[k].gap = Int(rng.range(3, 11) * sr)
                        }
                    }
                }
                if s != 0 || abs(birds[k].lp.z) > 1e-7 {
                    let filtered = birds[k].lp.lp(s)
                    outL += filtered * birds[k].gl
                    outR += filtered * birds[k].gr
                }
            }
            l[i] = outL
            r[i] = outR
        }
    }
}

// MARK: - Coffee shop

/// Distant conversation (voiced, formant-filtered babble from several talkers
/// placed around the room), cups and saucers, and the low hum of a room.
final class CafeCore: SoundCore {
    private struct Talker {
        var f1: SVF
        var f2: SVF
        var pitch: Float
        var pitchPhase: Float = 0
        var t1: Float = 500
        var t2: Float = 1500
        var c1: Float = 500
        var c2: Float = 1500
        var env: Float = 0
        var target: Float = 0
        var syllable = 0
        var speaking = true
        var turn: Int
        var gl: Float
        var gr: Float
        var wander: Wander
    }

    private struct Clink {
        var env: Float = 0
        var freq: Float = 3000
        var p1: Float = 0, p2: Float = 0, p3: Float = 0
        var decay: Float = 0.999
        var gl: Float = 0.7, gr: Float = 0.7
    }

    private var rng: Rand
    private var rl: Rand, rr: Rand
    private var talkers: [Talker]
    private var clinks: [Clink]
    private var thudEnv: Float = 0
    private var thudFilter: OnePole
    private var thudGain: (l: Float, r: Float) = (0.7, 0.7)
    private var roomL: OnePole, roomR: OnePole
    private var tick = 0
    private var steamEnv: Float = 0
    private var steamTarget: Float = 0
    private var steamLeft = 0
    private var steamHp: OnePole
    private var steamLp: OnePole
    private var steamGain: (l: Float, r: Float) = (0.7, 0.7)
    private var nextClink = 0
    private let envCoef: Float
    private let thudDecay: Float
    private let clinkRate: Float, thudRate: Float
    private let sr: Float

    init(sr: Float, seed: UInt64) {
        self.sr = sr
        rng = Rand(seed: seed)
        rl = Rand(seed: seed &+ 3)
        rr = Rand(seed: seed &+ 9)
        var setup = Rand(seed: seed &+ 77)
        let positions: [Float] = [-0.85, -0.55, -0.25, 0.05, 0.3, 0.55, 0.8, 0.95]
        var made: [Talker] = []
        for (idx, pos) in positions.enumerated() {
            let g = panGains(pos)
            made.append(Talker(f1: SVF(freq: 500, damping: 0.18, sr: sr),
                               f2: SVF(freq: 1500, damping: 0.25, sr: sr),
                               pitch: setup.range(90, 250),
                               turn: Int(setup.range(0.2, 3) * sr),
                               gl: g.l, gr: g.r,
                               wander: Wander(hz: 0.6, sr: sr, seed: seed &+ UInt64(idx) &+ 40)))
        }
        talkers = made
        clinks = Array(repeating: Clink(), count: 3)
        steamHp = OnePole(cutoff: 2500, sr: sr)
        steamLp = OnePole(cutoff: 7000, sr: sr)
        thudFilter = OnePole(cutoff: 380, sr: sr)
        roomL = OnePole(cutoff: 450, sr: sr)
        roomR = OnePole(cutoff: 450, sr: sr)
        envCoef = 1 - decayCoef(seconds: 0.055, sr: sr)
        thudDecay = decayCoef(seconds: 0.05, sr: sr)
        clinkRate = 0.28 / sr
        thudRate = 0.12 / sr
    }

    func fill(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, count: Int) {
        let twoPi = 2 * Float.pi
        for i in 0..<count {
            tick += 1
            let refresh = tick & 31 == 0
            var outL = roomL.lp(rl.bipolar()) * 0.1
            var outR = roomR.lp(rr.bipolar()) * 0.1

            for t in 0..<talkers.count {
                talkers[t].turn -= 1
                if talkers[t].turn <= 0 {
                    talkers[t].speaking.toggle()
                    talkers[t].turn = Int((talkers[t].speaking ? rng.range(1.5, 5) : rng.range(0.3, 2)) * sr)
                }
                talkers[t].syllable -= 1
                if talkers[t].syllable <= 0 {
                    talkers[t].syllable = Int(rng.range(0.07, 0.26) * sr)
                    let voiced = talkers[t].speaking && !rng.chance(0.18)
                    talkers[t].target = voiced ? rng.range(0.4, 1) : 0
                    talkers[t].t1 = rng.range(300, 820)
                    talkers[t].t2 = rng.range(900, 2300)
                }
                talkers[t].env += (talkers[t].target - talkers[t].env) * envCoef
                if talkers[t].env < 0.002 && talkers[t].target == 0 { continue }

                if refresh {
                    talkers[t].c1 += (talkers[t].t1 - talkers[t].c1) * 0.2
                    talkers[t].c2 += (talkers[t].t2 - talkers[t].c2) * 0.2
                    talkers[t].f1.set(talkers[t].c1)
                    talkers[t].f2.set(talkers[t].c2)
                }
                let inflect = 1 + 0.22 * talkers[t].wander.next()
                talkers[t].pitchPhase += talkers[t].pitch * inflect / sr
                if talkers[t].pitchPhase >= 1 { talkers[t].pitchPhase -= 1 }
                let saw = talkers[t].pitchPhase * 2 - 1
                let src = saw * 0.55 + rng.bipolar() * 0.45
                talkers[t].f1.run(src)
                talkers[t].f2.run(src)
                let voice = (talkers[t].f1.band * 0.5 + talkers[t].f2.band * 0.25) * talkers[t].env * 0.42
                outL += voice * talkers[t].gl
                outR += voice * talkers[t].gr
            }

            if rng.chance(clinkRate) {
                let c = nextClink
                nextClink = (nextClink + 1) % clinks.count
                clinks[c].env = 0.25 + 0.4 * rng.unit()
                clinks[c].freq = rng.range(2000, 3800)
                clinks[c].decay = decayCoef(seconds: rng.range(0.06, 0.16), sr: sr)
                let g = panGains(rng.bipolar() * 0.9)
                clinks[c].gl = g.l
                clinks[c].gr = g.r
            }
            for c in 0..<clinks.count where clinks[c].env > 0.0005 {
                clinks[c].p1 += twoPi * clinks[c].freq / sr
                clinks[c].p2 += twoPi * clinks[c].freq * 2.76 / sr
                clinks[c].p3 += twoPi * clinks[c].freq * 5.4 / sr
                if clinks[c].p1 > twoPi { clinks[c].p1 -= twoPi }
                if clinks[c].p2 > twoPi { clinks[c].p2 -= twoPi }
                if clinks[c].p3 > twoPi { clinks[c].p3 -= twoPi }
                let s = (sinf(clinks[c].p1) + 0.45 * sinf(clinks[c].p2) + 0.2 * sinf(clinks[c].p3)) * clinks[c].env * 0.07
                clinks[c].env *= clinks[c].decay
                outL += s * clinks[c].gl
                outR += s * clinks[c].gr
            }

            if steamLeft > 0 { steamLeft -= 1; if steamLeft == 0 { steamTarget = 0 } }
            else if rng.chance(0.04 / sr) {
                steamLeft = Int(rng.range(1.5, 4) * sr)
                steamTarget = rng.range(0.5, 1)
                let g = panGains(rng.bipolar() * 0.8)
                steamGain = (g.l, g.r)
            }
            steamEnv += (steamTarget - steamEnv) * (steamTarget > 0 ? 0.00008 : 0.00012)
            if steamEnv > 0.001 {
                let s = steamLp.lp(steamHp.hp(rng.bipolar())) * steamEnv * 0.08
                outL += s * steamGain.l
                outR += s * steamGain.r
            }

            if rng.chance(thudRate) {
                thudEnv = 0.5 + 0.4 * rng.unit()
                let g = panGains(rng.bipolar() * 0.8)
                thudGain = (g.l, g.r)
            }
            if thudEnv > 0.0005 {
                let s = thudFilter.lp(rng.bipolar()) * thudEnv * 0.35
                thudEnv *= thudDecay
                outL += s * thudGain.l
                outR += s * thudGain.r
            }
            l[i] = outL
            r[i] = outR
        }
    }
}

// MARK: - Recorded loops

/// Plays a pre-built seamless stereo loop (see scripts/make_loops.swift).
/// Samples are held as 16-bit to keep seven loops under 60 MB of memory.
final class SampleCore: SoundCore {
    private let l: UnsafeMutablePointer<Int16>
    private let r: UnsafeMutablePointer<Int16>
    private let count: Int
    private var pos: Int

    init?(url: URL, sampleRate: Double, seed: UInt64) {
        guard let file = try? AVAudioFile(forReading: url),
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false),
              let conv = AVAudioConverter(from: file.processingFormat, to: target),
              let inBuf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: inBuf)) != nil else { return nil }
        let cap = AVAudioFrameCount(Double(file.length) * sampleRate / file.processingFormat.sampleRate) + 4096
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { return nil }
        var given = false
        var err: NSError?
        conv.convert(to: outBuf, error: &err) { _, status in
            if given { status.pointee = .endOfStream; return nil }
            given = true; status.pointee = .haveData; return inBuf
        }
        let n = Int(outBuf.frameLength)
        guard err == nil, n > 1024, let data = outBuf.floatChannelData else { return nil }
        count = n
        l = .allocate(capacity: n)
        r = .allocate(capacity: n)
        for i in 0..<n {
            l[i] = Int16(max(-1, min(1, data[0][i])) * 32767)
            r[i] = Int16(max(-1, min(1, data[1][i])) * 32767)
        }
        var rng = Rand(seed: seed)
        pos = Int(rng.unit() * Float(n - 1))
    }

    deinit { l.deallocate(); r.deallocate() }

    func fill(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, count n: Int) {
        let k: Float = 1.0 / 32768
        var p = pos
        for i in 0..<n {
            outL[i] = Float(l[p]) * k
            outR[i] = Float(r[p]) * k
            p += 1
            if p >= count { p = 0 }
        }
        pos = p
    }
}
