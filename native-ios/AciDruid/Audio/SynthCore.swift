import Foundation
import os

// Sample-accurate sequencer and synth, run inside the audio render callback.
// A direct port of src/audio/engine.ts: two drum kits (ORIGINAL and R-70), the
// TB-303-style bass with its fitted 3-pole filter and LFO, a drum filter, shared
// reverb and delay buses with per-source sends, and the mixer.
//
// The Web Audio node graph is replaced by explicit per-sample DSP, so levels and
// envelopes follow the same formulas. Reverb is an algorithmic (Freeverb) stand-in
// for the web app's noise-impulse convolver, so its character differs a little.

/// Everything the audio thread needs, copied across under a lock.
struct SynthSnapshot {
    var pattern: [[Int]] = [[Int]](repeating: [Int](repeating: 0, count: stepCount), count: 4)  // by Track.index
    var bass: [BassStep] = emptyBass()
    var bpm: Double = 124
    var params = Params()
}

final class SynthCore {
    private enum Kind {
        case kick, snare, clap, hat, kickR70, snareR70, clapR70, hatR70
    }

    private struct DrumVoice {
        var kind: Kind
        var age = 0
        var level: Float
        var tune: Float
        var decay: Float
        var isOpen = false
        var length: Float = 0          // hats: envelope length in seconds
        var phase: Float = 0
        var phase2: Float = 0
        var f1 = Biquad()
        var f2 = Biquad()
        var phases = SIMD8<Float>(repeating: 0)   // R-70 hat oscillators
    }

    private struct BassVoice {
        var age = 0
        var duration: Float            // seconds, held at full level
        var release: Float
        var freq: Float
        var slideFrom: Float?
        var glideTime: Float
        var level: Float
        var decay: Float
        var peak: Float
        var floor: Float
        var q: Float
        var square: Bool
        var startSample: Int           // transport sample at note start (LFO phase lock)
        var lfoCutoff: LfoParams
        var lfoRes: LfoParams
        var lfoPeriod: Float           // seconds per LFO cycle for the current tempo
        var phase: Float = 0
        var main = Biquad()
        var tail = Biquad()
    }

    // ---- Shared state (main thread writes, audio thread reads) ----
    private let lock: UnsafeMutablePointer<os_unfair_lock_s> = {
        let p = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock_s())
        return p
    }()
    private var pendingSnapshot = SynthSnapshot()
    private var pendingPlaying = false
    private var pendingAuditions: [(Track, Int)] = []
    private var pendingBassAudition: (note: Int, accent: Bool)?
    private(set) var drumPlayhead = -1   // read by the UI (racy but harmless)
    private(set) var bassPlayhead = -1

    // ---- Audio-thread state ----
    let sampleRate: Double
    private var snap = SynthSnapshot()
    private var playing = false
    private var drumStep = 0, bassStep = 0
    private var drumCountdown: Double = 0, bassCountdown: Double = 0
    private var transportSample = 0
    private var epochSample = 0
    private var drumVoices: [DrumVoice] = []
    private var bassVoices: [BassVoice] = []
    private var noise = Noise()
    private var drumFilter = Biquad()
    private var reverb: Reverb
    private var delay: DelayLine
    private var blockCounter = 0

    private static let velocityGain: [Float] = [0, 0.3, 0.55, 0.8, 1]
    private static let rootHz: Float = 65.41
    private static let hatFreqs = SIMD8<Float>(205.3, 304.4, 369.6, 522.7, 540, 800, 0, 0)

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        reverb = Reverb(sampleRate: sampleRate)
        delay = DelayLine(sampleRate: sampleRate)
        drumVoices.reserveCapacity(48)
        bassVoices.reserveCapacity(8)
    }
    deinit { lock.deallocate() }

    // MARK: Main-thread API

    func set(_ snapshot: SynthSnapshot) {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        pendingSnapshot = snapshot
    }

    func setPlaying(_ on: Bool) {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        pendingPlaying = on
        if !on { drumPlayhead = -1; bassPlayhead = -1 }
    }

    func audition(_ track: Track, velocity: Int = 3) {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        pendingAuditions.append((track, velocity))
    }

    func auditionBass(note: Int, accent: Bool) {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        pendingBassAudition = (note, accent)
    }

    // MARK: Parameter maps (from engine.ts)

    private func tuneFactor(_ v: Int) -> Float { powf(2, ((Float(v) - 50) / 50 * 6) / 12) }
    private func decayFactor(_ v: Int) -> Float { 0.4 + Float(v) / 100 * 1.2 }
    private func cutoffHz(_ v: Int) -> Double { 20 * pow(1000, Double(v) / 100) }
    private func resonanceQ(_ v: Int) -> Double { 0.7 + Double(v) / 100 * 12 }
    private func noteFrequency(_ semitone: Int, tune: Int) -> Float {
        let st = Stops.nearestIndex(Stops.tune, tune) - Stops.tune.firstIndex(of: 50)!
        return Self.rootHz * powf(2, Float(semitone + st) / 12)
    }

    // MARK: Audio thread

    private func syncState() {
        guard os_unfair_lock_trylock(lock) else { return }
        defer { os_unfair_lock_unlock(lock) }
        snap = pendingSnapshot
        if pendingPlaying != playing {
            playing = pendingPlaying
            if playing {
                drumStep = 0; bassStep = 0
                drumCountdown = 0; bassCountdown = 0
                epochSample = transportSample
            }
        }
        for (track, vel) in pendingAuditions { triggerDrum(track, velocity: vel) }
        pendingAuditions.removeAll(keepingCapacity: true)
        if let a = pendingBassAudition {
            startBass(note: a.note, duration: 0.3, slideFrom: nil, legato: false, accent: a.accent)
            pendingBassAudition = nil
        }
        drumFilter.configure(snap.params.filter.type, freq: cutoffHz(snap.params.filter.cutoff),
                             q: resonanceQ(snap.params.filter.resonance), sampleRate: sampleRate)
        reverb.setDecay((0.4 + Float(snap.params.fx.reverbSize) / 100 * 2.6) * 0.7)
        // Calibrated with Tools/FilterTest so white noise returns at about unity, like a normalised convolver.
        reverb.wetGain = 4.2 - 1.3 * Float(snap.params.fx.reverbSize) / 100
        let idx = Stops.delay.firstIndex(of: snap.params.fx.delayTime) ?? 2
        delay.target = Float(60 / snap.bpm / 4) * Stops.delaySteps[idx] * Float(sampleRate)
        delay.feedback = Float(snap.params.fx.delayFeedback) / 100 * 0.8
    }

    // ---- Drum triggering ----

    private func triggerDrum(_ track: Track, velocity: Int) {
        let p = snap.params
        let level = Self.velocityGain[min(4, max(0, velocity))] * Float(p.level(track.channel)) / 75
        let tweak = p.tweaks[track.index]
        let tune = tuneFactor(tweak.tune), decay = decayFactor(tweak.decay)
        let r70 = p.drumCharacter == .r70
        var v: DrumVoice
        switch track {
        case .kick:
            v = DrumVoice(kind: r70 ? .kickR70 : .kick, level: level, tune: tune, decay: decay)
        case .snare:
            let clap = p.snareIsClap
            let kind: Kind = r70 ? (clap ? .clapR70 : .snareR70) : (clap ? .clap : .snare)
            v = DrumVoice(kind: kind, level: level, tune: tune, decay: decay)
        case .openHat:
            v = DrumVoice(kind: r70 ? .hatR70 : .hat, level: level, tune: tune, decay: decay)
            v.isOpen = true
            v.length = (r70 ? 0.3 : 0.35) * decay
        case .closedHat:
            v = DrumVoice(kind: r70 ? .hatR70 : .hat, level: level, tune: tune, decay: decay)
            v.length = (r70 ? 0.045 : 0.05) * decay
        }
        let sr = sampleRate
        switch v.kind {
        case .snare: v.f1.configure(.highpass, freq: 1500 * Double(tune), q: 1, sampleRate: sr)
        case .clap: v.f1.configure(.bandpass, freq: 1300 * Double(tune), q: 1.2, sampleRate: sr)
        case .hat: v.f1.configure(.highpass, freq: 7000 * Double(tune), q: 1, sampleRate: sr)
        case .kickR70: v.f1.configure(.bandpass, freq: 3200, q: 0.8, sampleRate: sr)   // beater click
        case .snareR70: v.f1.configure(.bandpass, freq: 2600 * Double(tune), q: 0.7, sampleRate: sr)
        case .clapR70: v.f1.configure(.bandpass, freq: 1100 * Double(tune), q: 1.4, sampleRate: sr)
        case .hatR70: v.f1.configure(.highpass, freq: 7000 * Double(tune), q: 1, sampleRate: sr)
        case .kick: break
        }
        if drumVoices.count >= 40 { drumVoices.removeFirst() }
        drumVoices.append(v)
    }

    private func drumSample(_ v: inout DrumVoice, done: inout Bool) -> Float {
        let sr = Float(sampleRate)
        let t = Float(v.age) / sr
        let L = v.level, tune = v.tune, decay = v.decay
        switch v.kind {
        case .kick:
            let len = 0.4 * decay
            let f = 160 * tune * powf(45.0 / 160.0, min(t, 0.12) / 0.12)
            v.phase += f / sr; v.phase -= floorf(v.phase)
            done = t > len + 0.05
            return sinf(2 * .pi * v.phase) * expRamp(t, 0, L, len, 0.001)
        case .snare:
            let nLen = 0.2 * decay, oLen = 0.12 * decay
            let n = v.f1.process(noise.next()) * expRamp(t, 0, 0.7 * L, nLen, 0.001)
            let f = 200 * tune * powf(0.6, min(t, 0.08) / 0.08)
            v.phase += f / sr; v.phase -= floorf(v.phase)
            let o = triangle(v.phase) * expRamp(t, 0, 0.5 * L, oLen, 0.001)
            done = t > max(nLen, oLen) + 0.02
            return n + o
        case .clap:
            let tail: Float = 0.033, len = 0.17 * decay
            var g: Float
            if t < tail {
                let i = min(2, Int(t / 0.011))
                let local = t - Float(i) * 0.011
                g = local < 0.009 ? 0.9 * L * powf(0.12 / 0.9, local / 0.009) : 0.12 * L
            } else {
                g = expRamp(t, tail, L, tail + len, 0.001)
            }
            done = t > tail + len + 0.02
            return v.f1.process(noise.next()) * g
        case .hat:
            let peak: Float = (v.isOpen ? 0.35 : 0.3) * L
            done = t > v.length + 0.02
            return v.f1.process(noise.next()) * expRamp(t, 0, peak, v.length, 0.001)
        case .kickR70:
            let len = 0.34 * decay
            let f = 190 * tune * powf(52.0 / 190.0, min(t, 0.07) / 0.07)
            v.phase += f / sr; v.phase -= floorf(v.phase)
            let body = sinf(2 * .pi * v.phase) * expRamp(t, 0, L * 1.05, len, 0.001)
            let click = t < 0.04 ? v.f1.process(noise.next()) * expRamp(t, 0, 0.45 * L, 0.012, 0.001) : 0
            done = t > len + 0.05
            return body + click
        case .snareR70:
            var sum: Float = 0
            let l1: Float = 0.1, l2: Float = 0.07
            v.phase += 190 * tune * powf(0.8, min(t, l1) / l1) / sr; v.phase -= floorf(v.phase)
            v.phase2 += 330 * tune * powf(0.8, min(t, l2) / l2) / sr; v.phase2 -= floorf(v.phase2)
            sum += triangle(v.phase) * expRamp(t, 0, 0.45 * L, l1 * decay, 0.001)
            sum += triangle(v.phase2) * expRamp(t, 0, 0.45 * L, l2 * decay, 0.001)
            let hold = 0.07 * decay, end = 0.2 * decay
            let ng: Float = t < hold ? 0.75 * L : expRamp(t, hold, 0.6 * L, end, 0.001)
            sum += v.f1.process(noise.next()) * ng
            done = t > end + 0.02
            return sum
        case .clapR70:
            let tail: Float = 0.036, len = 0.2 * decay
            var g: Float
            if t < tail {
                let i = min(3, Int(t / 0.009))
                let local = t - Float(i) * 0.009
                g = local < 0.007 ? 0.85 * L * powf(0.1 / 0.85, local / 0.007) : 0.1 * L
            } else {
                g = expRamp(t, tail, 0.9 * L, tail + len, 0.001)
            }
            done = t > tail + len + 0.02
            return v.f1.process(noise.next()) * g
        case .hatR70:
            var sum: Float = 0
            for i in 0..<6 {
                let f = Self.hatFreqs[i] * 2 * tune
                v.phases[i] += f / sr; v.phases[i] -= floorf(v.phases[i])
                sum += blepSquare(v.phases[i], f / sr)
            }
            let peak: Float = (v.isOpen ? 0.2 : 0.18) * L
            done = t > v.length + 0.02
            return v.f1.process(sum) * expRamp(t, 0, peak, v.length, 0.001)
        }
    }

    // ---- Bass ----

    private func startBass(note: Int, duration: Double, slideFrom: Float?, legato: Bool, accent: Bool) {
        let p = snap.params.bass
        let baseCutoff = 60 * powf(100, Float(p.cutoff) / 100)
        let q = 0.7 + Float(p.resonance) / 100 * 9
        let accentAmount = Float(p.accent) / 100
        let decayScale: Float = accent ? 0.6 : 1
        let decay = (0.04 + Float(p.decay) / 100 * 0.5) * decayScale
        let release: Float = legato ? 0.03 : 0.02 + Float(p.decay) / 100 * 0.3 * decayScale
        let envMod = 2.5 + (accent ? accentAmount * 5 : 0)
        let peak = min(baseCutoff * (1 + (slideFrom != nil ? envMod * 0.35 : envMod)), 12000)
        let level = 0.28 * (accent ? 1 + accentAmount * 0.9 : 1) * Float(snap.params.level(.bass)) / 75
        let period = Float(Stops.lfoBeats[snap.params.lfoCutoff.rate] * 60 / snap.bpm)
        let v = BassVoice(
            duration: Float(duration), release: release,
            freq: noteFrequency(note, tune: p.tune), slideFrom: slideFrom,
            glideTime: 0.02 + Float(p.glide) / 100 * 0.15, level: level, decay: decay,
            peak: peak, floor: max(baseCutoff, 40), q: q,
            square: snap.params.bassWave == .square, startSample: transportSample,
            lfoCutoff: snap.params.lfoCutoff, lfoRes: snap.params.lfoResonance, lfoPeriod: period
        )
        if bassVoices.count >= 6 { bassVoices.removeFirst() }
        bassVoices.append(v)
    }

    private func triggerBassStep(_ step: Int, stepDuration: Double) {
        let cur = snap.bass[step]
        guard cur.on, !snap.params.muted(.bass) else { return }
        let prev = snap.bass[(step + stepCount - 1) % stepCount]
        let next = snap.bass[(step + 1) % stepCount]
        let tune = snap.params.bass.tune
        let slides = cur.glide && prev.on
        let legato = next.on && next.glide
        startBass(note: cur.note, duration: legato ? stepDuration * 1.02 : stepDuration * 0.6,
                  slideFrom: slides ? noteFrequency(prev.note, tune: tune) : nil, legato: legato, accent: cur.accent)
    }

    private func bassSample(_ v: inout BassVoice, done: inout Bool) -> Float {
        let sr = Float(sampleRate)
        let t = Float(v.age) / sr
        // Filter coefficients at control rate.
        if v.age % 16 == 0 {
            let p = min(1, t / max(v.decay, 0.001))
            var fMain = v.peak * powf(v.floor / v.peak, p)
            let tailMax = sr * 0.4
            let c0 = min(v.peak * 12.4, tailMax), c1 = min(v.floor * 12.4, tailMax)
            var fTail = c0 * powf(c1 / c0, p)
            let q0 = 20 * log10f(v.peak / c0), q1 = 20 * log10f(v.floor / c1)
            let tailQ = q0 + (q1 - q0) * p
            var qMain = v.q
            let rel = Double(v.startSample - epochSample) / sampleRate + Double(t)
            if v.lfoCutoff.on {
                let phase = rel / Double(v.lfoPeriod)
                let cents = max(-4800, Float(v.lfoCutoff.depth) / 100 * 2400 * Float(sin(2 * .pi * phase)))
                let m = powf(2, cents / 1200)
                fMain *= m; fTail *= m
            }
            if v.lfoRes.on {
                let period = Float(Stops.lfoBeats[v.lfoRes.rate] * 60 / snap.bpm)
                let phase = rel / Double(period)
                qMain = max(0.1, v.q + Float(v.lfoRes.depth) / 100 * 8 * Float(sin(2 * .pi * phase)))
            }
            v.main.configure(.lowpass, freq: Double(fMain), q: Double(qMain), sampleRate: sampleRate)
            v.tail.configure(.lowpass, freq: Double(fTail), q: Double(tailQ), sampleRate: sampleRate)
        }
        var f = v.freq
        if let from = v.slideFrom { f = from * powf(v.freq / from, min(t, v.glideTime) / v.glideTime) }
        let dt = f / sr
        v.phase += dt; v.phase -= floorf(v.phase)
        let osc = v.square ? blepSquare(v.phase, dt) : blepSaw(v.phase, dt)
        var amp: Float
        if t < 0.004 { amp = 0.0001 + (v.level - 0.0001) * t / 0.004 }
        else if t < v.duration { amp = v.level }
        else { amp = v.level * powf(0.0001 / v.level, (t - v.duration) / v.release) }
        done = t > v.duration + v.release + 0.02
        return v.tail.process(v.main.process(osc)) * amp
    }

    // ---- Render ----

    func render(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        syncState()
        let p = snap.params
        let stepDur = 60 / max(40, snap.bpm) / 4
        let drumLen = stepDur * sampleRate
        let speedIdx = Stops.nearestIndex(Stops.bassSpeed, p.bass.speed)
        let bassStepDur = stepDur * Stops.bassSpeedSteps[speedIdx]
        let bassLen = bassStepDur * sampleRate
        let master = 0.7 * Float(p.master) / 75
        let rsD = Float(p.drumsSend.reverb) / 100 * 0.6, dsD = Float(p.drumsSend.delay) / 100 * 0.8
        let rsB = Float(p.bassSend.reverb) / 100 * 0.6, dsB = Float(p.bassSend.delay) / 100 * 0.8
        let revReturn = Float(p.fx.reverbLevel) / 100 * 1.5
        let delReturn = Float(p.fx.delayLevel) / 100 * 1.5

        for n in 0..<frames {
            if playing {
                if drumCountdown <= 0 {
                    for track in Track.allCases {
                        let v = snap.pattern[track.index][drumStep]
                        if v > 0 && !p.muted(track.channel) { triggerDrum(track, velocity: v) }
                    }
                    drumPlayhead = drumStep
                    drumStep = (drumStep + 1) % stepCount
                    drumCountdown += drumLen
                }
                if bassCountdown <= 0 {
                    triggerBassStep(bassStep, stepDuration: bassStepDur)
                    bassPlayhead = bassStep
                    bassStep = (bassStep + 1) % stepCount
                    bassCountdown += bassLen
                }
                drumCountdown -= 1; bassCountdown -= 1
            }

            var drums: Float = 0
            var i = 0
            while i < drumVoices.count {
                var done = false
                drums += drumSample(&drumVoices[i], done: &done)
                drumVoices[i].age += 1
                if done { drumVoices.remove(at: i) } else { i += 1 }
            }
            drums = drumFilter.process(drums)

            var bass: Float = 0
            i = 0
            while i < bassVoices.count {
                var done = false
                bass += bassSample(&bassVoices[i], done: &done)
                bassVoices[i].age += 1
                if done { bassVoices.remove(at: i) } else { i += 1 }
            }

            let (rl, rr) = reverb.process(drums * rsD + bass * rsB)
            let del = delay.process(drums * dsD + bass * dsB)
            let dry = drums + bass
            let l = (dry + rl * revReturn + del * delReturn) * master
            let r = (dry + rr * revReturn + del * delReturn) * master
            left[n] = tanhf(l)
            right[n] = tanhf(r)
            transportSample += 1
        }
    }
}
