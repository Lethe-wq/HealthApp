import Foundation
import Combine

struct PersonalGoals: Codable {
    var age = ""
    var height = ""
    var weight = ""
    var sex: EquationSex = .female
    var activity: ActivityLevel = .light
    var direction: GoalDirection = .gradual
    var calories: Double = 0
    var protein: Double = 0
    var preferences = ""
    var allergies = ""
    var confirmed = false
    var targetWeight: Double?
    var customMacros: MacroTargets?

    var macroTargets: MacroTargets? {
        guard confirmed else { return nil }
        return customMacros ?? MacroTargets.estimated(calories: calories, protein: protein)
    }
}

@MainActor
final class AppSettings: ObservableObject {
    @Published private(set) var profile: PersonalGoals
    @Published var model: String {
        didSet {
            defaults.set(model, forKey: "visionModel")
            defaults.set(model, forKey: "lastModel." + provider.account)
        }
    }
    var provider: AIProvider { AIProvider.provider(for: model) ?? .zhipu }

    func select(_ next: AIProvider) {
        guard next != provider else { return }
        defaults.set(model, forKey: "lastModel." + provider.account)
        let prior = defaults.string(forKey: "lastModel." + next.account) ?? ""
        model = next.models.contains(prior) ? prior : next.models[0]
    }
    @Published private(set) var corrections: [PortionCorrection]
    @Published private(set) var completeDays: Set<String>
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        corrections = defaults.data(forKey: "portionCorrections")
            .flatMap { try? JSONDecoder().decode([PortionCorrection].self, from: $0) } ?? []
        completeDays = Set(defaults.stringArray(forKey: "completeDays") ?? [])
        profile = defaults.data(forKey: "personalGoals")
            .flatMap { try? JSONDecoder().decode(PersonalGoals.self, from: $0) } ?? PersonalGoals()
        var saved = defaults.string(forKey: "visionModel") ?? ""
        // Build 4 saved the old OpenAI model in two places. Upgrade once,
        // preserving the active provider and any subsequent manual choice.
        if !defaults.bool(forKey: "didUpgradeToGPT62Sol") {
            let preferred = AIProvider.openAI.models[0]
            defaults.set(preferred, forKey: "lastModel." + AIProvider.openAI.account)
            if AIProvider.provider(for: saved) == .openAI {
                saved = preferred
                defaults.set(preferred, forKey: "visionModel")
            }
            defaults.set(true, forKey: "didUpgradeToGPT62Sol")
        }
        model = AIWire.models.contains(saved) ? saved : AIWire.models[0]
    }
    var calorieGoal: Double { profile.calories }
    var proteinGoal: Double { profile.protein }
    var dietPreferences: String { profile.preferences }
    var allergies: String { profile.allergies }
    var hasConfirmedGoals: Bool { profile.confirmed }

    func remember(_ changes: [PortionCorrection]) {
        guard !changes.isEmpty else { return }
        let replaced = Set(changes.map(\.id))
        saveCorrections(Array((changes + corrections.filter { !replaced.contains($0.id) }).prefix(100)))
    }

    func forget(_ ids: Set<String>) {
        saveCorrections(corrections.filter { !ids.contains($0.id) })
    }

    private func saveCorrections(_ updated: [PortionCorrection]) {
        guard let data = try? JSONEncoder().encode(updated) else { return }
        defaults.set(data, forKey: "portionCorrections")
        corrections = updated
    }

    func mark(_ date: Date, complete: Bool) {
        let key = MealAdviceContext.localDate(date)
        guard completeDays.contains(key) != complete else { return }
        if complete { completeDays.insert(key) } else { completeDays.remove(key) }
        defaults.set(Array(completeDays), forKey: "completeDays")
    }

    func save(_ updated: PersonalGoals) throws {
        let data = try JSONEncoder().encode(updated)
        defaults.set(data, forKey: "personalGoals")
        profile = updated
    }
}
