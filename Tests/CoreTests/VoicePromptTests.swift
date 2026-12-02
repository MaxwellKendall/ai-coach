import Foundation
import FoundationModels
import Testing
@testable import AICoach

/// TKL-1171: the spoken-log and voice-onboarding evals are gone, so this is what keeps their prompts inside the on-device
/// model's 4,096-token context. Each prompt is built with the full exercise catalog on hand, and its instructions plus
/// the answer's schema must leave most of the context for what was said and the answer. FIT-78 is what happens
/// otherwise: a prompt that grew with the catalog failed every request. Spoken edits: `WorkoutAgentPromptTests`.
struct VoicePromptTests {
    /// Records what each session is told and the schema it must answer in, then fails the call.
    final class Recorder: AIModel, @unchecked Sendable {
        var prompts: [(instructions: String, schema: String)] = []
        var name: String { "recorder" }
        var isAvailable: Bool { true }
        func session(tools: [any Tool], instructions: String) -> any AISession { Session(recorder: self, instructions: instructions) }

        struct Session: AISession {
            let recorder: Recorder
            let instructions: String
            func respond(to prompt: String) async throws -> String {
                recorder.prompts.append((instructions, ""))
                throw AIFailure.other
            }
            func respond<Content: Generable>(to prompt: String, generating type: Content.Type) async throws -> Content {
                let schema = String(decoding: try JSONEncoder().encode(Content.generationSchema), as: UTF8.self)
                recorder.prompts.append((instructions, schema))
                throw AIFailure.other
            }
        }
    }

    /// ~4 characters a token: 4,000 characters is ~1,000 tokens, a quarter of the context.
    static let limit = 4_000

    static func catalog() throws -> (catalog: [Exercise], names: [String: String]) {
        let seeds = try Seeder.decode([TemplateSeed].self, "exercises", .main)
        return (seeds.compactMap { Exercise(slug: $0.slug, attributes: $0.attributes) },
                Dictionary(uniqueKeysWithValues: seeds.map { ($0.slug, $0.name) }))
    }

    @Test func spokenLogPromptFits() async throws {
        let recorder = Recorder()
        _ = try? await LogParser.parse("slept 7 hours, oatmeal for breakfast, weighed 203.4", model: recorder)
        let prompt = try #require(recorder.prompts.first)
        #expect(!prompt.schema.isEmpty)
        #expect(prompt.instructions.count + prompt.schema.count < Self.limit,
                "\(prompt.instructions.count) + \(prompt.schema.count) characters")
    }

    @MainActor @Test(arguments: [OnboardingStep.goals, .exercises, .starts])
    func onboardingPromptFits(_ step: OnboardingStep) async throws {
        let (catalog, names) = try Self.catalog()
        #expect(catalog.count > 500, "the full catalog: \(catalog.count)")
        let recorder = Recorder()
        var answers = OnboardingAnswers()
        _ = try? await OnboardingSpeech.hear("squat 315 by June, no barbell, bench 185 for 5", on: step, into: &answers,
                                             catalog: catalog, names: names, model: recorder)
        let prompt = try #require(recorder.prompts.first)
        #expect(!prompt.schema.isEmpty)
        #expect(prompt.instructions.count + prompt.schema.count < Self.limit,
                "\(step): \(prompt.instructions.count) + \(prompt.schema.count) characters")
    }
}
