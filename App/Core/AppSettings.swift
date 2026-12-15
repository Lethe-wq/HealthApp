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
}

@MainActor
final class AppSettings: ObservableObject {
    @Published private(set) var profile: PersonalGoals
    @Published var model: String { didSet { defaults.set(model, forKey: "visionModel") } }
    @Published private(set) var completeDays: Set<String>
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        completeDays = Set(defaults.stringArray(forKey: "completeDays") ?? [])
        profile = defaults.data(forKey: "personalGoals")
            .flatMap { try? JSONDecoder().decode(PersonalGoals.self, from: $0) } ?? PersonalGoals()
        let saved = defaults.string(forKey: "visionModel") ?? ""
        model = AIWire.models.contains(saved) ? saved : AIWire.models[0]
    }
    var calorieGoal: Double { profile.calories }
    var proteinGoal: Double { profile.protein }
    var dietPreferences: String { profile.preferences }
    var allergies: String { profile.allergies }
    var hasConfirmedGoals: Bool { profile.confirmed }

    func mark(_ date: Date, complete: Bool) {
        let key = MealAdviceContext.localDate(date)
        if complete { completeDays.insert(key) } else { completeDays.remove(key) }
        defaults.set(Array(completeDays), forKey: "completeDays")
    }

    func save(_ updated: PersonalGoals) throws {
        let data = try JSONEncoder().encode(updated)
        defaults.set(data, forKey: "personalGoals")
        profile = updated
    }
}
