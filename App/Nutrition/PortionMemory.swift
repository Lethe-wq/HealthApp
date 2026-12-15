import Foundation

/// A local suggestion, never a rule that rewrites the model's answer or a saved meal.
struct PortionCorrection: Codable, Identifiable, Equatable {
    let name: String
    let basis: PortionBasis
    let amount: Double
    var id: String { Self.key(name, basis) }

    static func key(_ name: String, _ basis: PortionBasis) -> String {
        let normalized = name.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "zh_CN"))
            .filter { !$0.isWhitespace }
        return basis.rawValue + "|" + normalized
    }

    func matches(_ item: FoodPortion) -> Bool {
        id == Self.key(item.name, item.basis) && amount != item.amount
    }

    static func reviewFirst(_ items: [FoodPortion]) -> FoodPortion? {
        func spread(_ item: FoodPortion) -> Double {
            let range = item.energyInterval
            return range.upperBound - range.lowerBound
        }
        return items.filter { $0.hasRange && spread($0) >= 1 }.max { spread($0) < spread($1) }
    }

    /// Ignore replacements, deletions, unedited estimates and ambiguous duplicate dishes.
    static func changes(from estimates: [UUID: FoodPortion], to items: [FoodPortion]) -> [Self] {
        let groups = Dictionary(grouping: items) { key($0.name, $0.basis) }
        return items.compactMap { item in
            guard let before = estimates[item.id], before.source == .ai || before.hasRange,
                  item.canConfirm, item.amount <= 20_000, item.name.count <= 100,
                  groups[key(item.name, item.basis)]?.count == 1,
                  key(before.name, before.basis) == key(item.name, item.basis),
                  before.amount != item.amount else { return nil }
            return Self(name: item.name, basis: item.basis, amount: item.amount)
        }
    }
}
