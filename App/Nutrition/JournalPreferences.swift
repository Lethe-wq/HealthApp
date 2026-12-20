import Foundation

// Keyed by the local closing day, independent of when the review is opened again.
// Keep only the validated text and its nutrition context, never the raw AI/HealthKit payload.
struct SavedWeeklyReview: Codable {
    let created: Date
    let model: String
    let finding: String
    let action: String
    let nutrition: String
    let base: Double?
    let protein: Double?
}

// Only the targets displayed in the journal. No raw measurements, personal profile or photos.
struct DayTarget: Codable, Equatable {
    let base: Double
    let calories: Double
    let protein: Double
    let macros: MacroTargets?
    let dynamic: Bool
    let weeklyLoss: Double?
    var manualMacros: MacroTargets?
    var targetWeight: Double?
    var adjustment: Double { calories - base }

    func applying(to current: PersonalGoals, baseOnly: Bool = false) -> PersonalGoals {
        var historical = current
        historical.confirmed = true
        historical.calories = baseOnly ? base : calories
        historical.protein = protein
        historical.targetWeight = targetWeight
        // Recompute from base for AI. Never leak dynamic adjustments through estimated macros.
        historical.customMacros = baseOnly ? manualMacros : macros
        return historical
    }
}

struct Vessel: Identifiable, Codable {
    var id = UUID()
    let name: String
    let milliliters: Int
    var description: String { "\(name)容量 \(milliliters) 毫升" }
}

struct EstimateSample: Codable {
    let model: String
    let name: String
    let basis: PortionBasis
    let estimated: Double
    let confirmed: Double
    var absolutePercent: Double { abs(estimated - confirmed) / confirmed * 100 }

    static func compare(estimated: [UUID: FoodPortion], confirmed: [FoodPortion], model: String) -> [Self] {
        confirmed.compactMap { food in
            guard let guess = estimated[food.id], food.canConfirm, guess.canConfirm,
                  PortionCorrection.key(food.name, food.basis) == PortionCorrection.key(guess.name, guess.basis),
                  food.amount >= 0.001, food.amount <= 20_000 else { return nil }
            return Self(model: model, name: String(food.name.prefix(80)), basis: food.basis, estimated: guess.amount, confirmed: food.amount)
        }
    }
}

extension AppSettings {
    func capture(_ target: DayTarget, on day: Date) {
        let key = MealAdviceContext.localDate(day)
        guard targets[key] != target else { return }
        targets[key] = target
    }

    func addSamples(_ new: [EstimateSample]) {
        guard !new.isEmpty else { return }
        samples = Array((new + samples).prefix(500))
    }

    func clearSamples() { samples = [] }
}
