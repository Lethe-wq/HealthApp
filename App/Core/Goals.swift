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

/// Coarse energy balance over several weeks, not a prediction of future weight.
struct EnergyTrend {
    let weeks: Int
    let intakeDays: Int
    let weighIns: Int
    let meanIntake: Double
    /// Positive for a downward trend, negative for a gain.
    let lossPerWeek: Double

    var observedMaintenance: Double { meanIntake + GoalEstimate.dailyDeficit(for: lossPerWeek) }
    var influence: Double { Double(weeks - 1) / 4 }

    func isConsistent(weight: Double, formula: Double) -> Bool {
        (2...4).contains(weeks) && abs(lossPerWeek) <= weight * 0.01 &&
            (0.7...1.3).contains(observedMaintenance / formula)
    }
}

/// The two configurable ceilings only apply to estimates in weekly-loss mode.
/// A missing percentage keeps the daily cap and all non-configurable checks.
struct DeficitLimits: Codable, Equatable {
    static let standard = Self(dailyKcal: 600, percent: 20)
    static let dailyRange = 1...1100 // 1 kg/week at the upper end of weeklyRange.
    static let percentRange = 1...100
    let dailyKcal: Int
    let percent: Int?

    var valid: Bool {
        Self.dailyRange.contains(dailyKcal) && (percent.map(Self.percentRange.contains) ?? true)
    }

    var relaxesDefault: Bool {
        dailyKcal > Self.standard.dailyKcal || (percent ?? 100) > (Self.standard.percent ?? 100)
    }

    func exceeded(by deficit: Double, maintenance: Double) -> Bool {
        deficit > Double(dailyKcal) + 1e-6 ||
            (percent.map { deficit > maintenance * Double($0) / 100 + 1e-6 } ?? false)
    }
}

struct GoalEstimate {
    static let kcalPerKg = 7700.0
    static let weeklyRange = 0.05...1.0

    let calories: Double
    let protein: Double
    let resting: Double
    let formulaMaintenance: Double
    let maintenance: Double
    let bmi: Double
    let limitation: String?
    let healthInfluence: Double

    var deficit: Double { max(0, maintenance - calories) }
    var deficitPercent: Double { deficit / maintenance * 100 }
    var weeklyEquivalent: Double { deficit * 7 / Self.kcalPerKg }
    var exceedsDefault: Bool { DeficitLimits.standard.exceeded(by: deficit, maintenance: maintenance) }
    // Positive means a larger deficit than the previous rounded 10% plan.
    var changeFromGradual: Double { (formulaMaintenance * 0.90 / 10).rounded() * 10 - calories }

    static func dailyDeficit(for kgPerWeek: Double) -> Double { kgPerWeek * kcalPerKg / 7 }

    static func make(age: Int, height: Double, weight: Double, sex: EquationSex,
                     activity: ActivityLevel, goal: GoalDirection,
                     weeklyLossKg: Double? = nil, targetWeight: Double? = nil,
                     trend: EnergyTrend? = nil, healthMaintenance: Double? = nil,
                     customLimits: DeficitLimits? = nil) -> Self? {
        guard (19...78).contains(age), (100...240).contains(height),
              (30...300).contains(weight) else { return nil }
        let squaredHeight = pow(height / 100, 2)
        let bmi = weight / squaredHeight
        guard goal != .gradual || bmi >= 18.5 else { return nil }
        let resting = 10 * weight + 6.25 * height - 5 * Double(age) + (sex == .male ? 5 : -161)
        let formula = resting * activity.factor
        let protein = (weight * 1.4).rounded()
        guard goal == .gradual, let rate = weeklyLossKg else {
            let estimate = formula * (goal == .gradual ? 0.90 : 1)
            return Self(calories: (estimate / 10).rounded() * 10, protein: protein, resting: resting,
                        formulaMaintenance: formula, maintenance: formula, bmi: bmi, limitation: nil,
                        healthInfluence: 0)
        }
        let minimumWeight = 18.5 * squaredHeight
        let stopAt = targetWeight ?? minimumWeight
        let caps = customLimits ?? .standard
        guard caps.valid, weeklyRange.contains(rate), stopAt >= minimumWeight, weight > stopAt else { return nil }

        // Compute from the formula every time. Re-confirming identical data
        // must never compound the previous adjustment.
        var maintenance = formula
        var healthInfluence = 0.0
        if let trend {
            guard trend.isConsistent(weight: weight, formula: formula) else { return nil }
            maintenance += (trend.observedMaintenance - formula) * trend.influence
            // Both baselines already include movement. Split only the remaining weight.
            if let healthMaintenance, (0.7...1.3).contains(healthMaintenance / formula) {
                healthInfluence = (1 - trend.influence) / 2
                maintenance += (healthMaintenance - formula) * healthInfluence
            }
        }

        // Conservative product guardrails for suggestions, not clinical cutoffs.
        let requested = dailyDeficit(for: rate)
        var limits: [(Double, String)] = [
            (Double(caps.dailyKcal), "每日缺口上限为 \(caps.dailyKcal) 千卡"),
            (dailyDeficit(for: weight * 0.01), "每周减重按当前体重的 1% 封顶"),
            (dailyDeficit(for: weight - stopAt), "已接近目标体重或 BMI 下限"),
            (maintenance - max(resting, sex == .male ? 1500 : 1200), "已接近应用设定的摄入下限")
        ]
        if let percent = caps.percent {
            limits.append((maintenance * Double(percent) / 100, "每日缺口最多取维持热量的 \(percent)%"))
        }
        if let trend, trend.lossPerWeek >= rate - 0.000001 {
            limits.append((maintenance - trend.meanIntake, "近期减重已达到期望速度，不再下调实际摄入"))
        }
        guard let limit = limits.min(by: { $0.0 < $1.0 }), limit.0 > 0 else { return nil }
        // Keep legacy rounding for old profiles. Custom caps use whole kcal so
        // rounding cannot turn a chosen 770 kcal deficit into a larger one.
        let calories: Double
        if customLimits != nil {
            calories = (maintenance - min(requested, limit.0)).rounded(.up)
        } else {
            let rounded = ((maintenance - requested) / 10).rounded() * 10
            let lowerBound = ((maintenance - limit.0) / 10).rounded(.up) * 10
            calories = max(rounded, lowerBound)
        }
        guard calories < maintenance, calories <= 10000,
              MacroTargets.estimated(calories: calories, protein: protein) != nil else { return nil }
        return Self(calories: calories, protein: protein, resting: resting, formulaMaintenance: formula,
                    maintenance: maintenance, bmi: bmi,
                    limitation: requested > limit.0 + 1e-6 ? limit.1 : nil,
                    healthInfluence: healthInfluence)
    }
}
