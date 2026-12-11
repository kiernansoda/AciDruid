import AVFoundation
import Combine

/// Saved between launches (UserDefaults).
private struct SavedState: Codable {
    var pattern: [[Int]]
    var bass: [BassStep]
    var bpm: Int
    var params: Params
    var drumGenreId: String
    var bassGenreId: String
    var drumsCleared: Bool
    var bassCleared: Bool
}

/// Owns the AVAudioEngine and every piece of editable state the UI binds to.
final class SequencerEngine: ObservableObject {
    @Published var pattern: DrumPattern = emptyDrumPattern() { didSet { changed() } }
    @Published var bass: [BassStep] = emptyBass() { didSet { changed() } }
    @Published var params = Params() { didSet { changed() } }
    @Published var bpm: Int = 124 {
        didSet {
            // Clamp without re-entering: assigning inside didSet re-triggers the observer.
            let clamped = min(200, max(60, bpm))
            if clamped != bpm { bpm = clamped; return }
            changed()
        }
    }
    @Published var drumGenreId = "house" { didSet { scheduleSave() } }
    @Published var bassGenreId = "acid" { didSet { scheduleSave() } }
    @Published var drumsCleared = false { didSet { scheduleSave() } }
    @Published var bassCleared = false { didSet { scheduleSave() } }
    @Published private(set) var isPlaying = false
    @Published private(set) var drumPlayhead = -1
    @Published private(set) var bassPlayhead = -1

    private let engine = AVAudioEngine()
    private var core: SynthCore?
    private var timer: Timer?
    private var saveWork: DispatchWorkItem?
    private static let key = "acidruid.state.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(SavedState.self, from: data),
           saved.pattern.count == 4, saved.bass.count == stepCount {
            pattern = Dictionary(uniqueKeysWithValues: Track.allCases.map { ($0, saved.pattern[$0.index]) })
            bass = saved.bass
            params = saved.params
            bpm = saved.bpm
            drumGenreId = saved.drumGenreId
            bassGenreId = saved.bassGenreId
            drumsCleared = saved.drumsCleared
            bassCleared = saved.bassCleared
        } else if let g = Spec.shared.genres.drums.first(where: { $0.id == "house" }),
                  let b = Spec.shared.bass.genres.first(where: { $0.id == "acid" }) {
            pattern = parseDrumPattern(g.pattern)
            bass = parseBassPattern(b.pattern)
            bpm = g.bpm
        }
    }

    // MARK: State plumbing

    private var snapshot: SynthSnapshot {
        SynthSnapshot(pattern: Track.allCases.map { pattern[$0] ?? [Int](repeating: 0, count: stepCount) },
                      bass: bass, bpm: Double(bpm), params: params)
    }

    private func changed() {
        core?.set(snapshot)
        scheduleSave()
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func save() {
        let saved = SavedState(pattern: Track.allCases.map { pattern[$0] ?? [] }, bass: bass, bpm: bpm, params: params,
                               drumGenreId: drumGenreId, bassGenreId: bassGenreId,
                               drumsCleared: drumsCleared, bassCleared: bassCleared)
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    // MARK: Audio

    private func build() throws {
        guard core == nil else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [])   // plays with the silent switch on
        try session.setActive(true)

        let sr = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let synth = SynthCore(sampleRate: sr > 0 ? sr : 44100)
        let format = AVAudioFormat(standardFormatWithSampleRate: synth.sampleRate, channels: 2)!
        let node = AVAudioSourceNode(format: format) { _, _, frames, bufferList in
            let abl = UnsafeMutableAudioBufferListPointer(bufferList)
            guard abl.count >= 2,
                  let l = abl[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = abl[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            synth.render(frames: Int(frames), left: l, right: r)
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        core = synth
        synth.set(snapshot)
    }

    private func ensureRunning() -> Bool {
        do {
            try build()
            if !engine.isRunning { try engine.start() }
            return true
        } catch {
            print("Audio start failed: \(error)")
            return false
        }
    }

    func togglePlay() { isPlaying ? stop() : play() }

    func play() {
        guard ensureRunning() else { return }
        core?.set(snapshot)
        core?.setPlaying(true)
        isPlaying = true
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self, let core = self.core else { return }
            if self.drumPlayhead != core.drumPlayhead { self.drumPlayhead = core.drumPlayhead }
            if self.bassPlayhead != core.bassPlayhead { self.bassPlayhead = core.bassPlayhead }
        }
    }

    func stop() {
        core?.setPlaying(false)
        isPlaying = false
        drumPlayhead = -1; bassPlayhead = -1
        timer?.invalidate(); timer = nil
    }

    func audition(_ track: Track, velocity: Int = 3) {
        guard ensureRunning() else { return }
        core?.audition(track, velocity: velocity)
    }

    func auditionBass(note: Int, accent: Bool = false) {
        guard ensureRunning() else { return }
        core?.auditionBass(note: note, accent: accent)
    }
}
