import Foundation

/// The shared word lists, read once.
struct Lexicon {
    static let shared = Lexicon(try! JSON.parse(Data(lexiconJSON.utf8)))
    private let sets: [String: Set<String>]
    private let maps: [String: [String: Int]]
    private let names: [String: [String: String]]
    let quietRepeats: [String: (String, Int)]
    let priorityPhrases: [[String]]

    init(_ j: JSON) {
        var sets: [String: Set<String>] = [:], maps: [String: [String: Int]] = [:], names: [String: [String: String]] = [:]
        for (k, v) in j.object ?? [:] {
            if let a = v.array { sets[k] = Set(a.compactMap(\.string)) }
            if let o = v.object { maps[k] = o.compactMapValues(\.int); names[k] = o.compactMapValues(\.string) }
        }
        (self.sets, self.maps, self.names) = (sets, maps, names)
        quietRepeats = (j["quietRepeats"].object ?? [:]).compactMapValues { v in v.array.flatMap { a in a[0].string.map { ($0, a[1].int ?? 1) } } }
        priorityPhrases = (j["priorityPhrases"].array ?? []).map { ($0.array ?? []).compactMap(\.string) }
    }
    func has(_ list: String, _ w: String?) -> Bool { w.map { sets[list]!.contains($0) } ?? false }
    func num(_ map: String, _ w: String?) -> Int? { w.flatMap { maps[map]![$0] } }
    func name(_ map: String, _ w: String?) -> String? { w.flatMap { names[map]![$0] } }
}

/// True if the built-in word lists equal the shared ones.
public func lexiconMatches(_ shared: JSON) -> Bool { (try? JSON.parse(Data(lexiconJSON.utf8))) == shared }
