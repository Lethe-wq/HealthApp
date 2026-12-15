import Foundation
import SwiftData

enum ArchiveIssue: LocalizedError {
    case invalid, version, oversized, unreadable
    var errorDescription: String? {
        switch self {
        case .invalid: "备份内容不完整、格式错误或存在重复编号。未执行恢复。"
        case .version: "暂不支持这个备份版本，请检查 App 版本。"
        case .oversized: "文件超过 100 MB。请尝试不含餐照的备份。"
        case .unreadable: "存在无法解码的原始记录，已中止以避免不完整备份。"
        }
    }
}

struct JournalArchive: Codable {
    struct Entry: Codable {
        var id: UUID
        var date: Date
        var slot: MealSlot
        var confirmed: Bool
        var note: String
        var portions: [FoodPortion]
        var photo: Data?
    }
    struct Plan: Codable {
        let id: UUID
        let created: Date
        let program: GymProgram
    }
    struct Session: Codable {
        let id: UUID
        let title: String
        let start: Date
        let end: Date?
        let seconds: Double
        let link: UUID?
        let pause: Date?
        let pauseSeconds: Double
        let rest: Date?
        let remaining: Double
        let blocks: [GymBlock]
    }
    static let byteLimit = 100 * 1024 * 1024
    var version = 1
    var created = Date()
    let profile: PersonalGoals
    let model: String
    let bookmarks: FavoriteFoods.Saved
    let completeDays: Set<String>
    var meals: [Entry]
    let plans: [Plan]
    let sessions: [Session]

    @MainActor init(context: ModelContext, settings: AppSettings, favorites: FavoriteFoods, photos: Bool) throws {
        profile = settings.profile
        model = settings.model
        bookmarks = favorites.saved
        completeDays = settings.completeDays
        let records = try context.fetch(FetchDescriptor<Meal>(sortBy: [SortDescriptor(\.date)]))
        var budget = Self.byteLimit * 3 / 4
        meals = try records.map { meal in
            guard let portions = meal.decodedPortions else { throw ArchiveIssue.unreadable }
            let image = photos ? meal.photo : nil
            budget -= image?.count ?? 0
            guard budget >= 0 else { throw ArchiveIssue.oversized }
            return Entry(id: meal.id, date: meal.date, slot: meal.slot, confirmed: meal.confirmed,
                         note: meal.note, portions: portions, photo: image)
        }
        plans = try context.fetch(FetchDescriptor<GymPlan>()).map {
            guard !$0.program.days.isEmpty else { throw ArchiveIssue.unreadable }
            return Plan(id: $0.id, created: $0.createdAt, program: $0.program)
        }
        sessions = try context.fetch(FetchDescriptor<GymSession>()).map {
            guard !$0.blocks.isEmpty else { throw ArchiveIssue.unreadable }
            return Session(id: $0.id, title: $0.title, start: $0.startedAt, end: $0.endedAt, seconds: $0.durationSeconds,
                           link: $0.healthKitUUID, pause: $0.pausedAt, pauseSeconds: $0.pausedSeconds,
                           rest: $0.restUntil, remaining: $0.pausedRest, blocks: $0.blocks)
        }
    }

    func encoded() throws -> Data {
        try validate()
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.byteLimit else { throw ArchiveIssue.oversized }
        return data
    }

    static func read(_ data: Data) throws -> Self {
        guard data.count <= byteLimit else { throw ArchiveIssue.oversized }
        struct Header: Decodable { let version: Int }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else { throw ArchiveIssue.invalid }
        guard header.version == 1 else { throw ArchiveIssue.version }
        guard let result = try? decoder.decode(Self.self, from: data) else { throw ArchiveIssue.invalid }
        try result.validate()
        return result
    }

    func validate() throws {
        func unique(_ ids: [UUID]) -> Bool { Set(ids).count == ids.count }
        func dateOK(_ date: Date) -> Bool { abs(date.timeIntervalSince1970) < 100_000_000_000 }
        func validFood(_ item: FoodPortion) -> Bool {
            let numbers = [item.amount, item.amountLow, item.amountHigh, item.values.energyKcal,
                           item.values.protein, item.values.carbs, item.values.fat]
            return numbers.compactMap { $0 }.allSatisfy { (0...10_000_000).contains($0) }
        }
        guard version == 1, dateOK(created), unique(meals.map(\.id)), unique(plans.map(\.id)),
              unique(sessions.map(\.id)), unique(bookmarks.personal.map(\.id)),
              (0...10000).contains(profile.calories), (0...1000).contains(profile.protein),
              !profile.confirmed || (profile.calories >= 1 && profile.protein >= 1),
              profile.customMacros.map({ profile.confirmed && $0.valid }) ?? true,
              profile.targetWeight.map({ (30...300).contains($0) }) ?? true,
              bookmarks.personal.allSatisfy({ validFood($0) && $0.canConfirm && $0.catalogID == nil }),
              sessions.filter({ $0.end == nil }).count <= 1 else { throw ArchiveIssue.invalid }

        for meal in meals {
            guard dateOK(meal.date), unique(meal.portions.map(\.id)), meal.portions.allSatisfy(validFood),
                  !meal.confirmed || (!meal.portions.isEmpty && meal.portions.allSatisfy(\.canConfirm)),
                  meal.photo.map({ $0.starts(with: [0xff,0xd8,0xff]) }) ?? true else { throw ArchiveIssue.invalid }
        }
        for plan in plans {
            guard dateOK(plan.created), plan.program.valid, unique(plan.program.days.map(\.id)),
                  plan.program.days.allSatisfy({ unique($0.moves.map(\.id)) }) else { throw ArchiveIssue.invalid }
        }
        for session in sessions {
            guard [session.start, session.end, session.pause, session.rest].compactMap({ $0 }).allSatisfy(dateOK),
                  [session.seconds,session.pauseSeconds,session.remaining].allSatisfy({ (0...100_000_000).contains($0) }),
                  !session.blocks.isEmpty, unique(session.blocks.map(\.id)) else { throw ArchiveIssue.invalid }
            for b in session.blocks {
                guard GymMove.byID[b.goal.exerciseID] != nil, (1...12).contains(b.goal.sets),
                      (1...100).contains(b.goal.reps), (0...600).contains(b.goal.rest),
                      b.entries.count <= b.goal.sets, unique(b.entries.map(\.id)),
                      b.entries.allSatisfy({ (0...2000).contains($0.weight) && (1...1000).contains($0.reps) && dateOK($0.time) })
                else { throw ArchiveIssue.invalid }
            }
        }
    }

    @MainActor func restore(into context: ModelContext, settings: AppSettings, favorites: FavoriteFoods,
                            restoreProfile: Bool) throws -> Int {
        try validate()
        // Commit any unrelated edits first. All inserts below use one save.
        if context.hasChanges { try context.save() }
        let current = try context.fetch(FetchDescriptor<Meal>())
        let existing = Set(current.map(\.id))
        let planIDs = Set(try context.fetch(FetchDescriptor<GymPlan>()).map(\.id))
        let previous = try context.fetch(FetchDescriptor<GymSession>())
        let sessionIDs = Set(previous.map(\.id))
        let active = previous.contains { $0.endedAt == nil }
        var links = Set(previous.compactMap(\.healthKitUUID))
        let occupied = Set(current.filter(\.confirmed).map { MealAdviceContext.localDate($0.date) })
        var restoredDays: [String: Date] = [:]
        var count = 0
        do {
            for entry in meals where !existing.contains(entry.id) {
                let bytes = try JSONEncoder().encode(entry.portions)
                context.insert(Meal(id: entry.id, date: entry.date, slot: entry.slot, confirmed: entry.confirmed,
                                    note: entry.note, portions: bytes, photo: entry.photo))
                if entry.confirmed { restoredDays[MealAdviceContext.localDate(entry.date)] = entry.date }
                count += 1
            }
            for entry in plans where !planIDs.contains(entry.id) {
                let plan = GymPlan(entry.program)
                plan.id = entry.id
                plan.createdAt = entry.created
                context.insert(plan)
                count += 1
            }
            for e in sessions where !sessionIDs.contains(e.id) && !(active && e.end == nil) {
                let session = GymSession(title: e.title, day: GymDay(name: e.title, moves: []), now: e.start)
                session.id = e.id
                session.blocks = e.blocks
                session.endedAt = e.end
                session.durationSeconds = e.seconds
                session.pausedAt = e.pause
                session.pausedSeconds = e.pauseSeconds
                session.pausedRest = e.remaining
                session.restUntil = e.rest
                if let link = e.link, links.insert(link).inserted { session.healthKitUUID = link }
                context.insert(session)
                count += 1
            }
            try context.save()
        } catch { context.rollback(); throw error }

        for (key, day) in restoredDays {
            settings.mark(day, complete: !occupied.contains(key) && completeDays.contains(key))
        }
        favorites.merge(bookmarks)
        if restoreProfile {
            try settings.save(profile)
            if AIWire.models.contains(model) { settings.model = model }
        }
        return count
    }

    func csv() -> Data {
        var lines = ["日期,时间,餐别,食物,数量,单位,千卡,蛋白质g,碳水g,脂肪g,来源,完整日"]
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        func quote(_ value: String) -> String {
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let safe = text.first.map { "=+-@".contains($0) } == true ? "'" + text : text
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        for meal in meals where meal.confirmed && meal.portions.allSatisfy(\.canConfirm) {
            let day = MealAdviceContext.localDate(meal.date)
            for item in meal.portions {
                let n = item.total
                let fields = [day,time.string(from: meal.date),meal.slot.rawValue,item.name,String(item.amount),
                              item.basis.unit,String(n.energyKcal ?? 0),String(n.protein ?? 0),String(n.carbs ?? 0),
                              String(n.fat ?? 0),item.source.rawValue,completeDays.contains(day) ? "是" : "否"]
                lines.append(fields.map(quote).joined(separator: ","))
            }
        }
        return Data(("\u{FEFF}" + lines.joined(separator: "\r\n")).utf8)
    }
}
