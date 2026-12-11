import Foundation

// Decodes the bundled capability spec (Resources/step-sequencer.spec.json),
// the same file the Expo app reads. Only the parts the native app uses are modelled.

struct Spec: Decodable {
    struct Genres: Decodable {
        let drums: [DrumGenre]
        let bass: [BassRuleGenre]
    }
    struct BassSection: Decodable {
        let genres: [BassGenre]
    }
    let genres: Genres
    let bass: BassSection

    static let shared: Spec = {
        guard let url = Bundle.main.url(forResource: "step-sequencer.spec", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let spec = try? JSONDecoder().decode(Spec.self, from: data) else {
            fatalError("step-sequencer.spec.json missing or unreadable")
        }
        return spec
    }()
}

struct DrumRuleDTO: Decodable {
    let lock: [Int]
    let add: [[Double]]      // [step, probability]
    let vel: [Int]
}

struct DrumTheme: Decodable {
    let band: String?
    let headerInk: String?
}

struct DrumGenre: Decodable, Identifiable {
    let id: String
    let label: String
    let bpm: Int
    let pattern: [String: String]
    let theme: DrumTheme?
    let randomRules: [String: DrumRuleDTO]?
}

struct BassGenre: Decodable, Identifiable {
    let id: String
    let label: String
    let pattern: String
}

struct BassRuleGenre: Decodable {
    struct Rules: Decodable {
        let play: [Double]
        let notes: [Int]
        let accent: Double
        let glide: Double
        let root: Bool
    }
    let id: String
    let randomRules: Rules?
}
