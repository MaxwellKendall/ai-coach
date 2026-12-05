import Foundation
import Testing
@testable import AICoach

/// TKL-276: weights said the way people say them in a gym, so a number the model heard is accepted as said.
struct GymNumberTests {
    @Test(arguments: [("one oh five", 105.0), ("did it at one-oh-five", 105), ("two oh five for five", 205),
                      ("one hundred eighty-five", 185), ("a hundred eighty five", 185), ("one hundred and five", 105),
                      ("a hundred", 100), ("three hundred fifteen", 315), ("one eighty-five", 185)])
    func weightsAreHeard(_ text: String, _ value: Double) {
        #expect(SpokenNumbers.values(in: text).contains(value))
    }

    @Test func aWeightSaidWithHundredIsOnlyTheWeight() {
        #expect(SpokenNumbers.values(in: "one hundred eighty-five") == [185])
        #expect(SpokenNumbers.values(in: "one oh five") == [105])
    }

    @Test func ohIsOnlyAZeroInsideANumber() {
        #expect(SpokenNumbers.values(in: "oh five more reps") == [5])
        #expect(SpokenNumbers.values(in: "six and a half hours").contains(6.5))
    }
}

/// TKL-276: every logging mic tells the recognizer the lifts it will hear, with the shorthand people say for them.
struct DictationVocabularyTests {
    @Test func liftsComeWithTheirShorthand() {
        let words = DictationVocabulary.words(for: ["Romanian Deadlift", "Overhead Press", "Bench Press"])
        for expected in ["Romanian Deadlift", "RDL", "Overhead Press", "OHP", "Bench Press", "bench"] {
            #expect(words.contains(expected), "missing \(expected)")
        }
    }

    @Test func loggingWordsAreAlwaysThere() {
        let words = DictationVocabulary.words(for: [])
        for expected in ["reps", "sets", "pounds", "RPE", "AMRAP"] { #expect(words.contains(expected)) }
    }

    @Test func noRepeatsAndTheListStaysShort() {
        let names = (0..<300).map { "Lift \($0)" } + ["Bench Press", "Bench Press", "Dumbbell Bench Press"]
        let words = DictationVocabulary.words(for: names)
        #expect(Set(words).count == words.count)
        #expect(words.count <= DictationVocabulary.limit)
        // The session's own lifts come first, so they survive the cap.
        #expect(words.prefix(3) == ["Lift 0", "Lift 1", "Lift 2"])
    }
}
