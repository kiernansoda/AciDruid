import Foundation

// Small DSP toolkit used by SynthCore. Pure Swift, no Apple audio frameworks,
// so it also compiles into the offline render test (Tools/RenderTest).

enum FilterType: String, Codable, CaseIterable {
    case lowpass, highpass, bandpass
}

/// RBJ biquad that follows the Web Audio coefficient conventions, so the filter
/// settings tuned in the web app carry over. For lowpass and highpass, Q is in dB.
/// For bandpass, Q is linear.
struct Biquad {
    private var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    private var z1 = 0.0, z2 = 0.0

    mutating func configure(_ type: FilterType, freq: Double, q: Double, sampleRate sr: Double) {
        if freq >= sr / 2 {
            if type == .lowpass { set(1, 0, 0, 0, 0) } else { set(0, 0, 0, 0, 0) }
            return
        }
        if freq <= 0 {
            if type == .highpass { set(1, 0, 0, 0, 0) } else { set(0, 0, 0, 0, 0) }
            return
        }
        let w0 = 2 * Double.pi * freq / sr
        let c = cos(w0), s = sin(w0)
        switch type {
        case .lowpass:
            let alpha = s / (2 * pow(10, q / 20))
            let a0 = 1 + alpha
            set((1 - c) / 2 / a0, (1 - c) / a0, (1 - c) / 2 / a0, -2 * c / a0, (1 - alpha) / a0)
        case .highpass:
            let alpha = s / (2 * pow(10, q / 20))
            let a0 = 1 + alpha
            set((1 + c) / 2 / a0, -(1 + c) / a0, (1 + c) / 2 / a0, -2 * c / a0, (1 - alpha) / a0)
        case .bandpass:
            let alpha = s / (2 * max(q, 0.0001))
            let a0 = 1 + alpha
            set(alpha / a0, 0, -alpha / a0, -2 * c / a0, (1 - alpha) / a0)
        }
    }

    private mutating func set(_ b0: Double, _ b1: Double, _ b2: Double, _ a1: Double, _ a2: Double) {
        self.b0 = b0; self.b1 = b1; self.b2 = b2; self.a1 = a1; self.a2 = a2
    }

    @inline(__always)
    mutating func process(_ x: Float) -> Float {
        let xd = Double(x)
        let y = b0 * xd + z1
        z1 = b1 * xd - a1 * y + z2
        z2 = b2 * xd - a2 * y
        return Float(y)
    }
}

/// White noise (xorshift32), in -1...1.
struct Noise {
    private var state: UInt32 = 0x1234ABCD
    init(seed: UInt32 = 0x1234ABCD) { state = seed == 0 ? 1 : seed }
    @inline(__always)
    mutating func next() -> Float {
        state ^= state << 13; state ^= state >> 17; state ^= state << 5
        return Float(Int32(bitPattern: state)) / Float(Int32.max)
    }
}

/// Exponential ramp from v0 at t0 to v1 at t1, held at v1 afterwards (Web Audio's
/// exponentialRampToValueAtTime). Values must be positive.
@inline(__always)
func expRamp(_ t: Float, _ t0: Float, _ v0: Float, _ t1: Float, _ v1: Float) -> Float {
    if t >= t1 { return v1 }
    if t <= t0 { return v0 }
    return v0 * powf(v1 / v0, (t - t0) / (t1 - t0))
}

@inline(__always)
func polyBlep(_ t: Float, _ dt: Float) -> Float {
    if t < dt {
        let x = t / dt
        return x + x - x * x - 1
    } else if t > 1 - dt {
        let x = (t - 1) / dt
        return x * x + x + x + 1
    }
    return 0
}

/// Band-limited saw / square in phase units (0..<1), dt = frequency / sampleRate.
@inline(__always)
func blepSaw(_ phase: Float, _ dt: Float) -> Float { 2 * phase - 1 - polyBlep(phase, dt) }

@inline(__always)
func blepSquare(_ phase: Float, _ dt: Float) -> Float {
    var v: Float = phase < 0.5 ? 1 : -1
    v += polyBlep(phase, dt)
    var p2 = phase + 0.5
    if p2 >= 1 { p2 -= 1 }
    v -= polyBlep(p2, dt)
    return v
}

@inline(__always)
func triangle(_ phase: Float) -> Float { 4 * abs(phase - floorf(phase + 0.5)) - 1 }

/// Mono-in, stereo-out Freeverb. `decay` is the approximate RT60 in seconds.
final class Reverb {
    private struct Comb {
        var buf: [Float]; var idx = 0; var store: Float = 0; var feedback: Float = 0.8
        init(_ n: Int) { buf = [Float](repeating: 0, count: max(1, n)) }
        @inline(__always) mutating func process(_ x: Float, damp: Float) -> Float {
            let out = buf[idx]
            store = out * (1 - damp) + store * damp
            buf[idx] = x + store * feedback
            idx += 1; if idx >= buf.count { idx = 0 }
            return out
        }
    }
    private struct Allpass {
        var buf: [Float]; var idx = 0
        init(_ n: Int) { buf = [Float](repeating: 0, count: max(1, n)) }
        @inline(__always) mutating func process(_ x: Float) -> Float {
            let b = buf[idx]
            let out = b - x
            buf[idx] = x + b * 0.5
            idx += 1; if idx >= buf.count { idx = 0 }
            return out
        }
    }

    private var combsL: [Comb], combsR: [Comb]
    private var apL: [Allpass], apR: [Allpass]
    private let sampleRate: Double
    private let damp: Float = 0.25
    private var lastDecay: Float = -1
    var wetGain: Float = 1

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        let k = sampleRate / 44100
        let combLens = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617].map { Int(Double($0) * k) }
        let apLens = [556, 441, 341, 225].map { Int(Double($0) * k) }
        let spread = Int(23 * k)
        combsL = combLens.map { Comb($0) }
        combsR = combLens.map { Comb($0 + spread) }
        apL = apLens.map { Allpass($0) }
        apR = apLens.map { Allpass($0 + spread) }
        setDecay(1.0)
    }

    func setDecay(_ seconds: Float) {
        if abs(seconds - lastDecay) < 0.001 { return }
        lastDecay = seconds
        for i in combsL.indices {
            for side in 0..<2 {
                let len = Float(side == 0 ? combsL[i].buf.count : combsR[i].buf.count)
                let g = min(0.985, powf(10, -3 * len / (Float(sampleRate) * max(0.1, seconds))))
                if side == 0 { combsL[i].feedback = g } else { combsR[i].feedback = g }
            }
        }
    }

    @inline(__always)
    func process(_ x: Float) -> (Float, Float) {
        let input = x * 0.015
        var l: Float = 0, r: Float = 0
        for i in combsL.indices {
            l += combsL[i].process(input, damp: damp)
            r += combsR[i].process(input, damp: damp)
        }
        for i in apL.indices { l = apL[i].process(l); r = apR[i].process(r) }
        return (l * wetGain, r * wetGain)
    }
}

/// Tempo-synced mono delay with a 3.5 kHz lowpass in the feedback path.
final class DelayLine {
    private var buf: [Float]
    private var write = 0
    private let sampleRate: Double
    private var lp: Float = 0
    private let lpCoef: Float
    private var current: Float   // current delay in samples (smoothed)
    var target: Float            // target delay in samples
    var feedback: Float = 0.3

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        buf = [Float](repeating: 0, count: Int(sampleRate * 2.2))
        lpCoef = 1 - expf(-2 * Float.pi * 3500 / Float(sampleRate))
        current = Float(sampleRate * 0.2)
        target = current
    }

    /// Returns the filtered tap (what the bus returns to the mix).
    @inline(__always)
    func process(_ x: Float) -> Float {
        current += (target - current) * 0.0004
        var readPos = Float(write) - current
        if readPos < 0 { readPos += Float(buf.count) }
        let i0 = Int(readPos) % buf.count
        let i1 = (i0 + 1) % buf.count
        let frac = readPos - floorf(readPos)
        let y = buf[i0] * (1 - frac) + buf[i1] * frac
        lp += lpCoef * (y - lp)
        buf[write] = x + lp * feedback
        write += 1; if write >= buf.count { write = 0 }
        return lp
    }
}
