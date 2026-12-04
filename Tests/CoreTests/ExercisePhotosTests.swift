import Foundation
import Testing
import UIKit
@testable import AICoach

/// FIT-317: free-exercise-db's photos matched to the catalog.
struct ExercisePhotosTests {
    private let catalog = try! Seeder.decode([TemplateSeed].self, "exercises", .main)
    private let json = try! Data(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Fixtures/free-exercise-db.json"))

    /// The ready-made programs' exercises, every choice of each item.
    private var programExercises: Set<String> {
        Set(ReadyProgram.all.flatMap(\.sessions).flatMap(\.exercises).flatMap(\.choices))
    }

    @Test func matchesImportedExercisesByNameAndCardsByAlias() throws {
        let map = try ExercisePhotos.map(json: json, catalog: catalog)
        // An imported exercise, by its own name; one of the author's cards, by the name it was merged under.
        #expect(map.photos["air-bike"] == ["Air_Bike/0.jpg", "Air_Bike/1.jpg"])
        #expect(map.photos["back-squat"] == ["Barbell_Squat/0.jpg", "Barbell_Squat/1.jpg"])
        #expect(map.photos.count + map.missing.count == catalog.filter { $0.kind == .exercise }.count)
    }

    /// The bundled map is what the generator writes from today's catalog (SeedGenerator.writePhotos).
    @Test func bundledMapIsCurrent() throws {
        #expect(ExercisePhotos.bundled == (try ExercisePhotos.map(json: json, catalog: catalog)).photos)
    }

    /// TKL-793: an exercise with a demo clip ships its start and end photos in the app, so the how-to still shows
    /// them offline before the clip (or any photo) was ever loaded. Exercises without a clip ship none.
    @Test func demoExercisesShipTheirPhotos() throws {
        let withPhotos = ExerciseDemos.bundled.filter { !ExercisePhotos.urls($0).isEmpty }
        #expect(withPhotos.count >= 44)
        for slug in withPhotos {
            let local = ExercisePhotos.local(slug)
            #expect(local.count == ExercisePhotos.urls(slug).count, "\(slug)")
            for file in local {
                #expect(file.isFileURL, "\(slug)")
                #expect(UIImage(contentsOfFile: file.path()) != nil, "\(slug): \(file.lastPathComponent)")
            }
        }
        #expect(ExercisePhotos.local("air-bike").isEmpty)
        #expect(ExercisePhotos.local("not-an-exercise").isEmpty)
    }

    /// TKL-1251: every exercise the designer can program has a demo clip. The YouTube links are that set (one per
    /// programmable exercise, FIT-319), so a new programmable exercise without a clip fails here rather than falling
    /// back to photos on the how-to sheet.
    @Test func programExercisesHaveDemos() {
        #expect(ExerciseVideos.bundled.keys.filter { !ExerciseDemos.bundled.contains($0) }.isEmpty)
        #expect(programExercises.filter { !ExerciseDemos.bundled.contains($0) }.isEmpty)
    }

    /// FIT-319: every program exercise has a YouTube demo, and every link is a YouTube video of a catalog exercise.
    @Test func programExercisesHaveVideos() {
        #expect(programExercises.filter { ExerciseVideos.bundled[$0] == nil }.isEmpty)
        let slugs = Set(catalog.map(\.slug))
        for (slug, url) in ExerciseVideos.bundled {
            #expect(slugs.contains(slug), "\(slug)")
            #expect(url.host() == "www.youtube.com" && url.path() == "/watch" && url.query()?.hasPrefix("v=") == true, "\(url)")
        }
    }

    /// FIT-318: on the site, under /exercises/, by free-exercise-db's own paths; none for an exercise without photos.
    @Test func urlsOnTheSite() {
        let base = Backend.current.web.absoluteString
        #expect(ExercisePhotos.urls("back-squat").map(\.absoluteString) == ["\(base)/exercises/Barbell_Squat/0.jpg", "\(base)/exercises/Barbell_Squat/1.jpg"])
        #expect(ExercisePhotos.urls("dumbbell-romanian-deadlift").isEmpty)
    }

    /// FIT-348: every listed demo is a catalog exercise, on the site under /exercises/demos/; none for one not listed.
    @Test func demosOnTheSite() {
        let slugs = Set(catalog.map(\.slug))
        let base = Backend.current.web.absoluteString
        for slug in ExerciseDemos.bundled {
            #expect(slugs.contains(slug), "\(slug)")
            #expect(ExerciseDemos.url(slug)?.absoluteString == "\(base)/exercises/demos/\(slug).mp4")
        }
        #expect(ExerciseDemos.url("not-an-exercise") == nil)
    }

    /// Every program exercise has its two photos, except the author's own card free-exercise-db has no match for.
    @Test func programExercisesHavePhotos() {
        let missing = programExercises.filter { ExercisePhotos.bundled[$0]?.count != 2 }
        #expect(missing == ["dumbbell-romanian-deadlift"])
    }
}
