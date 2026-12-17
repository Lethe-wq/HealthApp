import Foundation

/// A settings edit is isolated from the live diary until the user confirms.
struct GoalDraft: Equatable {
    var profile: PersonalGoals
    var calories: String
    var protein: String
    var manualMacros: Bool
    var carbs: String
    var fat: String
    var targetWeight: String
    enum Method { case formula, weekly, manual }
    var method: Method
    var weeklyOverride = false
    var weeklyLoss: String
    var deficit: DeficitDraft

    init(_ saved: PersonalGoals = PersonalGoals()) {
        profile = saved
        method = saved.usesWeeklyGoal ? .weekly : .formula
        weeklyLoss = saved.weeklyLossKg.map(Self.input) ?? ""
        deficit = DeficitDraft(saved.customDeficitLimits)
        targetWeight = saved.targetWeight.map(Self.input) ?? ""
        calories = saved.confirmed ? Self.input(saved.calories) : ""
        protein = saved.confirmed ? Self.input(saved.protein) : ""
        manualMacros = saved.customMacros != nil
        carbs = saved.customMacros.map { Self.input($0.carbs) } ?? ""
        fat = saved.customMacros.map { Self.input($0.fat) } ?? ""
        // Older profiles store the accepted value, not the input method.
        if saved.confirmed && !saved.usesWeeklyGoal && currentEstimate?.calories != saved.calories {
            method = .manual
        }
    }

    static func input(_ value: Double) -> String {
        Int(exactly: value).map(String.init) ?? String(value)
    }

    var usePace: Bool { profile.direction == .gradual && method == .weekly }
    var rate: Double? {
        guard usePace, let value = Double(weeklyLoss.replacingOccurrences(of: ",", with: ".")),
              GoalEstimate.weeklyRange.contains(value) else { return nil }
        return value
    }

    var currentEstimate: GoalEstimate? {
        guard let age = Int(profile.age), let height = Double(profile.height), let weight = Double(profile.weight),
              !usePace || (rate != nil && deficit.valid && (targetWeight.isEmpty || Double(targetWeight) != nil))
        else { return nil }
        return GoalEstimate.make(age: age, height: height, weight: weight, sex: profile.sex,
                                 activity: profile.activity, goal: profile.direction,
                                 weeklyLossKg: rate, targetWeight: Double(targetWeight),
                                 customLimits: usePace ? deficit.limits : nil)
    }

    var estimatedMacros: MacroTargets? {
        guard let kcal = Double(calories), let grams = Double(protein) else { return nil }
        return MacroTargets.estimated(calories: kcal, protein: grams)
    }

    var enteredMacros: MacroTargets? {
        guard let carbs = Double(carbs), let fat = Double(fat) else { return nil }
        let targets = MacroTargets(carbs: carbs, fat: fat)
        return targets.valid ? targets : nil
    }

    struct Issue: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static let limitInputHint = "请填整数。每日上限为 1 至 1100 千卡，启用占比限制时请填 1 至 100。"

    var usesManualEnergy: Bool { method == .manual || (usePace && weeklyOverride) }

    var previewCalories: Double? {
        if !usesManualEnergy { return currentEstimate?.calories }
        guard let value = Double(calories), (1...10000).contains(value) else { return nil }
        return value
    }

    func updatedMacros() throws -> PersonalGoals {
        guard profile.confirmed else { throw Issue("请先设置每日基础目标。") }
        return try applyingNutrition(to: profile, energy: profile.calories, grams: Double(protein))
    }

    /// The preview and the confirmation use the same calculation mode. The alternate
    /// choice applies the new plan while retaining the previously confirmed nutrition.
    func saveRequest() throws -> GoalSaveRequest {
        guard !usePace || rate != nil else { throw Issue("期望每周减重请填写 0.05 至 1 千克。") }
        guard !usePace || deficit.valid else { throw Issue(Self.limitInputHint) }
        var next = profile
        next.weeklyLossKg = rate
        next.customDeficitLimits = usePace ? deficit.limits : nil
        if targetWeight.isEmpty { next.targetWeight = nil }
        else if let value = Double(targetWeight), (30...300).contains(value) {
            next.targetWeight = value
        } else { throw Issue("请核对目标体重或将其留空。") }

        let estimate = currentEstimate
        if !usesManualEnergy && estimate == nil {
            throw Issue("请核对年龄、身高、体重与目标。资料不完整或体重偏低时无法使用建议。")
        }
        let grams = !usesManualEnergy && protein.isEmpty ? estimate?.protein : Double(protein)
        let selected = try applyingNutrition(to: next, energy: previewCalories, grams: grams)
        let offerOriginal = usePace && !weeklyOverride && selected.calories != profile.calories
        return GoalSaveRequest(primary: selected, keepCurrent: offerOriginal ? next : nil, estimate: estimate)
    }

    private func applyingNutrition(to base: PersonalGoals, energy: Double?, grams: Double?) throws -> PersonalGoals {
        var next = base
        guard let energy, let grams, (1...10000).contains(energy), (1...1000).contains(grams) else {
            throw Issue("请填写有效的每日热量和蛋白质目标。")
        }
        next.calories = energy
        next.protein = grams
        next.confirmed = true
        next.customMacros = manualMacros ? enteredMacros : nil
        if manualMacros && next.customMacros == nil {
            throw Issue("请填写碳水（1–2500 克）和脂肪（1–1100 克），或关闭自定义以自动估算。")
        }
        guard next.macroTargets != nil else {
            throw Issue("无法分配剩余热量，请核对热量与蛋白质目标。")
        }
        return next
    }
}

/// The confirmation buttons commit exactly the values displayed in the dialog.
struct GoalSaveRequest {
    let primary: PersonalGoals
    let keepCurrent: PersonalGoals?
    let estimate: GoalEstimate?

    var needsCaution: Bool {
        if primary.customDeficitLimits?.relaxesDefault == true { return true }
        guard let estimate else { return primary.confirmed && primary.usesWeeklyGoal }
        return [primary, keepCurrent].compactMap { $0 }.contains { goal in
            guard goal.confirmed else { return false }
            let gap = estimate.maintenance - goal.calories
            return DeficitLimits.standard.exceeded(by: gap, maintenance: estimate.maintenance) ||
                (goal.usesWeeklyGoal && goal.calories < estimate.calories)
        }
    }
}
