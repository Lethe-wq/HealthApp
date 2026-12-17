import Foundation

@MainActor func checkDailyBudget() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 14, hour: 14, minute: 7, second: 30))!
    let week = HealthWeek(now: now, calendar: calendar)
    func time(_ offset: Int, _ hour: Int) -> Date {
        let date = calendar.date(byAdding: .day, value: -offset, to: week.today)!
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date)!
    }
    var baseline = PersonalGoals()
    baseline.age = "30"
    baseline.height = "180"
    baseline.weight = "80"
    baseline.sex = .male
    baseline.activity = .moderate
    baseline.calories = 2200
    baseline.protein = 130
    baseline.confirmed = true
    baseline.weeklyLossKg = 0.7
    baseline.customDeficitLimits = .init(dailyKcal: 770, percent: nil)
    var snapshot = HealthSnapshot(week: week)
    for offset in 1...14 {
        snapshot.restingEnergy[time(offset, 0)] = 1800
        snapshot.energy[time(offset, 0)] = 600
    }
    func history(today: Double?, days: Int = 14, hour: Int = 14) -> ActivityComparison {
        var history = ActivityComparison(week: week)
        func add(_ day: Int, _ hour: Int, _ kcal: Double) {
            let start = time(day, hour)
            history.add(start: start, end: start.addingTimeInterval(900), kcal: kcal)
        }
        for offset in 1...days {
            add(offset, 9, 260)
            add(offset, 14, 80) // Same clock time is halfway through this bucket.
            add(offset, 18, 260)
        }
        add(15, 9, 4000)
        add(0, 17, 4000)
        add(1, 8, -.infinity)
        add(0, 7, .nan)
        if let today { add(0, hour, today) }
        return history
    }
    func budget(_ history: ActivityComparison, mode: BudgetMode = .dynamic,
                selected: Set<HealthMetric> = HealthMetric.energyMetrics,
                timeOfRead: Date? = nil, day: Date? = nil) -> DailyBudget {
        DailyBudget(base: baseline, mode: mode, day: day ?? now, snapshot: snapshot, selected: selected,
                    read: .ready(history), now: timeOfRead ?? now, calendar: calendar)
    }
    let active = history(today: 500)
    precondition(active.days == 14 && active.typicalSoFar == 300 && active.typicalFullDay == 600)
    let more = budget(active)
    precondition(more.applied.calories == 2400 && more.adjustment == 200)
    precondition(more.projectedActivity == 800 && more.projectedTotal == 2600 && more.measuredResting)
    precondition(more.applied.protein == baseline.protein && more.applied.macroTargets != baseline.macroTargets)
    precondition(more.base == baseline && budget(active).applied == more.applied)
    precondition(budget(active, mode: .fixed).applied == baseline)
    precondition(budget(active, day: time(1, 14)).applied == baseline)
    precondition(budget(active, timeOfRead: time(-1, 14), day: time(-1, 14)).applied == baseline)
    precondition(budget(active, timeOfRead: now.addingTimeInterval(901)).applied == baseline)
    precondition(budget(active, selected: [.restingEnergy]).applied == baseline)
    let noRest = budget(active, selected: [.energy])
    precondition(noRest.resting == 1780 && noRest.adjustment == more.adjustment && !noRest.measuredResting)
    precondition(budget(history(today: 300)).adjustment == 0)
    precondition(budget(history(today: 175)).adjustment == -125)
    precondition(budget(history(today: 0)).adjustment == -300)
    precondition(budget(history(today: nil)).adjustment == 0)
    precondition(budget(history(today: 25, hour: 8)).adjustment == 0)
    precondition(budget(history(today: 500, days: 4)).adjustment == 0)
    precondition(budget(history(today: 500, days: 5)).adjustment == 200)
    precondition(budget(history(today: 99999)).applied == baseline)
    snapshot.pending = [.energy]
    precondition(budget(active).applied == baseline)
    snapshot.pending = []
    snapshot.failed = [.energy]
    precondition(budget(active).applied == baseline)
    snapshot.failed = []
    snapshot.steps[week.today] = 15000
    snapshot.workouts = [HealthWorkout(id: UUID(), start: now, duration: 3600, title: "跑步", source: "Watch")]
    precondition(budget(active).adjustment == 200, "do not double count workouts or steps")
    baseline.calories = 1840
    precondition(budget(history(today: 0)).applied.calories == 1780)
    baseline.customMacros = MacroTargets(carbs: 210, fat: 70)
    precondition(budget(active).applied.macroTargets == baseline.customMacros)
    let suite = "budget-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults)
    try settings.save(baseline)
    precondition(settings.budgetMode == .fixed)
    settings.selectBudget(.dynamic)
    let reopened = AppSettings(defaults: defaults)
    precondition(reopened.budgetMode == .dynamic && reopened.profile == baseline)
    reopened.selectBudget(.fixed)
    precondition(AppSettings(defaults: defaults).budgetMode == .fixed && reopened.profile == baseline)
    baseline.confirmed = false
    precondition(budget(active).applied == baseline)
    print("固定与动态预算、同时段活动、静息下限、无重复累计、授权与跨天回退、模式持久化通过")
}
