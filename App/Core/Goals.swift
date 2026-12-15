import Foundation

enum EquationSex: String, Codable, CaseIterable {
    case female = "女性", male = "男性"
}

enum ActivityLevel: String, Codable, CaseIterable {
    case sedentary = "以久坐为主", light = "轻量活动", moderate = "中等活动", high = "高活动量"
    var factor: Double {
        switch self {
        case .sedentary: 1.2
        case .light: 1.375
        case .moderate: 1.55
        case .high: 1.725
        }
    }
}

enum GoalDirection: String, Codable, CaseIterable {
    case gradual = "温和减脂", maintain = "维持体重"
}

/// Only manual values are persisted. Automatic values follow the current energy
/// and protein goals, including goals saved before these fields existed.
struct MacroTargets: Codable, Equatable {
    let carbs: Double
    let fat: Double

    var valid: Bool { (1...2500).contains(carbs) && (1...1100).contains(fat) }

    func energy(protein: Double) -> Double { (protein + carbs) * 4 + fat * 9 }

    static func estimated(calories: Double, protein: Double) -> Self? {
        guard (1...10000).contains(calories), (1...1000).contains(protein) else { return nil }
        let fatEnergy = calories * 0.25
        let remaining = calories - protein * 4 - fatEnergy
        let targets = Self(carbs: (remaining / 4 * 10).rounded() / 10,
                           fat: (fatEnergy / 9 * 10).rounded() / 10)
        return targets.valid ? targets : nil
    }
}

struct IntakeProgress {
    let amount: Double
    let target: Double?

    init(_ amount: Double, target: Double?) {
        self.amount = amount.isFinite ? max(0, amount) : 0
        self.target = target.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    var fraction: Double { target.map { min(1, amount / $0) } ?? 0 }
    var remaining: Double? { target.map { $0 - amount } }
}

struct GoalEstimate {
    let calories: Double
    let protein: Double
    let resting: Double
    let maintenance: Double
    let bmi: Double

    static func make(age: Int, height: Double, weight: Double, sex: EquationSex,
                     activity: ActivityLevel, goal: GoalDirection) -> Self? {
        guard (19...78).contains(age), (100...240).contains(height),
              (30...300).contains(weight) else { return nil }
        let bmi = weight / pow(height / 100, 2)
        guard goal != .gradual || bmi >= 18.5 else { return nil }
        let resting = 10 * weight + 6.25 * height - 5 * Double(age) + (sex == .male ? 5 : -161)
        let maintenance = resting * activity.factor
        let estimate = maintenance * (goal == .gradual ? 0.90 : 1)
        return Self(calories: (estimate / 10).rounded() * 10, protein: (weight * 1.4).rounded(),
                    resting: resting, maintenance: maintenance, bmi: bmi)
    }
}
