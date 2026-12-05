import Foundation

/// TKL-274: what's said to workout mode's one mic, sorted by code so it's instant and never leaves the phone.
/// A set log still goes to the on-device set parser; swaps and a set more or less are made by code; how it feels is
/// the session's note. Free-form edits on a server model wait on TKL-275.
enum WorkoutSpeech {
    enum Route: Equatable, Sendable {
        /// How the set on the card went: "eight at 185", "last set was six".
        case log
        /// The session's note: "my shoulder hurts", and everything said on the finish card.
        case note
        /// "swap this for dumbbell press": the library name of the lift to swap in.
        case swap(to: String)
        /// A swap asked for without a lift the code can find: the swap sheet opens.
        case swapByHand
        case addSet
        case dropSet
    }

    /// `current` is the name of the lift on the card (nil on the finish card); `library` the names a swap can land on.
    static func route(_ said: String, current: String?, library: some Sequence<String>) -> Route {
        guard let current else { return .note }
        let words = SaidChecks.words(said)
        if words.contains(#/\s(?:drop|remove|cut|skip|less|fewer)\s(?:(?:a|one|the|last|the last)\s)?set\s/#) { return .dropSet }
        if words.contains(#/\s(?:add|another|extra|more)\s(?:(?:a|one|an|another|extra)\s)?set\s/#) { return .addSet }
        if words.contains(#/\s(?:swap|instead|switch|replace|change)\s/#) {
            let named = SaidChecks.named(in: said, library: library).filter { $0.lowercased() != current.lowercased() }
            return named.max { $0.count < $1.count }.map { .swap(to: $0) } ?? .swapByHand
        }
        if !SpokenNumbers.values(in: said).isEmpty { return .log }
        let feel: Set<String> = ["hurt", "hurts", "hurting", "pain", "painful", "sore", "tight", "tweak", "tweaked", "pinch",
                                 "pinched", "felt", "feel", "feels", "feeling"]
        let list = words.split(separator: " ").map(String.init)
        if !feel.isDisjoint(with: list) || BodyArea.mentioned(in: list) != nil { return .note }
        return .log
    }
}
