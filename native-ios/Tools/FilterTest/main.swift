import Foundation

// 1) Bass filter response (main resonant 2-pole + fitted tail) vs. the numbers measured on
//    Chrome's biquads in the web app: slopes in dB/octave at fc = 1 kHz.
let sr = 48000.0
func gainDb(_ f: Double, q: Double, fc: Double) -> Double {
    var main = Biquad(), tail = Biquad()
    let corner = min(fc * 12.4, sr * 0.4)
    main.configure(.lowpass, freq: fc, q: q, sampleRate: sr)
    tail.configure(.lowpass, freq: corner, q: 20 * log10(fc / corner), sampleRate: sr)
    var sumSq = 0.0; var n = 0
    let total = Int(sr * 0.5)
    for i in 0..<total {
        let x = Float(sin(2 * Double.pi * f * Double(i) / sr))
        let y = tail.process(main.process(x))
        if i > total / 2 { sumSq += Double(y * y); n += 1 }
    }
    return 20 * log10(sqrt(sumSq / Double(n)) / (1 / sqrt(2)))
}
for q in [0.7, 5.0, 9.7] {
    let freqs = [250.0, 500, 1000, 2000, 4000, 8000, 16000]
    let g = freqs.map { gainDb($0, q: q, fc: 1000) }
    let slopes = zip(g.dropFirst(), g).map { String(format: "%.1f", $0 - $1) }
    print("q=\(q) dB  slopes 250->500->...->16k:", slopes.joined(separator: ", "))
}

// 2) Reverb level: white noise in, compare RMS out (unity target, like a normalised convolver).
let rv = Reverb(sampleRate: sr)
for size in [0, 40, 100] {
    rv.setDecay((0.4 + Float(size) / 100 * 2.6) * 0.7)
    var noise = Noise(seed: 99)
    var inSq = 0.0, outSq = 0.0, n = 0
    for i in 0..<Int(sr * 6) {
        let x = noise.next() * 0.5
        let (l, _) = rv.process(x)
        if i > Int(sr * 3) { inSq += Double(x * x); outSq += Double(l * l); n += 1 }
    }
    print(String(format: "reverb size %3d: out/in rms = %.3f", size, sqrt(outSq / inSq)))
}
