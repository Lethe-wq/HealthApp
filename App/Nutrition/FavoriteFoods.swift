import Foundation
import Observation

struct MealTemplate: Identifiable, Codable {
    let id: UUID
    let name: String
    let slot: MealSlot
    let portions: [FoodPortion]

    init(name: String, slot: MealSlot, portions: [FoodPortion]) {
        id = UUID()
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.slot = slot
        self.portions = portions.map { item in
            var clean = item
            clean.labelText = nil
            return clean
        }
    }

    var valid: Bool {
        (1...40).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count)
            && !portions.isEmpty && portions.allSatisfy { $0.canConfirm && $0.labelText == nil }
            && Set(portions.map(\.id)).count == portions.count
    }

    func draft(on date: Date) -> MealDraft {
        var draft = MealDraft(day: date)
        draft.slot = slot
        draft.portions = portions
        return draft
    }
}

@Observable @MainActor
final class FavoriteFoods {
    struct Saved: Codable {
        var catalogIDs: Set<String> = []
        var personal: [FoodPortion] = []
        var templates: [MealTemplate]?
    }

    private let defaults: UserDefaults
    private static let key = "favoriteFoods"
    private(set) var saved: Saved

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    var personal: [CatalogFood] { saved.personal.map { CatalogFood(.personal, $0) } }

    var templates: [MealTemplate] { saved.templates ?? [] }

    func saveTemplate(_ meal: MealTemplate) -> Bool {
        guard meal.valid, !templates.contains(where: { $0.name == meal.name }) else { return false }
        var next = saved
        next.templates = [meal] + templates
        return persist(next)
    }

    func removeTemplate(_ id: UUID) {
        var next = saved
        next.templates = templates.filter { $0.id != id }
        _ = persist(next)
    }

    // Only offer an unambiguous matching basis. Keep the estimate's identity and quantity.
    func personalMatch(for item: FoodPortion) -> FoodPortion? {
        let key = PortionCorrection.key(item.name, item.basis)
        let matches = saved.personal.filter { PortionCorrection.key($0.name, $0.basis) == key && $0.canConfirm }
        guard let first = matches.first, matches.allSatisfy({ $0.values == first.values }),
              item.values != first.values else { return nil }
        var result = item
        result.values = first.values
        result.source = first.source
        result.sourceID = first.sourceID
        result.catalogID = nil
        result.labelText = nil
        result.basisVerified = first.basisVerified
        return result.canConfirm ? result : nil
    }

    func savePersonal(_ item: FoodPortion) -> CatalogFood? {
        guard item.catalogID == nil, item.canConfirm else { return nil }
        if let index = customIndex(item) { return CatalogFood(.personal, saved.personal[index]) }
        var updated = saved
        let copy = template(item, id: UUID())
        updated.personal.insert(copy, at: 0)
        return persist(updated) ? CatalogFood(.personal, copy) : nil
    }

    func updatePersonal(_ item: FoodPortion) -> CatalogFood? {
        guard item.canConfirm, item.catalogID == nil,
              let index = saved.personal.firstIndex(where: { $0.id == item.id }) else { return nil }
        if let match = customIndex(item), match != index { return nil }
        var updated = saved
        let copy = template(item, id: item.id)
        updated.personal[index] = copy
        return persist(updated) ? CatalogFood(.personal, copy) : nil
    }

    private func template(_ item: FoodPortion, id: UUID) -> FoodPortion {
        var copy = item
        copy.id = id
        copy.labelText = nil
        copy.uncertainty = ""
        return copy
    }

    private func customIndex(_ item: FoodPortion) -> Int? {
        saved.personal.firstIndex {
            $0.name == item.name && $0.amount == item.amount && $0.basis == item.basis && $0.values == item.values
        }
    }

    func contains(_ item: FoodPortion) -> Bool {
        if let id = item.catalogID { return saved.catalogIDs.contains(id) }
        return customIndex(item) != nil
    }

    func toggle(_ item: FoodPortion) {
        guard item.canConfirm else { return }
        var updated = saved
        if let id = item.catalogID {
            if !updated.catalogIDs.insert(id).inserted { updated.catalogIDs.remove(id) }
        } else if let index = customIndex(item) {
            updated.personal.remove(at: index)
        } else {
            _ = savePersonal(item)
            return
        }
        _ = persist(updated)
    }

    func merge(_ incoming: Saved) {
        var combined = saved
        combined.catalogIDs.formUnion(incoming.catalogIDs)
        var ids = Set(combined.personal.map(\.id))
        for food in incoming.personal where ids.insert(food.id).inserted && customIndex(food) == nil {
            combined.personal.append(food)
        }
        var meals = templates
        for meal in incoming.templates ?? [] where meal.valid && !meals.contains(where: { $0.id == meal.id || $0.name == meal.name }) {
            meals.append(meal)
        }
        combined.templates = meals
        _ = persist(combined)
    }

    private func persist(_ updated: Saved) -> Bool {
        guard let data = try? JSONEncoder().encode(updated) else { return false }
        defaults.set(data, forKey: Self.key)
        saved = updated
        return true
    }
}

// Selection lives only in the picker. Searching or changing categories doesn't change the basket.
struct FoodSelection {
    struct Choice: Identifiable {
        var food: CatalogFood
        var count = 1
        var id: String { food.id }
    }

    private(set) var choices: [Choice] = []
    var energy: Double {
        choices.reduce(0) { $0 + ($1.food.template.total.energyKcal ?? 0) * Double($1.count) }
    }

    func count(for food: CatalogFood) -> Int {
        choices.first { $0.id == food.id }?.count ?? 0
    }

    mutating func add(_ food: CatalogFood) {
        if let index = choices.firstIndex(where: { $0.id == food.id }) {
            choices[index].count += 1
        } else {
            choices.append(Choice(food: food))
        }
    }

    mutating func subtract(_ food: CatalogFood) {
        guard let index = choices.firstIndex(where: { $0.id == food.id }) else { return }
        if choices[index].count == 1 { choices.remove(at: index) }
        else { choices[index].count -= 1 }
    }

    mutating func refresh(_ food: CatalogFood) {
        if let index = choices.firstIndex(where: { $0.id == food.id }) {
            choices[index].food = food
        }
    }

    func portions() -> [FoodPortion] { choices.map { $0.food.portion(count: $0.count) } }
}
