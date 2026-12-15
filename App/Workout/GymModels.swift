import Foundation
import SwiftData

// A session stores its own prescription snapshot. Editing a plan never changes
// a previous session or the in-progress copy of that plan.
@Model
final class GymPlan {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var title: String
    private var dayData: Data

    init(_ program: GymProgram) {
        id = UUID()
        createdAt = Date()
        title = program.title
        dayData = GymStorage.encode(program.days)
    }

    var program: GymProgram {
        get { GymProgram(title: title, days: GymStorage.decode([GymDay].self, from: dayData) ?? []) }
        set {
            dayData = GymStorage.encode(newValue.days)
            title = newValue.title
        }
    }
}

private enum GymStorage {
    // Payloads are concrete Codable value types containing only plist primitives.
    static func encode<T: Codable>(_ value: [T]) -> Data {
        do { return try PropertyListEncoder().encode(StoredList(value)) }
        catch { preconditionFailure("Invalid workout storage payload: \(error)") }
    }

    static func decode<T: Codable>(_ type: [T].Type, from data: Data) -> [T]? {
        try? PropertyListDecoder().decode(StoredList<T>.self, from: data).items
    }
}

@Model
final class GymSession {
    @Attribute(.unique) var id: UUID
    var title: String
    var startedAt: Date
    var endedAt: Date?
    var durationSeconds: TimeInterval
    var healthKitUUID: UUID?
    var pausedAt: Date?
    var pausedSeconds: TimeInterval
    var restUntil: Date?
    var pausedRest: TimeInterval // Included in the local journal backup.
    private var blockData: Data

    init(title: String, day: GymDay, now: Date = Date()) {
        id = UUID()
        self.title = title
        startedAt = now
        durationSeconds = 0
        pausedSeconds = 0
        pausedRest = 0
        blockData = GymStorage.encode(day.moves.map(GymBlock.init))
    }

    var blocks: [GymBlock] {
        get { GymStorage.decode([GymBlock].self, from: blockData) ?? [] }
        set { blockData = GymStorage.encode(newValue) }
    }

    func elapsed(at now: Date) -> TimeInterval {
        if endedAt != nil { return durationSeconds }
        return max(0, (pausedAt ?? now).timeIntervalSince(startedAt) - pausedSeconds)
    }

    func pause(at now: Date = Date()) {
        guard pausedAt == nil, endedAt == nil else { return }
        pausedAt = now
        pausedRest = max(0, restUntil?.timeIntervalSince(now) ?? 0)
        restUntil = nil
    }

    func resume(at now: Date = Date()) {
        guard let pause = pausedAt, endedAt == nil else { return }
        pausedSeconds += max(0, now.timeIntervalSince(pause))
        pausedAt = nil
        restUntil = pausedRest > 0 ? now.addingTimeInterval(pausedRest) : nil
        pausedRest = 0
    }

    func finish(at now: Date = Date()) {
        guard endedAt == nil else { return }
        durationSeconds = elapsed(at: now)
        endedAt = now
        pausedAt = nil
        restUntil = nil
        pausedRest = 0
    }

    func setDraft(_ id: UUID, weight: String? = nil, reps: String? = nil) {
        guard endedAt == nil, pausedAt == nil else { return }
        var values = blocks
        guard let index = values.firstIndex(where: { $0.id == id }) else { return }
        if let weight { values[index].weightText = weight }
        if let reps { values[index].repText = reps }
        blocks = values
    }

    @discardableResult
    func record(_ id: UUID, now: Date = Date()) -> Bool {
        guard endedAt == nil, pausedAt == nil else { return false }
        var values = blocks
        guard let index = values.firstIndex(where: { $0.id == id }) else { return false }
        let block = values[index]
        guard let entry = block.pendingSet else { return false }
        values[index].entries.append(GymSet(weight: entry.weight, reps: entry.reps, time: now))
        blocks = values
        restUntil = block.goal.rest > 0 ? now.addingTimeInterval(TimeInterval(block.goal.rest)) : nil
        return true
    }

    func replace(_ id: UUID, with exerciseID: String) {
        var values = blocks
        guard endedAt == nil, pausedAt == nil, GymMove.byID[exerciseID] != nil,
              let index = values.firstIndex(where: { $0.id == id }) else { return }
        let previous = values[index]
        let completed = previous.entries.count
        guard exerciseID != previous.goal.exerciseID, completed < previous.goal.sets else { return }
        var goal = previous.goal
        goal.exerciseID = exerciseID
        goal.sets -= completed
        if completed == 0 {
            values[index] = GymBlock(goal)
        } else {
            goal.id = UUID()
            values[index].goal.sets = completed
            values.insert(GymBlock(goal), at: index + 1)
        }
        blocks = values
    }

    struct History {
        var date: Date
        var entries: [GymSet]
    }

    // Index by catalogue ID, independently of the editable plan or session title.
    static func previousSets(for exerciseIDs: Set<String>, before session: GymSession, in sessions: [GymSession]) -> [String: History] {
        var results: [String: History] = [:]
        let earlier = sessions.filter {
            $0.id != session.id && $0.endedAt != nil && $0.startedAt <= session.startedAt
        }.sorted { $0.startedAt > $1.startedAt }
        for workout in earlier {
            if results.count == exerciseIDs.count { break }
            let blocks = workout.blocks.filter {
                exerciseIDs.contains($0.goal.exerciseID) && results[$0.goal.exerciseID] == nil && !$0.entries.isEmpty
            }
            for (id, matching) in Dictionary(grouping: blocks, by: \.goal.exerciseID) {
                let entries = matching.flatMap(\.entries).sorted { $0.time < $1.time }
                results[id] = History(date: workout.startedAt, entries: entries)
            }
        }
        return results
    }
}
