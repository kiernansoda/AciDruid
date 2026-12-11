import Foundation

// Offline check of the synth: renders a few seconds, reports levels, writes a WAV.
// Build: see Tools/RenderTest/run.sh

let sr = 48000.0
func render(_ name: String, seconds: Double, configure: (inout SynthSnapshot) -> Void) -> [Float] {
    var snap = SynthSnapshot()
    let house = ["kick": "4000400040004000", "snare": "0000400000004000", "openHat": "0030003000300030", "closedHat": "0202020202020202"]
    let parsed = parseDrumPattern(house)
    snap.pattern = Track.allCases.map { parsed[$0]! }
    snap.bass = parseBassPattern("0a - 12 - 0 - 3g 7 - 0a - 10 12 - 15")
    snap.bpm = 124
    configure(&snap)
    let core = SynthCore(sampleRate: sr)
    core.set(snap)
    core.setPlaying(true)
    var out = [Float](); let block = 512
    var l = [Float](repeating: 0, count: block), r = l
    var frames = 0
    while frames < Int(seconds * sr) {
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(frames: block, left: lp.baseAddress!, right: rp.baseAddress!) } }
        out += l; frames += block
    }
    let peak = out.map { abs($0) }.max() ?? 0
    let rms = sqrt(out.reduce(0) { $0 + Double($1 * $1) } / Double(out.count))
    let bad = out.contains { !$0.isFinite }
    print(String(format: "%-22@ peak %.3f  rms %.3f  %@", name as NSString, peak, rms, bad ? "NaN/Inf!" : "ok"))
    return out
}

func writeWav(_ samples: [Float], _ path: String) {
    var d = Data()
    func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
    func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
    let n = UInt32(samples.count * 2)
    d.append("RIFF".data(using: .ascii)!); u32(36 + n); d.append("WAVEfmt ".data(using: .ascii)!)
    u32(16); u16(1); u16(1); u32(UInt32(sr)); u32(UInt32(sr) * 2); u16(2); u16(16)
    d.append("data".data(using: .ascii)!); u32(n)
    for s in samples { var x = Int16(max(-1, min(1, s)) * 32767).littleEndian; d.append(Data(bytes: &x, count: 2)) }
    try? d.write(to: URL(fileURLWithPath: path))
}

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let full = render("original + saw bass", seconds: 8) { _ in }
writeWav(full, outDir + "/full.wav")
_ = render("r70 kit", seconds: 6) { $0.params.drumCharacter = .r70 }
_ = render("clap voice", seconds: 4) { $0.params.snareIsClap = true }
_ = render("r70 clap", seconds: 4) { $0.params.drumCharacter = .r70; $0.params.snareIsClap = true }
_ = render("square bass", seconds: 4) { $0.params.bassWave = .square }
_ = render("bass lfo cutoff+res", seconds: 6) { $0.params.lfoCutoff = LfoParams(on: true, rate: 2, depth: 100); $0.params.lfoResonance = LfoParams(on: true, rate: 1, depth: 100) }
_ = render("bass max reso", seconds: 4) { $0.params.bass.resonance = 100; $0.params.bass.cutoff = 20 }
_ = render("reverb + delay max", seconds: 6) { $0.params.drumsSend = Send(reverb: 100, delay: 100); $0.params.bassSend = Send(reverb: 100, delay: 100); $0.params.fx.reverbSize = 100; $0.params.fx.delayFeedback = 100 }
_ = render("drum filter hp/bp", seconds: 4) { $0.params.filter = DrumFilter(type: .highpass, cutoff: 60, resonance: 100) }
_ = render("drum filter lp low", seconds: 4) { $0.params.filter = DrumFilter(type: .lowpass, cutoff: 10, resonance: 100) }
_ = render("fast bass speed", seconds: 4) { $0.params.bass.speed = 100 }
_ = render("everything muted", seconds: 2) { for i in 0..<5 { $0.params.mutes[i] = true } }
