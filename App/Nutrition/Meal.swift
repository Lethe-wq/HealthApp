import Foundation
import SwiftData

enum MealSlot: String, CaseIterable, Codable {
    case breakfast = "早餐", lunch = "午餐", dinner = "晚餐", snack = "加餐"
    var symbol: String {
        switch self { case .breakfast: "sunrise"; case .lunch: "sun.max"; case .dinner: "moon.stars"; case .snack: "cup.and.saucer" }
    }
    static func at(_ date: Date) -> MealSlot {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<11: .breakfast
        case 11..<15: .lunch
        case 17..<22: .dinner
        default: .snack
        }
    }
}

@Model final class Meal {
    @Attribute(.unique) var id: UUID
    var date: Date
    var slotRaw: String
    var confirmed: Bool
    var note: String
    var encodedPortions: Data
    @Attribute(.externalStorage) var photo: Data?

    init(id: UUID = UUID(), date: Date, slot: MealSlot, confirmed: Bool, note: String, portions: Data, photo: Data?) {
        self.id = id
        self.date = date
        self.slotRaw = slot.rawValue
        self.confirmed = confirmed
        self.note = note
        self.encodedPortions = portions
        self.photo = photo
    }

    var slot: MealSlot { MealSlot(rawValue: slotRaw) ?? .snack }
    // Optional metadata in the existing V1 list. Older records keep their original bytes.
    private struct Contents: Encodable {
        let version = 1
        let items: [FoodPortion]
        let photoBytes: Int
    }
    static func encode(_ portions: [FoodPortion], photo: Data?) throws -> Data {
        try JSONEncoder().encode(Contents(items: portions, photoBytes: photo?.count ?? 0))
    }

    var storedPhotoSize: Int {
        struct Header: Decodable { let version: Int; let photoBytes: Int }
        if let header = try? JSONDecoder().decode(Header.self, from: encodedPortions),
           header.version == 1, header.photoBytes >= 0 {
            return header.photoBytes
        }
        return photo?.count ?? 0
    }

    var decodedPortions: [FoodPortion]? {
        try? JSONDecoder().decode(StoredList<FoodPortion>.self, from: encodedPortions).items
    }
    var portions: [FoodPortion] { decodedPortions ?? [] }

    static func records(from start: Date, until end: Date) -> FetchDescriptor<Meal> {
        FetchDescriptor(predicate: #Predicate { $0.date >= start && $0.date < end },
                        sortBy: [SortDescriptor(\.date)])
    }
}

struct MealDraft: Identifiable {
    enum Start { case manual, photo, library, text, label }
    let id = UUID()
    var start = Start.manual
    var original: Meal?
    var date: Date
    var slot: MealSlot
    var note: String
    var portions: [FoodPortion]
    var photo: Data?

    init(day: Date, start: Start = .manual) {
        self.start = start
        let calendar = Calendar.current
        let now = Date()
        let time = calendar.dateComponents([.hour, .minute], from: now)
        date = calendar.date(bySettingHour: time.hour ?? 12, minute: time.minute ?? 0, second: 0, of: day) ?? day
        slot = .at(date)
        note = ""
        portions = []
    }

    init(meal: Meal, copyTo day: Date? = nil) {
        original = day == nil ? meal : nil
        let calendar = Calendar.current
        let time = calendar.dateComponents([.hour, .minute], from: meal.date)
        date = day.map { calendar.date(bySettingHour: time.hour ?? 12, minute: time.minute ?? 0, second: 0, of: $0) ?? $0 } ?? meal.date
        slot = meal.slot
        note = day == nil ? meal.note : ""
        portions = meal.portions
        photo = day == nil ? meal.photo : nil
    }

    mutating func scale(by factor: Double) {
        guard factor.isFinite, factor > 0 else { return }
        for index in portions.indices {
            let amount = portions[index].amount * factor
            portions[index].setAmount(amount)
        }
    }

    var canConfirm: Bool { !portions.isEmpty && portions.allSatisfy(\.canConfirm) }
    var hasContent: Bool { !portions.isEmpty || photo != nil || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func hasChanges(from initial: MealDraft) -> Bool {
        date != initial.date || slot != initial.slot || note != initial.note ||
            photo != initial.photo || portions != initial.portions
    }

    mutating func addFoods(_ items: [FoodPortion]) {
        for item in items {
            // Combine identical menu choices across visits. Keep edited and estimated portions separate.
            if let id = item.catalogID, !item.hasRange, let index = portions.firstIndex(where: {
                $0.catalogID == id && !$0.hasRange && $0.name == item.name && $0.basis == item.basis && $0.values == item.values
            }) {
                let amount = portions[index].amount + item.amount
                portions[index].setAmount(amount)
            } else {
                portions.append(item)
            }
        }
    }
}

enum MealSaveError: LocalizedError {
    case incomplete, unreadable, missing, invalidFood(String)
    var errorDescription: String? {
        switch self {
        case .invalidFood(let name): "「\(name)」的份量或营养数值超出范围，请核对后保存。"
        case .incomplete: "请补全食物、份量和营养值，并核对包装标签。"
        case .missing: "原餐食已不存在，请返回日记重新查看。"
        case .unreadable: "无法读取原餐食，已保留原始记录。"
        }
    }
}

struct MealTotals {
    var energy = 0.0
    var protein = 0.0
    var carbs = 0.0
    var fat = 0.0
    var low = 0.0
    var high = 0.0
    var hasRange = false
    init(_ portions: [FoodPortion]) {
        for item in portions where item.canConfirm {
            let n = item.total
            energy += n.energyKcal ?? 0
            protein += n.protein ?? 0
            carbs += n.carbs ?? 0
            fat += n.fat ?? 0
            let interval = item.energyInterval
            low += interval.lowerBound
            high += interval.upperBound
            hasRange = hasRange || item.hasRange
        }
    }

    mutating func add(_ other: MealTotals) {
        energy += other.energy
        protein += other.protein
        carbs += other.carbs
        fat += other.fat
        low += other.low
        high += other.high
        hasRange = hasRange || other.hasRange
    }

    static func on(_ day: Date, meals: [Meal], calendar: Calendar = .current) -> MealTotals {
        MealLog(meals.filter { calendar.isDate($0.date, inSameDayAs: day) }).totals
    }

    static func byDay(_ meals: [Meal], calendar: Calendar = .current) -> [Date: MealTotals] {
        var days: [Date: MealTotals] = [:]
        for meal in meals where meal.confirmed {
            guard let items = meal.decodedPortions, !items.isEmpty, items.allSatisfy(\.canConfirm) else { continue }
            let day = calendar.startOfDay(for: meal.date)
            days[day, default: MealTotals([])].add(MealTotals(items))
        }
        return days
    }
}

// Decode once for the visible day. The summary, rows and advice all use the same snapshot.
struct MealLog {
    struct Entry: Identifiable {
        let meal: Meal
        let readable: Bool
        let portions: [FoodPortion]
        let totals: MealTotals
        var id: UUID { meal.id }
        var counted: Bool { meal.confirmed && !portions.isEmpty && portions.allSatisfy(\.canConfirm) }
        var description: String {
            guard readable else { return "无法读取食物，已保留原始记录" }
            let names = portions.map(\.name).filter { !$0.isEmpty }
            return names.isEmpty ? "待补充食物" : names.joined(separator: "、")
        }

        init(_ meal: Meal) {
            self.meal = meal
            let items = meal.decodedPortions
            readable = items != nil
            portions = items ?? []
            totals = MealTotals(portions)
        }
    }

    let entries: [Entry]
    let confirmed: [Entry]
    let totals: MealTotals
    let missing: [String]

    func overdue(on day: Date, now: Date, calendar: Calendar = .current) -> [String] {
        switch calendar.compare(day, to: now, toGranularity: .day) {
        case .orderedAscending: return missing
        case .orderedDescending: return []
        case .orderedSame:
            let hour = calendar.component(.hour, from: now)
            let cutoffs: [(MealSlot, Int)] = [(.breakfast, 11), (.lunch, 15), (.dinner, 21)]
            return cutoffs.compactMap { slot, cutoff in
                hour >= cutoff && missing.contains(slot.rawValue) ? slot.rawValue : nil
            }
        }
    }

    init(_ meals: [Meal]) {
        entries = meals.map(Entry.init)
        confirmed = entries.filter(\.counted)
        totals = confirmed.reduce(into: MealTotals([])) { $0.add($1.totals) }
        let slots = Set(confirmed.map { $0.meal.slot })
        missing = [MealSlot.breakfast, .lunch, .dinner].filter { !slots.contains($0) }.map(\.rawValue)
    }
}
