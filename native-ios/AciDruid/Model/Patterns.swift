import Foundation

// Port of src/audio/patterns.ts

let stepCount = 16

enum Track: String, CaseIterable, Hashable {
    case kick, snare, openHat, closedHat
}

/// Velocity 0...4 per step, per drum track.
typealias DrumPattern = [Track: [Int]]

struct BassStep: Equatable, Codable {
    var on = false
    var note = 0          // semitones above C2, 0...24
    var accent = false
    var glide = false
}

func emptyDrumPattern() -> DrumPattern {
    Dictionary(uniqueKeysWithValues: Track.allCases.map { ($0, [Int](repeating: 0, count: stepCount)) })
}

func emptyBass() -> [BassStep] {
    [BassStep](repeating: BassStep(), count: stepCount)
}

func parseDrumPattern(_ strings: [String: String]) -> DrumPattern {
    var out = emptyDrumPattern()
    for track in Track.allCases {
        guard let text = strings[track.rawValue] else { continue }
        out[track] = text.map { Int(String($0)) ?? 0 }
    }
    return out
}

/// '-' rest, else <semitones above C2>[a = accent][g = glide]
func parseBassPattern(_ text: String) -> [BassStep] {
    let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    return (0..<stepCount).map { i in
        let token = i < tokens.count ? tokens[i] : "-"
        if token == "-" { return BassStep() }
        let digits = token.prefix(while: { $0.isNumber })
        return BassStep(on: true,
                        note: min(24, max(0, Int(digits) ?? 0)),
                        accent: token.contains("a"),
                        glide: token.contains("g"))
    }
}
