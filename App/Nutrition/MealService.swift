import Foundation
import SwiftData

@Model final class CompleteDay {
    @Attribute(.unique) var key: String
    init(_ key: String) { self.key = key }
}

struct ArchivedMeal: Codable {
    var id: UUID
    var date: Date
    var slot: MealSlot
    var confirmed: Bool
    var note: String
    var portions: [FoodPortion]
    var photo: Data?
}

@MainActor
struct MealService {
    let context: ModelContext
    let settings: AppSettings

    func save(_ draft: MealDraft, confirmed: Bool, corrections: [PortionCorrection] = []) throws {
        if let item = draft.portions.first(where: { !$0.storable }) {
            throw MealSaveError.invalidFood(item.name.isEmpty ? "未命名食物" : item.name)
        }
        guard !confirmed || draft.canConfirm else { throw MealSaveError.incomplete }
        if let original = draft.original, original.decodedPortions == nil { throw MealSaveError.unreadable }
        let bytes = try Meal.encode(draft.portions, photo: draft.photo)

        try commit { writer in
            let existing = try find(draft.original?.id ?? draft.id, in: writer)
            if draft.original != nil && existing == nil { throw MealSaveError.missing }
            let previous = existing?.decodedPortions
            if existing != nil && previous == nil { throw MealSaveError.unreadable }
            let oldDay = existing.flatMap { $0.confirmed ? MealAdviceContext.localDate($0.date) : nil }
            let newDay = confirmed ? MealAdviceContext.localDate(draft.date) : nil
            // Notes, photos, meal labels and time changes within a day don't change intake.
            if oldDay != newDay || previous != draft.portions {
                for key in Set([oldDay, newDay].compactMap({ $0 })) {
                    try Self.setMark(key, complete: false, in: writer)
                }
            }
            if let existing {
                existing.date = draft.date
                existing.slotRaw = draft.slot.rawValue
                existing.confirmed = confirmed
                existing.note = draft.note
                existing.encodedPortions = bytes
                existing.photo = draft.photo
            } else {
                writer.insert(Meal(id: draft.id, date: draft.date, slot: draft.slot, confirmed: confirmed,
                                    note: draft.note, portions: bytes, photo: draft.photo))
            }
        }
        if confirmed { settings.remember(corrections) }
    }

    func discardRecovery(_ draft: MealDraft) throws {
        guard draft.original == nil else { return }
        try commit { writer in
            guard let saved = try find(draft.id, in: writer), !saved.confirmed else { return }
            writer.delete(saved)
        }
    }

    func delete(_ meal: Meal) throws {
        try commit { writer in
            guard let saved = try find(meal.id, in: writer) else { return }
            if saved.confirmed {
                try Self.setMark(MealAdviceContext.localDate(saved.date), complete: false, in: writer)
            }
            writer.delete(saved)
        }
    }

    func mark(_ date: Date, complete: Bool) throws {
        try commit { try Self.setMark(MealAdviceContext.localDate(date), complete: complete, in: $0) }
    }

    func removePhoto(from meal: Meal) throws {
        try commit { writer in
            guard let saved = try find(meal.id, in: writer) else { throw MealSaveError.missing }
            if let portions = saved.decodedPortions {
                saved.encodedPortions = try Meal.encode(portions, photo: nil)
            }
            saved.photo = nil
        }
    }

    // The archive saves meals, marks, plans and sessions in a single write.
    static func stageImport(_ entries: [ArchivedMeal], completeDays: Set<String>, in context: ModelContext) throws -> Int {
        let current = try context.fetch(FetchDescriptor<Meal>())
        let existing = Set(current.map(\.id))
        let occupied = Set(current.filter(\.confirmed).map { MealAdviceContext.localDate($0.date) })
        var restoredDays = Set<String>()
        var count = 0
        for entry in entries where !existing.contains(entry.id) {
            let bytes = try Meal.encode(entry.portions, photo: entry.photo)
            context.insert(Meal(id: entry.id, date: entry.date, slot: entry.slot, confirmed: entry.confirmed,
                                note: entry.note, portions: bytes, photo: entry.photo))
            if entry.confirmed { restoredDays.insert(MealAdviceContext.localDate(entry.date)) }
            count += 1
        }
        for key in restoredDays {
            try setMark(key, complete: !occupied.contains(key) && completeDays.contains(key), in: context)
        }
        return count
    }

    private func find(_ id: UUID, in context: ModelContext) throws -> Meal? {
        var lookup = FetchDescriptor<Meal>(predicate: #Predicate { $0.id == id })
        lookup.fetchLimit = 1
        return try context.fetch(lookup).first
    }

    private static func setMark(_ key: String, complete: Bool, in context: ModelContext) throws {
        let query = FetchDescriptor<CompleteDay>(predicate: #Predicate { $0.key == key })
        if let mark = try context.fetch(query).first {
            if !complete { context.delete(mark) }
        } else if complete {
            context.insert(CompleteDay(key))
        }
    }

    // A failed SwiftData save can leave edited objects in the writer's cache
    // even after rollback. Keep the UI context and unrelated edits out of it.
    private func commit(_ change: (ModelContext) throws -> Void) throws {
        let writer = ModelContext(context.container)
        try change(writer)
        try writer.save()
        context.processPendingChanges()
    }
}
