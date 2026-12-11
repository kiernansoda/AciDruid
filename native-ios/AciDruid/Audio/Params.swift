import Foundation

// Editable sound parameters. Port of the state fields on SequencerEngine in engine.ts.
// Everything is Codable so it can be saved, and Equatable so the UI can diff it.

enum Channel: Int, CaseIterable, Codable {
    case kick, snare, openHat, closedHat, bass

    var track: Track? {
        switch self {
        case .kick: return .kick
        case .snare: return .snare
        case .openHat: return .openHat
        case .closedHat: return .closedHat
        case .bass: return nil
        }
    }
}

extension Track {
    var channel: Channel {
        switch self {
        case .kick: return .kick
        case .snare: return .snare
        case .openHat: return .openHat
        case .closedHat: return .closedHat
        }
    }
    var index: Int { Track.allCases.firstIndex(of: self)! }
}

struct Tweak: Codable, Equatable {
    var tune = 50
    var decay = 50
}

struct BassParams: Codable, Equatable {
    var tune = 50, cutoff = 40, resonance = 60, decay = 40, accent = 60, glide = 40, speed = 0
}

struct DrumFilter: Codable, Equatable {
    var type: FilterType = .lowpass
    var cutoff = 100
    var resonance = 10
}

struct Fx: Codable, Equatable {
    var reverbSize = 40, reverbLevel = 67
    var delayTime = 67, delayFeedback = 35, delayLevel = 67
}

struct Send: Codable, Equatable {
    var reverb: Int
    var delay: Int
}

struct LfoParams: Codable, Equatable {
    var on = false
    var rate = 1       // 0 slow, 1 medium, 2 fast
    var depth = 50
}

enum DrumCharacter: String, Codable { case original, r70 }
enum BassWave: String, Codable { case sawtooth, square }

struct Params: Codable, Equatable {
    var tweaks = [Tweak](repeating: Tweak(), count: 4)             // indexed by Track.index
    var bass = BassParams()
    var filter = DrumFilter()
    var fx = Fx()
    var drumsSend = Send(reverb: 30, delay: 0)
    var bassSend = Send(reverb: 0, delay: 30)
    var levels = [Int](repeating: 75, count: 5)                    // indexed by Channel.rawValue
    var mutes = [Bool](repeating: false, count: 5)
    var master = 75
    var lfoCutoff = LfoParams()
    var lfoResonance = LfoParams()
    var snareIsClap = false
    var drumCharacter: DrumCharacter = .original
    var bassWave: BassWave = .sawtooth

    func level(_ c: Channel) -> Int { levels[c.rawValue] }
    func muted(_ c: Channel) -> Bool { mutes[c.rawValue] }
}

// Constants shared with the UI (from engine.ts / App.tsx).
enum Stops {
    static let tune = [0, 16, 34, 50, 66, 84, 100]
    static let bassSpeed = [0, 33, 67, 100]
    static let bassSpeedLabels = ["1/16", "1/8", "1/4", "1"]
    static let bassSpeedSteps: [Double] = [1, 2, 4, 16]
    static let delay = [0, 33, 67, 100]
    static let delayLabels = ["1/16", "1/8", ".1/8", "1/4"]
    static let delaySteps: [Float] = [1, 2, 3, 4]
    static let character = [0, 100]
    static let lfoBeats: [Double] = [4, 2, 1]
    static let lfoNames = ["SLOW", "MED", "FAST"]

    static func nearestIndex(_ stops: [Int], _ v: Int) -> Int {
        stops.indices.min(by: { abs(stops[$0] - v) < abs(stops[$1] - v) })!
    }
}
