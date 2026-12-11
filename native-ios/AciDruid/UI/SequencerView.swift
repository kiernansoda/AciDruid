import SwiftUI

// SwiftUI port of App.tsx: header with pattern menu, five instrument pads, 4x4 step grid,
// STEP / SOUND / FX / MIX pages, and the transport.

enum Instrument: String, CaseIterable, Identifiable {
    case kick = "KICK", snare = "SNARE", openHat = "OPEN", closedHat = "CLOSED", bass = "BASS"
    var id: String { rawValue }
    var track: Track? {
        switch self {
        case .kick: return .kick
        case .snare: return .snare
        case .openHat: return .openHat
        case .closedHat: return .closedHat
        case .bass: return nil
        }
    }
    var channel: Channel {
        switch self {
        case .kick: return .kick
        case .snare: return .snare
        case .openHat: return .openHat
        case .closedHat: return .closedHat
        case .bass: return .bass
        }
    }
}

enum Page: String { case step = "STEP", sound = "SOUND", fx = "FX", mix = "MIX" }

struct SequencerView: View {
    @StateObject private var engine = SequencerEngine()
    // Launch arguments `-ui.page FX -ui.inst BASS` open a given screen (handy for screenshots).
    @State private var selected: Instrument =
        Instrument(rawValue: UserDefaults.standard.string(forKey: "ui.inst") ?? "") ?? .kick
    @State private var page: Page = Page(rawValue: UserDefaults.standard.string(forKey: "ui.page") ?? "") ?? .sound
    @State private var selStep = 0
    @State private var lastTap: (index: Int, time: Date, previous: Int)?

    private let spec = Spec.shared
    private var isBass: Bool { selected == .bass }
    private var pg: Page { page == .step && !isBass ? .sound : page }   // STEP is bass-only
    private var accent: Color { isBass ? Palette.bass : Palette.led }
    private var tint: Color { isBass ? Palette.bassTint : Palette.drumTint }
    private var playhead: Int { isBass ? engine.bassPlayhead : engine.drumPlayhead }

    var body: some View {
        VStack(spacing: 10) {
            header
            instrumentPads
            switch pg {
            case .fx: ScrollView { fxView }.scrollIndicators(.hidden)
            case .mix: mixView
            default:
                stepGrid
                soundPanel
            }
            tabs
            transport
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SwampBackground())   // extends under the safe areas; content stays inside them
    }

    // MARK: Bindings into engine.params

    private func param<T>(_ kp: WritableKeyPath<Params, T>) -> Binding<T> {
        Binding(get: { engine.params[keyPath: kp] }, set: { engine.params[keyPath: kp] = $0 })
    }

    // MARK: Header

    private var patternLabel: String {
        if isBass {
            if engine.bassCleared { return "None" }
            return spec.bass.genres.first(where: { $0.id == engine.bassGenreId })?.label ?? ""
        }
        if engine.drumsCleared { return "None" }
        return spec.genres.drums.first(where: { $0.id == engine.drumGenreId })?.label ?? ""
    }

    private var header: some View {
        HStack {
            Text("AciDruid")
                .font(.custom(Fonts.display, size: 34))
                .foregroundStyle(Palette.line)
                .shadow(color: Palette.bass, radius: 0, x: 2, y: 2)
            Spacer()
            Menu {
                Button("Random") { randomize() }
                Button("Clear") { clear() }
                Divider()
                if isBass {
                    ForEach(spec.bass.genres) { g in Button(g.label) { pickBass(g) } }
                } else {
                    ForEach(spec.genres.drums) { g in Button("\(g.label)  \(g.bpm) BPM") { pickDrums(g) } }
                }
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text("PATTERN").font(.system(size: 9, weight: .heavy)).tracking(1.4)
                        .foregroundStyle(Palette.v2)
                    Text("\(patternLabel) ▾").font(.custom(Fonts.display, size: 20))
                        .foregroundStyle(Palette.onDark)
                }
                .padding(.vertical, 6).padding(.horizontal, 14)
                .frame(minWidth: 150, alignment: .leading)
                .inkSurface(Palette.line, paper: false)
            }
        }
    }

    // MARK: Instrument pads

    private var instrumentPads: some View {
        HStack(spacing: 6) {
            ForEach(Instrument.allCases) { inst in
                let active = selected == inst
                let muted = engine.params.muted(inst.channel)
                Button {
                    selected = inst
                    if inst == .bass { engine.auditionBass(note: engine.bass[selStep].note, accent: engine.bass[selStep].accent) }
                    else if let t = inst.track { engine.audition(t) }
                } label: {
                    VStack(spacing: 4) {
                        Circle().fill(active ? (inst == .bass ? Palette.bassAccent : Palette.led) : Color(hex: 0xD8D08A))
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Palette.line, lineWidth: 1))
                        Text(inst == .snare && engine.params.snareIsClap ? "CLAP" : inst.rawValue)
                            .font(.system(size: 10, weight: .heavy)).tracking(0.8)
                            .foregroundStyle(active ? Palette.onDark : Palette.line)
                        miniPattern(inst, active: active)
                    }
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .opacity(muted ? 0.5 : 1)
                    .inkSurface(active ? Palette.line : Palette.ctl)
                    .overlay(alignment: .topTrailing) {
                        if muted { Text("M").font(.system(size: 10, weight: .heavy)).foregroundStyle(Palette.led).padding(4) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(inst.rawValue) instrument")
            }
        }
    }

    private func miniPattern(_ inst: Instrument, active: Bool) -> some View {
        let row: [Bool] = inst.track.map { t in (engine.pattern[t] ?? []).map { $0 > 0 } } ?? engine.bass.map(\.on)
        let on: Color = active ? (inst == .bass ? Palette.bassAccent : Palette.led) : Palette.line
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(6), spacing: 1), count: 4), spacing: 1) {
            ForEach(0..<row.count, id: \.self) { i in
                Rectangle().fill(row[i] ? on : Color(hex: 0xD8D08A)).frame(width: 6, height: 2)
            }
        }
        .frame(width: 27)
    }

    // MARK: Step grid

    private func velocity(at i: Int) -> Int {
        if let track = selected.track { return engine.pattern[track]?[i] ?? 0 }
        return engine.bass[i].on ? 4 : 0
    }

    private var stepGrid: some View {
        GeometryReader { geo in
            let gap: CGFloat = 8
            let cell = (geo.size.width - gap * 3) / 4
            let cellH = max(40, min(90, (geo.size.height - gap * 3) / 4))
            VStack(spacing: gap) {
                ForEach(0..<4, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0..<4, id: \.self) { col in
                            stepCell(row * 4 + col, row: row, width: cell, height: cellH)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func stepCell(_ i: Int, row: Int, width: CGFloat, height: CGFloat) -> some View {
        let v = velocity(at: i)
        let on = v > 0
        let accented = isBass && on && engine.bass[i].accent
        let fill: Color = accented ? Palette.bassAccent
            : on ? (isBass ? Palette.bass : Palette.velocity[v])
            : (row % 2 == 0 ? Palette.stepA : Palette.stepB)
        let isNow = playhead == i
        return ZStack {
            Text("\(i + 1)").font(.system(size: 10, weight: .bold)).foregroundStyle(.black.opacity(0.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(5)
            if isBass, engine.bass[i].on {
                Text(noteName(engine.bass[i].note)).font(.system(size: 16, weight: .heavy)).foregroundStyle(Palette.line)
                if engine.bass[i].glide {
                    Text("~").font(.system(size: 16, weight: .heavy)).foregroundStyle(Palette.line)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(.trailing, 8)
                }
            }
            if !isBass, on {
                HStack(spacing: 3) {
                    ForEach(1...4, id: \.self) { n in
                        RoundedRectangle(cornerRadius: 2).fill(n <= v ? Palette.line : .black.opacity(0.15))
                            .frame(width: 8, height: 5)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 6)
            }
        }
        .frame(width: width, height: height)
        .inkSurface(fill)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isNow ? Palette.current : (isBass && selStep == i ? Palette.line : .clear), lineWidth: 4)
        )
        .contentShape(Rectangle())
        .onTapGesture { tapStep(i) }
        .accessibilityLabel("Step \(i + 1)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Tap toggles. A second tap on the same pad within 0.5 s restores it and bumps the
    /// velocity 1 > 2 > 3 > 4 > 1 (drum tracks only).
    private func tapStep(_ i: Int) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let track = selected.track {
            var row = engine.pattern[track] ?? [Int](repeating: 0, count: stepCount)
            let before = row[i]
            if let last = lastTap, last.index == i, Date().timeIntervalSince(last.time) < 0.5 {
                row[i] = (last.previous > 0 ? last.previous : 3) % 4 + 1
                lastTap = nil
            } else {
                row[i] = before > 0 ? 0 : 3
                lastTap = (i, Date(), before)
            }
            engine.pattern[track] = row
        } else {
            if selStep == i && engine.bass[i].on {
                engine.bass[i].on = false
            } else {
                engine.bass[i].on = true
                selStep = i
                engine.auditionBass(note: engine.bass[i].note, accent: engine.bass[i].accent)
            }
        }
    }

    private func noteName(_ semitone: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return "\(names[semitone % 12])\(2 + semitone / 12)"
    }

    // MARK: Tabs

    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(isBass ? [Page.step, .sound, .fx, .mix] : [.sound, .fx, .mix], id: \.self) { p in
                Chip(title: p.rawValue, on: pg == p) { page = p }
            }
        }
    }

    // MARK: Sound / step panel

    private var soundPanel: some View {
        ScrollView {
            Group {
                if pg == .step && isBass { stepEditor }
                else if isBass { bassSound }
                else { drumSound }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .frame(height: pg == .sound && isBass ? 232 : 156)   // bass SOUND has six knobs, two rows
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 2))
    }

    private var stepEditor: some View {
        let cur = engine.bass[selStep]
        func shift(_ d: Int) {
            let n = min(24, max(0, cur.note + d))
            engine.bass[selStep].note = n
            engine.auditionBass(note: n, accent: cur.accent)
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text("STEP \(selStep + 1) · \(cur.on ? noteName(cur.note) : "off")")
                .font(.system(size: 11, weight: .heavy)).tracking(1.2)
            HStack(spacing: 8) {
                Chip(title: "−12") { shift(-12) }
                Chip(title: "▼") { shift(-1) }
                Chip(title: "▲") { shift(1) }
                Chip(title: "+12") { shift(12) }
            }
            HStack(spacing: 8) {
                Chip(title: "ACCENT", on: cur.accent, color: Palette.bass) { engine.bass[selStep].accent.toggle() }
                Chip(title: "GLIDE", on: cur.glide, color: Palette.bass) { engine.bass[selStep].glide.toggle() }
            }
        }
    }

    private var knobColumns: [GridItem] { [GridItem(.adaptive(minimum: 68, maximum: 80), spacing: 10, alignment: .top)] }

    private var drumSound: some View {
        let track = selected.track ?? .kick
        let ix = track.index
        let tune = Binding(get: { engine.params.tweaks[ix].tune }, set: { engine.params.tweaks[ix].tune = $0 })
        let decay = Binding(get: { engine.params.tweaks[ix].decay }, set: { engine.params.tweaks[ix].decay = $0 })
        let character = Binding<Int>(
            get: { engine.params.drumCharacter == .r70 ? 100 : 0 },
            set: { engine.params.drumCharacter = $0 == 100 ? .r70 : .original })
        return LazyVGrid(columns: knobColumns, spacing: 8) {
            KnobView(label: "Tune", value: tune, accent: accent)
            KnobView(label: "Decay", value: decay, accent: accent)
            KnobView(label: "Character", value: character, defaultValue: 0, snap: Stops.character,
                     display: engine.params.drumCharacter == .r70 ? "R-70" : "ORIGINAL", accent: accent)
            if track == .snare {
                // Names the OTHER sound, so it reads as "switch to ...".
                Chip(title: engine.params.snareIsClap ? "SNARE" : "CLAP") { engine.params.snareIsClap.toggle() }
            }
        }
    }

    private var bassSound: some View {
        let p = engine.params.bass
        let semis = Stops.nearestIndex(Stops.tune, p.tune) - 3
        let tune = Binding(get: { engine.params.bass.tune }, set: { engine.params.bass.tune = $0 })
        let speed = Binding(get: { engine.params.bass.speed }, set: { engine.params.bass.speed = $0 })
        let decay = Binding(get: { engine.params.bass.decay }, set: { engine.params.bass.decay = $0 })
        let acc = Binding(get: { engine.params.bass.accent }, set: { engine.params.bass.accent = $0 })
        let glide = Binding(get: { engine.params.bass.glide }, set: { engine.params.bass.glide = $0 })
        let character = Binding<Int>(
            get: { engine.params.bassWave == .square ? 100 : 0 },
            set: { engine.params.bassWave = $0 == 100 ? .square : .sawtooth })
        return LazyVGrid(columns: knobColumns, spacing: 8) {
            KnobView(label: "Tune", value: tune, snap: Stops.tune, display: "\(semis >= 0 ? "+" : "")\(semis) st", accent: accent)
            KnobView(label: "Speed", value: speed, defaultValue: 0, snap: Stops.bassSpeed,
                     display: Stops.bassSpeedLabels[Stops.nearestIndex(Stops.bassSpeed, p.speed)], accent: accent)
            KnobView(label: "Decay", value: decay, defaultValue: 40, accent: accent)
            KnobView(label: "Accent", value: acc, defaultValue: 60, accent: accent)
            KnobView(label: "Glide", value: glide, defaultValue: 40, accent: accent)
            KnobView(label: "Character", value: character, defaultValue: 0, snap: Stops.character,
                     display: engine.params.bassWave == .square ? "SQUARE" : "SAW", accent: accent)
        }
    }

    // MARK: FX page

    private func card<Content: View>(_ title: String, _ sub: String, tinted: Bool = false,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.custom(Fonts.display, size: 16)).tracking(1.2).foregroundStyle(Palette.line)
                Spacer()
                Text(sub).font(.system(size: 10)).foregroundStyle(Palette.helpInk)
            }
            content()
        }
        .padding(.vertical, 8).padding(.horizontal, 10).padding(.leading, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(tinted ? tint : Palette.panel))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12).fill(accent).frame(width: 6)
        }
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 2))
    }

    private var fxView: some View {
        let who = isBass ? "bass" : "drums"
        let send = isBass ? param(\.bassSend) : param(\.drumsSend)
        let reverbSend = Binding(get: { send.wrappedValue.reverb }, set: { var s = send.wrappedValue; s.reverb = $0; send.wrappedValue = s })
        let delaySend = Binding(get: { send.wrappedValue.delay }, set: { var s = send.wrappedValue; s.delay = $0; send.wrappedValue = s })
        let fx = engine.params.fx
        let size = Binding(get: { engine.params.fx.reverbSize }, set: { engine.params.fx.reverbSize = $0 })
        let dTime = Binding(get: { engine.params.fx.delayTime }, set: { engine.params.fx.delayTime = $0 })
        let dFb = Binding(get: { engine.params.fx.delayFeedback }, set: { engine.params.fx.delayFeedback = $0 })
        return VStack(spacing: 8) {
            card(isBass ? "BASS FILTER" : "DRUM FILTER", isBass ? "bass synth only" : "whole drum stack", tinted: true) {
                if isBass {
                    HStack(alignment: .top, spacing: 12) {
                        lfoColumn("Cutoff", value: param(\.bass.cutoff), defaultValue: 40, lfo: param(\.lfoCutoff))
                        lfoColumn("Reso", value: param(\.bass.resonance), defaultValue: 60, lfo: param(\.lfoResonance))
                    }
                } else {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(spacing: 6) {
                            ForEach(FilterType.allCases, id: \.self) { t in
                                Chip(title: t.rawValue.replacingOccurrences(of: "pass", with: "").uppercased(),
                                     on: engine.params.filter.type == t) { engine.params.filter.type = t }
                            }
                        }
                        .frame(width: 84)
                        KnobView(label: "Cutoff", value: param(\.filter.cutoff), defaultValue: 100, accent: accent)
                        KnobView(label: "Reso", value: param(\.filter.resonance), defaultValue: 10, accent: accent)
                    }
                }
            }
            card("REVERB", "send from \(who) · bus shared") {
                HStack(alignment: .top, spacing: 8) {
                    KnobView(label: "Send", value: reverbSend, defaultValue: isBass ? 0 : 30, accent: accent)
                        .padding(4).background(RoundedRectangle(cornerRadius: 10).fill(tint))
                    Rectangle().fill(Palette.line).frame(width: 1, height: 70)
                    KnobView(label: "Size", value: size, defaultValue: 40, accent: Palette.onDark)
                }
            }
            card("DELAY", "send from \(who) · bus shared") {
                HStack(alignment: .top, spacing: 8) {
                    KnobView(label: "Send", value: delaySend, defaultValue: isBass ? 30 : 0, accent: accent)
                        .padding(4).background(RoundedRectangle(cornerRadius: 10).fill(tint))
                    Rectangle().fill(Palette.line).frame(width: 1, height: 70)
                    KnobView(label: "Time", value: dTime, defaultValue: 67, snap: Stops.delay,
                             display: Stops.delayLabels[Stops.delay.firstIndex(of: fx.delayTime) ?? 2], accent: Palette.onDark)
                    KnobView(label: "Fdbk", value: dFb, defaultValue: 35, accent: Palette.onDark)
                }
            }
        }
        .padding(.bottom, 4)
    }

    /// One filter control plus its optional LFO: LFO toggle, then speed chips and a depth knob.
    private func lfoColumn(_ label: String, value: Binding<Int>, defaultValue: Int, lfo: Binding<LfoParams>) -> some View {
        let depth = Binding(get: { lfo.wrappedValue.depth }, set: { var l = lfo.wrappedValue; l.depth = $0; lfo.wrappedValue = l })
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 2) {
                KnobView(label: label, value: value, defaultValue: defaultValue, accent: accent)
                if lfo.wrappedValue.on { KnobView(label: "Depth", value: depth, defaultValue: 50, accent: accent) }
            }
            HStack(spacing: 3) {
                Chip(title: "LFO", on: lfo.wrappedValue.on, color: Palette.bass, minHeight: 32) {
                    var l = lfo.wrappedValue; l.on.toggle(); lfo.wrappedValue = l
                }
                .frame(width: lfo.wrappedValue.on ? 52 : 68)
                if lfo.wrappedValue.on {
                    ForEach(0..<3, id: \.self) { i in
                        Chip(title: Stops.lfoNames[i], on: lfo.wrappedValue.rate == i, color: Palette.line, minHeight: 32) {
                            var l = lfo.wrappedValue; l.rate = i; lfo.wrappedValue = l
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Mix page

    private var mixView: some View {
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Instrument.allCases) { inst in
                    let ch = inst.channel
                    let col = inst == .bass ? Palette.bass : Palette.led
                    let muted = engine.params.muted(ch)
                    let level = Binding(get: { engine.params.levels[ch.rawValue] }, set: { engine.params.levels[ch.rawValue] = $0 })
                    VStack(spacing: 4) {
                        Text(inst == .snare && engine.params.snareIsClap ? "CLAP" : inst.rawValue)
                            .font(.system(size: 8, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                        FaderView(label: inst.rawValue, value: level, accent: col, dim: muted)
                        Button { engine.params.mutes[ch.rawValue].toggle() } label: {
                            Text("M").font(.system(size: 13, weight: .heavy))
                                .foregroundStyle(muted ? Palette.onDark : Palette.line)
                                .frame(width: 32, height: 32)
                                .inkSurface(muted ? col : Palette.ctl, radius: 8, pressed: muted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Mute \(inst.rawValue)")
                        .accessibilityAddTraits(muted ? .isSelected : [])
                    }
                    .frame(maxWidth: .infinity)
                }
                Rectangle().fill(Palette.line).frame(width: 1, height: 280).padding(.horizontal, 3)
                busStrip("REVERB", "RTN", "Reverb return", param(\.fx.reverbLevel), 67)
                busStrip("DELAY", "RTN", "Delay return", param(\.fx.delayLevel), 67)
                busStrip("MASTER", "OUT", "Master", param(\.master), 75)
            }
            Text("Drag a fader to set the level. Double-tap to reset. M mutes a channel.")
                .font(.system(size: 10)).foregroundStyle(Palette.helpInk).multilineTextAlignment(.center)
        }
        .padding(.vertical, 8).padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 2))
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func busStrip(_ title: String, _ tag: String, _ label: String, _ value: Binding<Int>, _ def: Int) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.system(size: 8, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
            FaderView(label: label, value: value, defaultValue: def, accent: Palette.line)
            Text(tag).font(.system(size: 8, weight: .bold)).foregroundStyle(Palette.helpInk)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Transport

    private var transport: some View {
        HStack(spacing: 10) {
            Button { engine.togglePlay() } label: {
                HStack {
                    Image(systemName: engine.isPlaying ? "stop.fill" : "play.fill")
                    Text(engine.isPlaying ? "STOP" : "PLAY").font(.custom(Fonts.display, size: 26))
                }
                .foregroundStyle(Palette.onDark)
                .frame(maxWidth: .infinity, minHeight: 60)
                .inkSurface(engine.isPlaying ? Palette.current : Palette.line, radius: 14)
            }
            .buttonStyle(.plain)
            Button { engine.bpm -= 1 } label: { tempoLabel("−") }.buttonStyle(.plain).accessibilityLabel("Slower")
            VStack(spacing: 0) {
                Text("\(engine.bpm)").font(.system(size: 24, weight: .heavy))
                Text("BPM").font(.system(size: 9, weight: .bold)).tracking(1.2)
            }
            .foregroundStyle(Palette.line).frame(minWidth: 52)
            Button { engine.bpm += 1 } label: { tempoLabel("+") }.buttonStyle(.plain).accessibilityLabel("Faster")
        }
    }

    private func tempoLabel(_ s: String) -> some View {
        Text(s).font(.system(size: 22, weight: .heavy)).foregroundStyle(Palette.onDark)
            .frame(width: 46, height: 60).inkSurface(Palette.line, radius: 12)
    }

    // MARK: Pattern actions

    private func pickDrums(_ g: DrumGenre) {
        engine.pattern = parseDrumPattern(g.pattern)
        engine.bpm = g.bpm
        engine.drumGenreId = g.id
        engine.drumsCleared = false
    }

    private func pickBass(_ g: BassGenre) {
        engine.bass = parseBassPattern(g.pattern)
        engine.bassGenreId = g.id
        engine.bassCleared = false
    }

    private func randomize() {
        if isBass {
            if let next = Randomizer.bass(genreId: engine.bassGenreId) { engine.bass = next; engine.bassCleared = false }
        } else {
            engine.pattern = Randomizer.drums(genreId: engine.drumsCleared ? "none" : engine.drumGenreId)
            engine.drumsCleared = false
        }
    }

    private func clear() {
        if isBass { engine.bass = emptyBass(); engine.bassCleared = true }
        else { engine.pattern = emptyDrumPattern(); engine.drumsCleared = true }
    }
}
