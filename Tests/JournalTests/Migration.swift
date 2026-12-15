import Foundation
import SwiftData

// Independent copy of the unversioned build 5 store. Keep this fixture frozen
// even when production entities change, including their storage attributes.
private enum Build5 {
    @Model final class Meal {
        @Attribute(.unique) var id: UUID
        var date: Date
        var slotRaw: String
        var confirmed: Bool
        var note: String
        var encodedPortions: Data
        @Attribute(.externalStorage) var photo: Data?

        init(date: Date, confirmed: Bool, portions: Data) {
            id = UUID()
            self.date = date
            slotRaw = "午餐"
            self.confirmed = confirmed
            note = "旧日记"
            encodedPortions = portions
            photo = Data([0xff, 0xd8, 0xff]) + Data(repeating: 1, count: 1_200_000)
        }
    }

    @Model final class GymPlan {
        @Attribute(.unique) var id: UUID
        var createdAt: Date
        var title: String
        private var dayData: Data
        init(days: Data) {
            id = UUID()
            createdAt = Date()
            title = "旧计划"
            dayData = days
        }
    }

    @Model final class GymSession {
        @Attribute(.unique) var id: UUID
        var title: String
        var startedAt: Date
        var endedAt: Date?
        var durationSeconds: TimeInterval
        var healthKitUUID: UUID?
        var pausedAt: Date?
        var pausedSeconds: TimeInterval
        var restUntil: Date?
        var pausedRest: TimeInterval
        private var blockData: Data
        init(blocks: Data, link: UUID) {
            id = UUID()
            title = "旧训练"
            startedAt = Date()
            durationSeconds = 0
            healthKitUUID = link
            pausedAt = Date().addingTimeInterval(80)
            pausedSeconds = 10
            pausedRest = 40
            blockData = blocks
        }
    }

    static func seed(_ url: URL, date: Date, link: UUID) throws -> UUID {
        let container = try ModelContainer(for: Meal.self, GymPlan.self, GymSession.self,
                                           configurations: ModelConfiguration(url: url))
        let context = ModelContext(container)
        let raw = #"[{"id":"9348F170-FEC6-4100-8E31-EAE299394062","name":"大米","amount":150,"basis":"每 100 克","values":{"energyKcal":130,"protein":2.69,"carbs":28.2,"fat":0.28},"source":"USDA 食材库","sourceID":168878,"uncertainty":"","basisVerified":true}]"#
        let meal = Meal(date: date, confirmed: true, portions: Data(raw.utf8))
        context.insert(meal)
        context.insert(Meal(date: date, confirmed: false, portions: Data("[]".utf8)))
        let day = GymDay(name: "训练日", moves: [GymPrescription(exerciseID: "Pushups")])
        let encoder = PropertyListEncoder()
        context.insert(GymPlan(days: try encoder.encode([day])))
        var block = GymBlock(day.moves[0])
        block.entries = [GymSet(weight: 0, reps: 9, time: date)]
        block.repText = "12"
        context.insert(GymSession(blocks: try encoder.encode([block]), link: link))
        try context.save()
        return meal.id
    }
}

@MainActor func checkStoreMigration() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("default.store")
    let suite = "Upgrade-" + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let date = Date()
    let key = MealAdviceContext.localDate(date)
    prefs.set([key, key], forKey: "completeDays")
    let link = UUID()
    let mealID = try Build5.seed(url, date: date, link: link)
    do {
        let container = try JournalStore.open(configuration: ModelConfiguration(url: url), defaults: prefs)
        let context = ModelContext(container)
        let meals = try context.fetch(FetchDescriptor<Meal>())
        precondition(meals.count == 2 && meals.contains { !$0.confirmed && $0.portions.isEmpty })
        let meal = meals.first { $0.id == mealID }!
        precondition(meal.confirmed && meal.note == "旧日记" && meal.photo?.count == 1_200_003)
        precondition(meal.portions.first?.total.energyKcal == 195)
        let plan = try context.fetch(FetchDescriptor<GymPlan>())[0]
        precondition(plan.program.days.first?.moves.first?.exerciseID == "Pushups")
        let session = try context.fetch(FetchDescriptor<GymSession>())[0]
        precondition(session.healthKitUUID == link && session.pausedRest == 40 && session.pausedAt != nil)
        precondition(session.blocks.first?.entries.first?.reps == 9 && session.blocks.first?.repText == "12")
        let keys = try context.fetch(FetchDescriptor<CompleteDay>()).map(\.key)
        precondition(keys == [key])
        precondition(prefs.object(forKey: "completeDays") == nil, "Legacy marks were not transferred to the journal")
    }
    do {
        let readOnly = ModelConfiguration(url: url, allowsSave: false)
        let container = try JournalStore.open(configuration: readOnly, defaults: prefs)
        let db = container.mainContext
        let settings = AppSettings(defaults: prefs)
        let service = MealService(context: db, settings: settings)
        let meal = try db.fetch(FetchDescriptor<Meal>()).first { $0.id == mealID }!
        var edit = MealDraft(meal: meal)
        edit.note = "不应保存"
        let change = PortionCorrection(name: "大米", basis: .per100g, amount: 100)
        print("Testing three rejected writes to a read-only test store (expected Cocoa error 513).")
        do {
            try service.save(edit, confirmed: true, corrections: [change])
            preconditionFailure("Read-only storage accepted an edit")
        } catch {
            precondition((error as NSError).code == NSFileWriteNoPermissionError)
            let keys = try db.fetch(FetchDescriptor<CompleteDay>()).map(\.key)
            precondition(!db.hasChanges && meal.note == "旧日记" && keys == [key],
                         "changes=\(db.hasChanges), note=\(meal.note), marks=\(keys), \(error)")
            precondition(settings.corrections.isEmpty)
        }
        do {
            try service.removePhoto(from: meal)
            preconditionFailure("Read-only storage accepted photo removal")
        } catch {
            precondition((error as NSError).code == NSFileWriteNoPermissionError)
            precondition(meal.photo?.count == 1_200_003, "Failed photo removal changed the visible meal")
        }
        let favorites = FavoriteFoods(defaults: prefs)
        var backup = try JournalArchive(context: db, settings: settings, favorites: favorites, photos: false)
        for i in backup.meals.indices { backup.meals[i].id = UUID() }
        do {
            _ = try backup.restore(into: db, settings: settings, favorites: favorites, restoreProfile: false)
            preconditionFailure("Read-only storage accepted an import")
        } catch {
            precondition((error as NSError).code == NSFileWriteNoPermissionError)
            let keys = try db.fetch(FetchDescriptor<CompleteDay>()).map(\.key)
            let meals = try db.fetch(FetchDescriptor<Meal>())
            precondition(keys == [key] && meals.count == 2, "Failed import changed the visible journal")
        }
    }
    do {
        let container = try JournalStore.open(configuration: ModelConfiguration(url: url), defaults: prefs)
        let service = MealService(context: container.mainContext, settings: AppSettings(defaults: prefs))
        let meal = try container.mainContext.fetch(FetchDescriptor<Meal>()).first { $0.id == mealID }!
        try service.removePhoto(from: meal)
        let keys = try container.mainContext.fetch(FetchDescriptor<CompleteDay>()).map(\.key)
        precondition(keys == [key])
        try service.mark(date, complete: false)
    }
    let reopened = try JournalStore.open(configuration: ModelConfiguration(url: url), defaults: prefs)
    let count = try reopened.mainContext.fetchCount(FetchDescriptor<CompleteDay>())
    precondition(count == 0, "Removed marks must not be re-imported on subsequent launches")
    let saved = try reopened.mainContext.fetch(FetchDescriptor<Meal>()).first { $0.id == mealID }!
    precondition(saved.photo == nil && saved.portions.first?.total.energyKcal == 195 && saved.confirmed)
    print("Build 5 disk migration, photo, draft, training, legacy marks and repeat launch passed")
}

// V1 envelopes and legacy arrays must both survive schema migration. A
// future payload must not be read as today's list or silently overwritten.
private struct FixtureList<T: Encodable>: Encodable {
    let version: Int
    let items: [T]
}

@MainActor func checkPayloadVersions() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let suite = "Versions-" + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let config = ModelConfiguration(url: dir.appendingPathComponent("default.store"))
    let rice = FoodLibrary.foods[0].portion(amount: 100)
    let encoder = JSONEncoder()
    let plist = PropertyListEncoder()
    let day = GymDay(name: "A", moves: [GymPrescription(exerciseID: "Pushups")])
    let block = GymBlock(day.moves[0])
    do {
        let legacy = try ModelContainer(for: Build5.Meal.self, Build5.GymPlan.self, Build5.GymSession.self,
                                        configurations: config)
        let db = ModelContext(legacy)
        for version in [1, 99] {
            let portions = try encoder.encode(FixtureList(version: version, items: [rice]))
            db.insert(Build5.Meal(date: Date(), confirmed: true, portions: portions))
            let days = try plist.encode(FixtureList(version: version, items: [day]))
            db.insert(Build5.GymPlan(days: days))
            let blocks = try plist.encode(FixtureList(version: version, items: [block]))
            db.insert(Build5.GymSession(blocks: blocks, link: UUID()))
        }
        try db.save()
    }
    let container = try JournalStore.open(configuration: config, defaults: prefs)
    let db = container.mainContext
    let meals = try db.fetch(FetchDescriptor<Meal>())
    precondition(MealLog(meals).totals.energy == 130, "Only supported meal formats should count")
    let plans = try db.fetch(FetchDescriptor<GymPlan>())
    let sessions = try db.fetch(FetchDescriptor<GymSession>())
    precondition(plans.flatMap { $0.program.days } == [day])
    precondition(sessions.flatMap(\.blocks) == [block])
    let unknown = meals.first { $0.decodedPortions == nil }!
    let bytes = unknown.encodedPortions
    let settings = AppSettings(defaults: prefs)
    do {
        try MealService(context: db, settings: settings).save(MealDraft(meal: unknown), confirmed: false)
        preconditionFailure("Future meal was overwritten")
    } catch MealSaveError.unreadable {}
    precondition(unknown.encodedPortions == bytes)
    do {
        _ = try JournalArchive(context: db, settings: settings, favorites: FavoriteFoods(defaults: prefs), photos: false)
        preconditionFailure("Backup silently dropped unknown data")
    } catch ArchiveIssue.unreadable {}
    print("Versioned JSON and property lists, unsupported versions and backup protection passed")
}
