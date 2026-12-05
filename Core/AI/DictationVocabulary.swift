import Foundation

/// TKL-276: the words a logging mic should expect, handed to the recognizer as contextual strings so "RDL" isn't
/// heard as "our deal". The session's own lifts first, each followed by the shorthand people say for it, then the
/// words every set log uses.
enum DictationVocabulary {
    /// Apple advises keeping contextual strings to about a hundred phrases.
    static let limit = 100

    /// Shorthand said for a lift, keyed by a phrase its catalog name contains (lowercased).
    private static let shorthand: [(phrase: String, said: [String])] = [
        ("romanian deadlift", ["RDL", "RDLs"]),
        ("stiff-leg deadlift", ["SLDL"]),
        ("overhead press", ["OHP"]),
        ("bench press", ["bench"]),
        ("bulgarian split squat", ["BSS", "Bulgarians"]),
        ("front squat", ["front squats"]),
        ("back squat", ["squats"]),
        ("pull-up", ["pull-ups"]),
        ("chin-up", ["chin-ups"]),
        ("lat pulldown", ["pulldowns", "lat pull"]),
        ("face pull", ["face pulls"]),
        ("hip thrust", ["hip thrusts"]),
        ("dumbbell", ["DB"]),
        ("kettlebell", ["KB"]),
    ]

    /// Words in nearly every spoken set log.
    static let logging = ["reps", "sets", "pounds", "kilos", "plates", "RPE", "AMRAP", "PR", "to failure", "warm-up"]

    static func words(for names: [String]) -> [String] {
        var seen = Set<String>()
        var words: [String] = []
        func add(_ word: String) {
            guard words.count < limit, seen.insert(word.lowercased()).inserted else { return }
            words.append(word)
        }
        for name in names {
            add(name)
            let lowered = name.lowercased()
            for entry in shorthand where lowered.contains(entry.phrase) { entry.said.forEach(add) }
        }
        logging.forEach(add)
        return words
    }
}
