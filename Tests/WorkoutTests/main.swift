import Foundation
import SwiftData

// Build as a standalone executable alongside GymCore.swift + GymModels.swift.
func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
}

func runTests() throws {
    let start = Date(timeIntervalSince1970: 1000)
    let squat = GymPrescription(exerciseID: "Barbell_Squat", sets: 3, reps: 8)
    let day = GymDay(name: "下肢", moves: [squat])
    let storeURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: storeURL, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: storeURL) }
    let config = ModelConfiguration(url: storeURL.appendingPathComponent("training.sqlite"))
    let id: UUID
    do {
        let store = try ModelContainer(for: GymSession.self, GymPlan.self, configurations: config)
        let context = ModelContext(store)
        let session = GymSession(title: "周一 · 下肢", day: day, now: start)
        id = session.id
        context.insert(session)
        let blockID = session.blocks[0].id
        session.setDraft(blockID, weight: "42.5", reps: "7")
        expect(session.record(blockID, now: start.addingTimeInterval(30)), "log a set")
        expect(session.restUntil == start.addingTimeInterval(120), "absolute rest deadline")
        session.replace(blockID, with: "Bodyweight_Squat")
        expect(session.blocks.count == 2, "split remaining sets into replacement")
        expect(session.blocks[0].entries.first?.weight == 42.5, "logged weight remains on original movement")
        expect(session.blocks[1].goal.sets == 2, "only remaining sets transferred")
        session.setDraft(session.blocks[1].id, weight: "2.5", reps: "9")
        session.pause(at: start.addingTimeInterval(50))
        try context.save()
    }
    do {
        let store = try ModelContainer(for: GymSession.self, GymPlan.self, configurations: config)
        let context = ModelContext(store)
        let session = try context.fetch(FetchDescriptor<GymSession>())[0]
        expect(session.id == id && session.pausedAt != nil, "recover in-progress session after relaunch")
        expect(session.elapsed(at: start.addingTimeInterval(500)) == 50, "paused duration excludes time away")
        session.resume(at: start.addingTimeInterval(500))
        expect(session.restUntil == start.addingTimeInterval(570), "restore remaining rest after an explicit pause")
        expect(session.blocks[1].weightText == "2.5" && session.blocks[1].repText == "9", "recover unlogged draft values")
        let next = session.blocks[1].id
        session.setDraft(next, weight: "nan", reps: "-1")
        expect(!session.record(next), "reject invalid input without recording a set")
        session.setDraft(next, weight: "0", reps: "12")
        expect(session.record(next, now: start.addingTimeInterval(510)), "log bodyweight set")
        session.finish(at: start.addingTimeInterval(540))
        expect(session.durationSeconds == 90, "finished active duration")
        let another = GymSession(title: "另一计划", day: day)
        let recent = GymSession(title: "新训练", day: day, now: start.addingTimeInterval(600))
        let recentID = recent.blocks[0].id
        recent.setDraft(recentID, weight: "45,5", reps: "8")
        expect(recent.record(recentID), "decimal comma weight")
        recent.finish()
        let history = GymSession.previousSets(for: ["Barbell_Squat", "Bodyweight_Squat", "Crunches"],
                                             before: another, in: [another, session, recent])
        expect(history["Barbell_Squat"]?.entries.map(\.weight) == [45.5], "most recent matching sets across plans")
        expect(history["Bodyweight_Squat"]?.entries.map(\.reps) == [12], "older session fills absent movement")
        expect(history["Crunches"] == nil, "no imaginary history")
    }
    let valid = #"{"title":"全身","days":[{"name":"A","moves":[{"exerciseID":"Pushups","sets":3,"reps":8,"rest":75}]}]}"#
    let menu = Set(["Pushups"])
    expect(GymProgram.starter.valid, "offline fallback is executable")
    expect(Set(GymMove.all.map(\.id)).count == GymMove.all.count, "catalog IDs remain unique")
    let result = try GymPlanner.decode(valid, allowed: menu, frequency: 1)
    expect(result.days[0].moves[0].rest == 75, "valid AI plan")
    expect((try? GymPlanner.decode(valid, allowed: ["Crunches"], frequency: 1)) == nil, "reject unavailable equipment or unknown id")
    expect((try? GymPlanner.decode(valid, allowed: menu, frequency: 2)) == nil, "enforce requested frequency")
    print("Workout tests passed")
}
try runTests()
