import Foundation
import Combine

@MainActor func checkGoalSaving() throws {
    let suite = "goal-save-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults)
    var old = PersonalGoals()
    old.age = "30"
    old.height = "180"
    old.weight = "80"
    old.sex = .male
    old.activity = .moderate
    old.calories = 2450
    old.protein = 125
    old.confirmed = true
    // Changing the calorie calculation must not undo an independently chosen protein goal.
    var automatic = GoalDraft(old)
    precondition(automatic.previewCalories == 2450)
    automatic.method = .formula
    let formula = try automatic.saveRequest()
    precondition(formula.primary.calories == 2480)
    precondition(formula.primary.protein == 125, "Recalculating energy replaced the saved protein target")
    try settings.save(old)
    var published = [Double]()
    let updates = settings.$profile.sink { published.append($0.calories) }
    defer { updates.cancel() }

    var draft = GoalDraft(settings.profile)
    draft.method = .weekly
    draft.weeklyLoss = "0.7"
    draft.deficit.enabled = true
    draft.deficit.daily = "770"
    draft.deficit.usePercent = false
    let request = try draft.saveRequest()
    precondition(request.primary.calories == 1989 && request.primary.weeklyLossKg == 0.7)
    precondition(request.needsCaution && request.keepCurrent?.calories == 2450)
    precondition(published == [2450] && settings.profile == old && draft.calories == "2450")
    precondition(AppSettings(defaults: defaults).profile == old)

    // Reopen the exact Build 10 state: weekly settings saved with the old energy field.
    try settings.save(request.keepCurrent!)
    let reopened = GoalDraft(AppSettings(defaults: defaults).profile)
    let fromSave = try reopened.saveRequest()
    precondition(fromSave.keepCurrent?.calories == 2450 && reopened.previewCalories == 1989)
    precondition(fromSave.primary.calories == 1989 && fromSave.primary.protein == 125)
    precondition(fromSave.primary.customDeficitLimits == DeficitLimits(dailyKcal: 770, percent: nil))
    try settings.save(fromSave.primary)
    precondition(published == [2450, 2450, 1989])
    precondition(settings.hasConfirmedGoals && settings.calorieGoal == 1989 && settings.profile.macroTargets != old.macroTargets)
    precondition(AppSettings(defaults: defaults).profile == fromSave.primary)
    let progress = IntakeProgress(800, target: settings.profile.calories)
    precondition(progress.remaining == 1189 && progress.target == 1989)
    var manual = GoalDraft(settings.profile)
    manual.weeklyOverride = true
    manual.calories = "2050"
    manual.manualMacros = true
    manual.carbs = "210"
    manual.fat = "78"
    let explicit = try manual.saveRequest()
    precondition(explicit.primary.calories == 2050 && explicit.keepCurrent == nil)
    precondition(explicit.primary.customMacros == MacroTargets(carbs: 210, fat: 78))
    try settings.save(explicit.primary)
    precondition(published.last == 2050)
    // A user can reselect weekly estimation after typing a different manual value.
    manual.weeklyOverride = false
    precondition(manual.previewCalories == 1989)
    let backToEstimate = try manual.saveRequest()
    precondition(backToEstimate.primary.calories == 1989, "The hidden manual field overrode the preview")
    precondition(backToEstimate.keepCurrent == nil)
    var macros = GoalDraft(fromSave.keepCurrent!)
    macros.protein = "135"
    macros.calories = "2100" // An unrelated edit must not leak into a nutrient-only save.
    let updatedMacros = try macros.updatedMacros()
    precondition(updatedMacros.calories == 2450 && updatedMacros.protein == 135 && updatedMacros.weeklyLossKg == 0.7)
    var diet = GoalDraft(updatedMacros)
    diet.profile.allergies = "花生"
    try settings.save(diet.profile)
    var expected = updatedMacros
    expected.allergies = "花生"
    precondition(AppSettings(defaults: defaults).profile == expected)
    try settings.save(explicit.primary)
    manual.deficit.daily = "0"
    precondition((try? manual.saveRequest()) == nil && settings.calorieGoal == 2050)
    var empty = GoalDraft()
    empty.method = .manual
    precondition((try? empty.saveRequest()) == nil, "Clearing inputs should not disable goals")
    var first = draft
    first.profile.confirmed = false
    first.profile.calories = 0
    first.profile.protein = 0
    first.calories = ""
    first.protein = ""
    let initial = try first.saveRequest()
    precondition(initial.primary.confirmed && initial.primary.calories == 1989 && initial.primary.protein == 112)
    precondition(initial.keepCurrent?.confirmed == false)
    print("首页目标更新、旧值保留、取消、手动值、营养目标与重启回读通过")
}

func checkAdaptiveGoals() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 14, hour: 14))!
    let week = HealthWeek(now: now, calendar: calendar)
    func report(weeks: Int, loss: Double, intake: Double, incomplete: Int? = nil,
                sparse: Int? = nil, pending: Bool = false, spike: Bool = false, lastError: Double = 0,
                healthTotal: Double? = nil, energyDays: Int = 14) -> JournalReport {
        var snapshot = HealthSnapshot(week: week)
        if pending { snapshot.pending.insert(.weight) }
        if let healthTotal {
            for i in 1...energyDays {
                let date = calendar.date(byAdding: .day, value: -i, to: week.today)!
                snapshot.restingEnergy[date] = 1780
                snapshot.energy[date] = healthTotal - 1780
            }
        }
        var totals = [Date: MealTotals]()
        var marked = Set<String>()
        for i in 0..<(weeks * 7) {
            let date = calendar.date(byAdding: .day, value: -i, to: week.today)!
            var day = MealTotals([])
            let complete = i % 7 < (i / 7 == incomplete ? 4 : 5)
            day.energy = complete ? intake : 100
            totals[date] = day
            if complete { marked.insert(MealAdviceContext.localDate(date, timeZone: calendar.timeZone)) }
            if i % 7 < (i / 7 == sparse ? 2 : 4) {
                let kg = 80 + loss * Double(i) / 7
                // The earlier measurement should not count a second time.
                snapshot.weights.append(WeightReading(id: UUID(), date: date, kilograms: kg + 5))
                snapshot.weights.append(WeightReading(id: UUID(), date: date.addingTimeInterval(300),
                                                      kilograms: spike && i == 14 ? kg + 2 : kg + (i == 0 ? lastError : 0)))
            }
        }
        let window = TrendWindow(snapshot: snapshot, local: [], now: now, calendar: calendar)
        return JournalReport(window: window, totals: totals, marked: marked)
    }

    var profile = PersonalGoals()
    profile.age = "30"
    profile.weight = "80"
    profile.height = "180"
    profile.sex = .male
    profile.activity = .moderate
    profile.calories = 2450
    profile.protein = 125
    profile.confirmed = true
    let original = try JSONEncoder().encode(profile)
    let old = try JSONDecoder().decode(PersonalGoals.self, from: original)
    precondition(old.weeklyLossKg == nil && old.customDeficitLimits == nil && old.validWeeklySettings)
    var draft = DeficitDraft()
    precondition(!draft.enabled && draft.limits == nil && draft.valid)
    draft.enabled = true
    precondition(draft.limits == .standard)
    draft.daily = "770"
    draft.percent = ""
    precondition(!draft.valid)
    draft.usePercent = false
    precondition(draft.limits == DeficitLimits(dailyKcal: 770, percent: nil))
    draft.daily = "NaN"
    precondition(!draft.valid)
    draft = DeficitDraft(DeficitLimits(dailyKcal: 770, percent: nil))
    precondition(draft.enabled && draft.daily == "770" && !draft.usePercent)
    let regular = report(weeks: 4, loss: 0.3, intake: 2200, spike: true)
    let legacy = regular.reassessment(profile: old)!
    precondition(legacy.calories == (legacy.maintenance * 0.9 / 10).rounded() * 10)

    profile.weeklyLossKg = 0.4
    let estimate = regular.reassessment(profile: profile)!
    let trend = regular.energyTrend!
    precondition(trend.weeks == 4 && trend.meanIntake == 2200)
    precondition(abs(trend.lossPerWeek - 0.3) < 0.0001 && abs(trend.observedMaintenance - 2530) < 0.01)
    precondition(abs(estimate.maintenance - (estimate.formulaMaintenance * 0.25 + 2530 * 0.75)) < 0.01)
    precondition(abs(estimate.maintenance - estimate.calories - 440) <= 5)
    precondition(trend.intakeDays == 18 && trend.weighIns == 16)
    let proposed = profile.applying(estimate)!
    precondition(profile.calories == 2450 && proposed.protein == 125 && proposed.calories == estimate.calories)
    precondition(proposed.macroTargets != profile.macroTargets)
    precondition(regular.reassessment(profile: proposed)?.calories == estimate.calories)
    profile.customMacros = MacroTargets(carbs: 240, fat: 80)
    precondition(profile.applying(estimate)?.customMacros == profile.customMacros)
    profile.customMacros = nil
    let short = report(weeks: 2, loss: 0.3, intake: 2200)
    let early = short.reassessment(profile: profile)!
    precondition(abs(early.maintenance - (early.formulaMaintenance * 0.75 + 2530 * 0.25)) < 0.01)
    let gain = report(weeks: 3, loss: -0.2, intake: 2650)
    precondition(abs(gain.energyTrend!.observedMaintenance - 2430) < 0.01)
    precondition(gain.reassessment(profile: profile) != nil)
    precondition(report(weeks: 4, loss: 0, intake: 2400, incomplete: 2).energyTrend?.weeks == 2)
    let fast = report(weeks: 4, loss: 0.4, intake: 2600)
    guard let atPace = fast.reassessment(profile: profile) else { fatalError("Expected bounded goal") }
    precondition(atPace.calories >= 2600 && atPace.limitation != nil)
    var achieved = profile
    achieved.targetWeight = 81
    precondition(regular.reassessment(profile: achieved) == nil)
    let noConsent = WeeklyAdvice(report: regular, profile: profile, health: nil)
    precondition(!noConsent.prompt.input.contains("2530") && !noConsent.prompt.input.contains("体重"))
    let coldStart = report(weeks: 0, loss: 0, intake: 0, healthTotal: 2387)
    precondition(coldStart.formulaEstimate(profile: profile)?.maintenance == 2759)
    precondition(coldStart.formulaEstimate(profile: PersonalGoals()) == nil)
    precondition(coldStart.healthEnergy?.total == 2387 && coldStart.energyTrend == nil)
    precondition(coldStart.reassessment(profile: profile) == nil)
    for weeks in 2...4 {
        let combined = report(weeks: weeks, loss: 0.3, intake: 2200, healthTotal: 2387)
        let result = combined.reassessment(profile: profile)!
        let base = combined.formulaEstimate(profile: profile)!.maintenance
        let historyShare = Double(weeks - 1) / 4
        let expected = (base + 2387) / 2 * (1 - historyShare) + 2530 * historyShare
        precondition(base == result.formulaMaintenance && base != 2759)
        precondition(abs(result.maintenance - expected) < 0.01 && result.healthInfluence == (1 - historyShare) / 2)
        precondition(combined.reassessment(profile: profile.applying(result)!)?.maintenance == result.maintenance)
        precondition(combined.reassessment(profile: old)!.maintenance == base)
        precondition(WeeklyAdvice(report: combined, profile: profile, health: nil).prompt.input ==
                     WeeklyAdvice(report: report(weeks: weeks, loss: 0.3, intake: 2200),
                                  profile: profile, health: nil).prompt.input)
    }
    for fallback in [report(weeks: 2, loss: 0.3, intake: 2200, healthTotal: 2450, energyDays: 11),
                     report(weeks: 2, loss: 0.3, intake: 2200, healthTotal: 4400),
                     report(weeks: 2, loss: 0.3, intake: 2200, healthTotal: 1810)] {
        let result = fallback.reassessment(profile: profile)!
        precondition(fallback.healthEnergy != nil && result.maintenance == early.maintenance && result.healthInfluence == 0)
    }
    let highDeficit = report(weeks: 4, loss: 0.3, intake: 2200, healthTotal: 2400)
    var aggressive = profile
    aggressive.weeklyLossKg = 0.8
    let bounded = highDeficit.reassessment(profile: aggressive)!
    precondition(bounded.limitation != nil && bounded.deficit <= bounded.maintenance * 0.2)
    var preview = profile
    preview.weeklyLossKg = 0.7
    preview.customDeficitLimits = draft.limits
    let customReport = report(weeks: 3, loss: 0.3, intake: 2400, healthTotal: 2760)
    let custom = customReport.reassessment(profile: preview)!
    precondition(custom.healthInfluence == 0.25 && custom.deficit > 769 && custom.deficit <= 770)
    precondition(custom.limitation == nil && custom.exceedsDefault)
    precondition(preview.calories == profile.calories && profile.customDeficitLimits == nil)
    let accepted = preview.applying(custom)!
    precondition(accepted.calories == custom.calories && accepted.customDeficitLimits == draft.limits)
    precondition(customReport.reassessment(profile: accepted)?.calories == custom.calories)
    preview.customDeficitLimits = .init(dailyKcal: 770, percent: 22)
    let tighter = customReport.reassessment(profile: preview)!
    precondition(tighter.deficitPercent <= 22 && tighter.limitation?.contains("22%") == true)
    preview.customDeficitLimits = draft.limits
    let atTargetRate = report(weeks: 4, loss: 0.7, intake: 1900, healthTotal: 2700)
    precondition(atTargetRate.reassessment(profile: preview)!.calories >= 1900)
    print("自定义缺口试算、周报校准、保留手动目标与复核确认通过")
    precondition(report(weeks: 4, loss: 0, intake: 400, healthTotal: 2600).reassessment(profile: profile) == nil)
    print("三种维持热量估算、分周权重、资料回退、异常数据和 AI 摘要隔离通过")
    for bad in [
        report(weeks: 4, loss: 0.3, intake: 2200, lastError: 30),
        report(weeks: 1, loss: 0, intake: 2400),
        report(weeks: 4, loss: 0, intake: 2400, incomplete: 1),
        report(weeks: 4, loss: 0, intake: 2400, sparse: 0),
        report(weeks: 4, loss: 0, intake: 2400, pending: true),
        report(weeks: 3, loss: 0, intake: 400),
        report(weeks: 4, loss: 1.8, intake: 2200)
    ] {
        precondition(bad.reassessment(profile: profile) == nil)
    }
    profile.protein = 900
    precondition(profile.applying(estimate) == nil)
    print("Adaptive weekly goals, signed trends, data gaps, confirmation, DST and macro preservation passed")
}
