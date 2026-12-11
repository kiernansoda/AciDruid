import Foundation

// Port of src/audio/randomize.ts: genre rules plus extra "feels" per genre.
// RANDOM picks one feel (never the same twice in a row) and adds chance jitter.

struct Rule {
    var lock: [Int]
    var add: [(step: Int, p: Double)]
    var vel: [Int]
}
typealias Tracks = [Track: Rule]

private func R(_ lock: [Int], _ add: [([Int], Double)] = [], _ vel: [Int] = [3, 4]) -> Rule {
    Rule(lock: lock, add: add.flatMap { steps, p in steps.map { ($0, p) } }, vel: vel)
}
private func T(_ kick: Rule, _ snare: Rule, _ openHat: Rule, _ closedHat: Rule) -> Tracks {
    [.kick: kick, .snare: snare, .openHat: openHat, .closedHat: closedHat]
}

private let EVEN = [0, 2, 4, 6, 8, 10, 12, 14]
private let ODD = [1, 3, 5, 7, 9, 11, 13, 15]
private let ALL = EVEN + ODD
private let BEATS = [0, 4, 8, 12]
private let OFF = [2, 6, 10, 14]

private let VARIANTS: [String: [Tracks]] = [
    "house": [
        T(R(BEATS), R([4, 12]), R([], [(OFF, 0.9)], [3]), R([], [(ODD, 0.85), (EVEN, 0.3)], [1, 2])),            // Disco
        T(R(BEATS, [], [3]), R([12], [([4], 0.5)], [2, 3]), R([], [([6, 14], 0.5)], [1, 2]), R([], [(OFF, 0.6)], [1, 2])), // Deep
        T(R(BEATS), R([4, 12], [([7, 15], 0.35)], [1, 2, 3]), R([], [(OFF, 0.6)], [2, 3]), R([], [(ODD, 0.7)], [1, 2]))   // Chicago
    ],
    "techno": [
        T(R(BEATS, [], [4]), R([], [([12], 0.5)], [2]), R([], [(OFF, 0.5)], [1, 2]), R([], [(OFF, 0.5), (ODD, 0.2)], [1, 2])),                    // Minimal
        T(R(BEATS, [([3, 7, 11, 15], 0.6)], [3, 4]), R([], [([4, 12], 0.9)], [3, 4]), R([], [(OFF, 0.5)], [2, 3]), R([], [(ALL, 0.5)], [2, 3])), // Hard
        T(R([0], [([3, 6, 10, 13], 0.7)], [3, 4]), R([], [([4, 12], 0.6), ([7, 15], 0.2)], [2, 3]), R([], [([2, 10, 14], 0.5)], [2, 3]), R([], [(EVEN, 0.7)], [1, 2, 3])) // Broken
    ],
    "dnb": [
        T(R([0], [([10], 1)]), R([4, 12]), R([], [([14], 0.3)], [2, 3]), R([], [(EVEN, 0.9)], [2, 3])),                                                             // Two-step
        T(R([0], [([2], 0.8), ([10], 0.9), ([11], 0.5)]), R([4, 12], [([7, 9, 14], 0.55)], [1, 2, 3]), R([], [([14], 0.2)], [2]), R([], [(EVEN, 0.9)], [2, 3])),     // Amen
        T(R([0], [([10], 0.9), ([7], 0.3)]), R([4, 12]), R([], [([6], 0.2)], [2]), R([], [(ALL, 0.85)], [1, 2])),                                                    // Roller
        T(R([0], [([10], 0.7), ([3], 0.3)]), R([4, 12], [([7, 15], 0.4)], [1, 2, 3]), R([], [([2, 10], 0.3)], [1, 2]), R([], [(EVEN, 0.7)], [1, 2]))                 // Liquid
    ],
    "acid": [
        T(R(BEATS, [], [4]), R([], [([4, 12], 0.6)], [2, 3]), R([], [(OFF, 0.95)], [3]), R([], [(ODD, 0.3)], [1, 2])),                                               // Off-beat
        T(R(BEATS, [([14], 0.6), ([6], 0.3)], [3, 4]), R([], [([4, 12], 0.9)], [3, 4]), R([], [([2, 10], 0.6)], [2, 3]), R([], [(ODD, 0.6)], [1, 2]))                // Pumping
    ],
    "electro": [
        T(R([0], [([3, 6, 10, 11], 0.7)], [3, 4]), R([4, 12]), R([], [([14], 0.5)], [2, 3]), R([], [(ODD, 0.8)], [1, 2])),                                           // Planet-Rock
        T(R([0], [([2, 3, 7, 10], 0.6)], [4]), R([4, 12]), R([], [([15], 0.4)], [2]), R([], [(OFF, 0.8)], [1, 2])),                                                  // Miami bass
        T(R([0], [([10], 0.7)], [3, 4]), R([12], [([4], 0.5)], [3, 4]), R([], [([14], 0.3)], [2]), R([], [(EVEN, 0.6)], [1, 2]))                                      // Stripped
    ],
    "breakbeat": [
        T(R([0], [([10, 11], 0.8), ([2], 0.3)]), R([4, 12], [([7, 9, 15], 0.4)], [1, 2, 3]), R([], [([14], 0.5)], [2]), R([], [(EVEN, 0.9)], [2, 3])),               // Funky
        T(R([0, 8], [([2, 10], 0.6)], [4]), R([4, 12], [], [4]), R([], [([6, 14], 0.7)], [2, 3]), R([], [(ALL, 0.5)], [1, 2])),                                       // Big beat
        T(R([0], [([2, 10], 0.8)]), R([4, 12], [([7, 9, 13, 14], 0.6)], [1, 2, 3]), R([], [([6], 0.2)], [2]), R([], [(EVEN, 0.7)], [2, 3]))                           // Jungle
    ],
    "trap": [
        T(R([0], [([7, 10], 0.6)]), R([8], [], [4]), R([], [([15], 0.3)], [2]), R([], [(([0, 2, 4, 6, 8, 10]), 0.85), ([12, 13, 14, 15], 0.95)], [1, 2, 3])),        // Hat rolls
        T(R([0], [([3, 6, 10, 13], 0.7)]), R([8], [([15], 0.3)], [4]), R([], [([7], 0.25)], [2]), R([], [(EVEN, 0.8), ([11, 13, 15], 0.5)], [1, 2, 3]))              // Drill
    ],
    "garage": [
        T(R(BEATS, [([10, 14], 0.5)]), R([4, 12], [], [3, 4]), R([], [([6, 14], 0.6)], [2]), R([], [(EVEN, 0.9)], [2, 3])),                                           // Speed garage
        T(R([0], [([10, 11], 0.8), ([6], 0.3)]), R([4, 12], [([7, 9, 15], 0.45)], [1, 2]), R([], [([14], 0.6)], [2]), R([], [(EVEN, 0.85), (ODD, 0.3)], [2, 3]))      // Skippy
    ]
]

private func chance(_ p: Double) -> Bool { Double.random(in: 0..<1) < p }
private func pick<T>(_ list: [T]) -> T { list[Int.random(in: 0..<list.count)] }

enum Randomizer {
    private static var lastVariant: [String: Int] = [:]

    private static func rules(from dto: [String: DrumRuleDTO]) -> Tracks {
        var out: Tracks = [:]
        for track in Track.allCases {
            guard let r = dto[track.rawValue] else { continue }
            out[track] = Rule(lock: r.lock, add: r.add.map { (Int($0[0]), $0[1]) }, vel: r.vel)
        }
        return out
    }

    /// Free play / unknown genre ids roll a random genre first.
    static func drums(genreId: String, spec: Spec = .shared) -> DrumPattern {
        let genres = spec.genres.drums.filter { $0.randomRules != nil }
        let genre = genres.first(where: { $0.id == genreId }) ?? pick(genres)
        let options = [rules(from: genre.randomRules!)] + (VARIANTS[genre.id] ?? [])
        var idx = Int.random(in: 0..<options.count)
        if options.count > 1, idx == lastVariant[genre.id] { idx = (idx + 1) % options.count }
        lastVariant[genre.id] = idx
        let chosen = options[idx]
        let starter = parseDrumPattern(genre.pattern)

        var out = emptyDrumPattern()
        for track in Track.allCases {
            guard let rule = chosen[track] else { continue }
            var row = [Int](repeating: 0, count: stepCount)
            for (step, p) in rule.add where chance(p) { row[step] = pick(rule.vel) }
            for step in rule.lock {
                let base = starter[track]?[step] ?? 0
                let level = base > 0 ? base : pick(rule.vel)
                row[step] = chance(0.25) ? min(4, max(1, level + pick([-1, 1]))) : level
            }
            out[track] = row
        }
        return out
    }

    static func bass(genreId: String, spec: Spec = .shared) -> [BassStep]? {
        guard let r = spec.genres.bass.first(where: { $0.id == genreId })?.randomRules else { return nil }
        var steps: [BassStep] = (0..<stepCount).map { i in
            let on = chance(r.play[i])
            return BassStep(on: on, note: on ? pick(r.notes) : 0, accent: on && chance(r.accent), glide: false)
        }
        if r.root { steps[0] = BassStep(on: true, note: 0, accent: chance(0.5), glide: false) }
        if !steps.contains(where: { $0.on }) { steps[2] = BassStep(on: true) }
        for i in 0..<stepCount {
            let prev = steps[(i + stepCount - 1) % stepCount]
            steps[i].glide = steps[i].on && prev.on && chance(r.glide)
        }
        return steps
    }
}
