import Foundation
import Combine

enum BudgetMode: String {
    case fixed, dynamic
}

struct DeficitDraft: Equatable {
    var enabled: Bool
    var daily: String
    var usePercent: Bool
    var percent: String

    init(_ custom: DeficitLimits? = nil) {
        enabled = custom != nil
        let limits = custom ?? .standard
        daily = String(limits.dailyKcal)
        usePercent = limits.percent != nil
        percent = (limits.percent ?? DeficitLimits.standard.percent).map(String.init) ?? ""
    }

    var limits: DeficitLimits? {
        guard enabled, let kcal = Int(daily) else { return nil }
        let ratio = usePercent ? Int(percent) : nil
        guard !usePercent || ratio != nil else { return nil }
        let result = DeficitLimits(dailyKcal: kcal, percent: ratio)
        return result.valid ? result : nil
    }

    var valid: Bool { !enabled || limits != nil }
}

private struct InvalidWeeklySettings: LocalizedError {
    var errorDescription: String? { "请核对期望每周减重和自定义热量缺口上限。" }
}

struct PersonalGoals: Codable, Equatable {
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
    // Absent in older saved profiles. Nil retains the original 10% deficit.
    var weeklyLossKg: Double?
    // Old profiles and users who keep the standard caps omit this field.
    var customDeficitLimits: DeficitLimits?

    var usesWeeklyGoal: Bool { direction == .gradual && weeklyLossKg != nil }
    var validWeeklySettings: Bool {
        guard let rate = weeklyLossKg else { return customDeficitLimits == nil }
        return direction == .gradual && GoalEstimate.weeklyRange.contains(rate) &&
            (customDeficitLimits?.valid ?? true)
    }

    func applying(_ estimate: GoalEstimate) -> Self? {
        var next = self
        next.calories = estimate.calories
        if !confirmed { next.protein = estimate.protein }
        next.confirmed = true
        guard (1...10000).contains(next.calories), next.macroTargets != nil else { return nil }
        return next
    }

    var macroTargets: MacroTargets? {
        guard confirmed else { return nil }
        return customMacros ?? MacroTargets.estimated(calories: calories, protein: protein)
    }
}

@MainActor
final class AppSettings: ObservableObject {
    @Published private(set) var profile: PersonalGoals
    @Published var theme: JournalTheme {
        didSet { defaults.set(theme.rawValue, forKey: "journalTheme") }
    }

    // Device-local opt-in. A restored profile must not enable HealthKit adjustments.
    @Published private(set) var budgetMode: BudgetMode

    func selectBudget(_ mode: BudgetMode) {
        defaults.set(mode.rawValue, forKey: "calorieBudgetMode")
        budgetMode = mode
    }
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
    @Published var targets: [String: DayTarget] {
        didSet { persist(targets, key: "dayTargets") }
    }
    @Published var weeklyReviews: [String: SavedWeeklyReview] {
        didSet { persist(weeklyReviews, key: "weeklyReviews") }
    }
    @Published var samples: [EstimateSample] {
        didSet { persist(samples, key: "estimateSamples") }
    }
    @Published var vessels: [Vessel] {
        didSet { persist(vessels, key: "mealVessels") }
    }
    private func persist<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        weeklyReviews = defaults.data(forKey: "weeklyReviews").flatMap {
            try? JSONDecoder().decode([String: SavedWeeklyReview].self, from: $0)
        } ?? [:]
        targets = defaults.data(forKey: "dayTargets").flatMap { try? JSONDecoder().decode([String: DayTarget].self, from: $0) } ?? [:]
        samples = defaults.data(forKey: "estimateSamples").flatMap { try? JSONDecoder().decode([EstimateSample].self, from: $0) } ?? []
        vessels = defaults.data(forKey: "mealVessels").flatMap { try? JSONDecoder().decode([Vessel].self, from: $0) } ?? []
        theme = JournalTheme(rawValue: defaults.string(forKey: "journalTheme") ?? "") ?? .pine
        budgetMode = BudgetMode(rawValue: defaults.string(forKey: "calorieBudgetMode") ?? "") ?? .fixed
        corrections = defaults.data(forKey: "portionCorrections")
            .flatMap { try? JSONDecoder().decode([PortionCorrection].self, from: $0) } ?? []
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

    func save(_ updated: PersonalGoals) throws {
        guard updated.validWeeklySettings else { throw InvalidWeeklySettings() }
        let data = try JSONEncoder().encode(updated)
        defaults.set(data, forKey: "personalGoals")
        profile = updated
    }
}
