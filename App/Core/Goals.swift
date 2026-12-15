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
