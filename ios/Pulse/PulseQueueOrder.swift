import Foundation

enum PulseQueueOrder {
    // A lazy collection can evaluate its predicate repeatedly while calculating slice
    // bounds. Keep deduplication in one explicit pass so those bounds never change.
    static func shake<T>(_ tracks: [T], cached: [T], current: String?, key: (T) -> String) -> [T] {
        var seen = Set<String>()
        if let current { seen.insert(current) }
        var result: [T] = []
        if let first = cached.randomElement(), seen.insert(key(first)).inserted {
            result.append(first)
        }
        for track in tracks.shuffled() {
            if seen.insert(key(track)).inserted { result.append(track) }
            if result.count == 100 { break }
        }
        return result
    }

    static func shuffled<T>(_ tracks: [T], keeping current: String, key: (T) -> String) -> [T] {
        guard let selected = tracks.first(where: { key($0) == current }) else { return tracks.shuffled() }
        return [selected] + tracks.filter { key($0) != current }.shuffled()
    }
}
