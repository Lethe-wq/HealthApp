import Foundation

// Keep only immutable, photo-free values from the visible window. A changed blob
// is decoded once, while moving a meal only changes its calendar bucket.
final class MealTotalsCache {
    private var entries: [UUID: (Data, MealTotals)] = [:]

    func totals(_ meals: [Meal], calendar: Calendar) -> [Date: MealTotals] {
        var next: [UUID: (Data, MealTotals)] = [:]
        var days: [Date: MealTotals] = [:]
        for meal in meals where meal.confirmed {
            let bytes = meal.encodedPortions
            let total: MealTotals
            if let cached = entries[meal.id], cached.0 == bytes {
                total = cached.1
            } else {
                let entry = MealLog.Entry(meal)
                guard entry.counted else { continue }
                total = entry.totals
            }
            next[meal.id] = (bytes, total)
            days[calendar.startOfDay(for: meal.date), default: MealTotals([])].add(total)
        }
        entries = next
        return days
    }
}

struct EnergyComparison {
    struct Point: Identifiable {
        let id: Date
        let intake: Double
        let spent: Double
    }
    let start: Date
    let days: [Point]

    init(week: HealthWeek, totals: [Date: MealTotals], marked: Set<String>, snapshot: HealthSnapshot) {
        start = week.calendar.date(byAdding: .day, value: -7, to: week.today)!
        guard snapshot.week.today == week.today,
              snapshot.readableTypes(in: HealthMetric.energyMetrics) == HealthMetric.energyMetrics else {
            days = []
            return
        }
        days = (-7 ... -1).compactMap { offset in
            guard let day = week.calendar.date(byAdding: .day, value: offset, to: week.today),
                  marked.contains(MealAdviceContext.localDate(day, timeZone: week.calendar.timeZone)),
                  let intake = totals[day]?.energy, let active = snapshot.energy[day], active >= 0,
                  let resting = snapshot.restingEnergy[day], resting > 0, (active + resting).isFinite else { return nil }
            return Point(id: day, intake: intake, spent: active + resting)
        }
    }
}

struct ReviewMetrics {
    let proteinDays: Int
    let metProtein: Int
    let plannedLoss: Double?

    init(week: HealthWeek, complete: [Date: MealTotals], targets: [String: DayTarget]) {
        let pairs = week.days.map { day in
            (complete[day], targets[MealAdviceContext.localDate(day, timeZone: week.calendar.timeZone)])
        }
        let hits = pairs.compactMap { total, target -> Bool? in
            guard let total, let target else { return nil }
            return total.protein >= target.protein
        }
        proteinDays = hits.count
        metProtein = hits.filter { $0 }.count
        let rates = pairs.compactMap { $0.1?.weeklyLoss }
        plannedLoss = rates.count == 7 ? rates.reduce(0, +) / 7 : nil
    }

    static func movingMean(on day: Date, weights: [Date: Double], calendar: Calendar) -> Double? {
        let samples = (-6...0).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: day).flatMap { weights[$0] }
        }
        guard !samples.isEmpty else { return nil }
        return samples.reduce(0, +) / Double(samples.count)
    }
}

struct HistorySeries {
    struct Point: Identifiable {
        let day: Date
        let center: Date
        let value: Double
        let included: Bool
        var id: Date { day }
    }

    let points: [Point]
    let includedCount: Int
    let mean: Double?
    let domain: ClosedRange<Date>

    init(week: HealthWeek, period: Int, marked: Set<String>, isWeight: Bool, value: (Date) -> Double?) {
        let calendar = week.calendar
        let start = calendar.date(byAdding: .day, value: 1 - period, to: week.today)!
        let end = calendar.date(byAdding: .day, value: 1, to: week.today)!
        domain = start...end
        var samples: [Point] = []
        var sum = 0.0, count = 0
        var day = start
        while day < end {
            let next = calendar.date(byAdding: .day, value: 1, to: day)!
            if let number = value(day) {
                let included = isWeight || marked.contains(MealAdviceContext.localDate(day, timeZone: calendar.timeZone))
                if included { sum += number; count += 1 }
                // Day marks sit at the center of the local day, including 23/25-hour days.
                let center = day.addingTimeInterval(next.timeIntervalSince(day) / 2)
                samples.append(Point(day: day, center: center, value: number, included: included))
            }
            day = next
        }
        points = samples
        includedCount = count
        mean = count > 0 ? sum / Double(count) : nil
    }

    func nearest(to date: Date) -> Point? {
        nearestSample(in: points, to: date, time: { $0.center })
    }
}

/// Both the list and the report use the same local cutoff. The snapshot's
/// timestamp describes the HealthKit read and must not advance with the UI.
struct TrendWindow {
    let week: HealthWeek
    let previousWeek: HealthWeek
    let snapshot: HealthSnapshot
    let workouts: [WeekWorkout]
    let previousWorkoutCount: Int

    init(snapshot: HealthSnapshot, local: [LocalWorkoutRecord], now: Date = .now, calendar: Calendar = .current) {
        self.snapshot = snapshot
        week = HealthWeek(now: now, calendar: calendar)
        previousWeek = HealthWeek(now: week.firstDay.addingTimeInterval(-0.001), calendar: calendar)
        workouts = week.workouts(local: local, health: snapshot.workouts)
        previousWorkoutCount = previousWeek.workouts(local: local, health: snapshot.workouts).count
    }
}

struct PeriodReview {
    let days: [Date]
    let logged: [Date: MealTotals]
    let complete: [Date: MealTotals]
    let weight: Double?
    let weighIns: Int
    let steps: Double?
    let workouts: Int

    var calories: Double? { mean(\.energy) }
    var protein: Double? { mean(\.protein) }

    private func mean(_ key: KeyPath<MealTotals, Double>) -> Double? {
        guard !complete.isEmpty else { return nil }
        return complete.values.reduce(0) { $0 + $1[keyPath: key] } / Double(complete.count)
    }

    init(week: HealthWeek, totals: [Date: MealTotals], marked: Set<String>,
         snapshot: HealthSnapshot, workouts: Int) {
        let dates = week.days
        days = dates
        logged = totals.filter { dates.contains($0.key) }
        complete = logged.filter { marked.contains(MealAdviceContext.localDate($0.key, timeZone: week.calendar.timeZone)) }
        let average = snapshot.weightAverage(ending: week.today, daily: snapshot.dailyWeights)
        weight = average?.value
        weighIns = average?.days ?? 0
        let samples = dates.compactMap { snapshot.steps[$0] }
        steps = samples.isEmpty ? nil : samples.reduce(0, +) / Double(samples.count)
        self.workouts = workouts
    }

    // HealthKit aggregates are appended separately, only with the existing opt-in.
    var coverage: String {
        "完整记录 \(complete.count)/7 天，部分记录 \(logged.count - complete.count) 天"
    }

    var nutritionSummary: String {
        guard let calories, let protein else { return coverage + "，无完整日均值" }
        return coverage + "，完整记录日平均 \(calories.rounded().formatted(.number.grouping(.never))) 千卡、蛋白质 \(protein.rounded().formatted(.number.grouping(.never))) 克"
    }
}

struct JournalReport {
    let current: PeriodReview
    let prior: PeriodReview
    let energyTrend: EnergyTrend?
    let healthEnergy: HealthEnergyAverage?

    init(window: TrendWindow, totals: [Date: MealTotals], marked: Set<String>) {
        healthEnergy = HealthEnergyAverage(snapshot: window.snapshot, through: window.week)
        energyTrend = EnergyTrend.measure(window: window, totals: totals, marked: marked)
        current = PeriodReview(week: window.week, totals: totals, marked: marked,
                               snapshot: window.snapshot, workouts: window.workouts.count)
        prior = PeriodReview(week: window.previousWeek, totals: totals, marked: marked,
                             snapshot: window.snapshot, workouts: window.previousWorkoutCount)
    }

    var canCompareNutrition: Bool { min(current.complete.count, prior.complete.count) >= 5 }

    // The comparison stays useful before two full weeks of food records are available.
    var recentWeight: Double? { current.weighIns >= 3 ? current.weight : nil }

    func formulaEstimate(profile: PersonalGoals) -> GoalEstimate? {
        guard let weight = recentWeight ?? Double(profile.weight), let age = Int(profile.age),
              let height = Double(profile.height) else { return nil }
        return GoalEstimate.make(age: age, height: height, weight: weight, sex: profile.sex,
                                 activity: profile.activity, goal: .maintain)
    }

    func reassessment(profile: PersonalGoals) -> GoalEstimate? {
        guard canCompareNutrition,
              min(current.weighIns, prior.weighIns) >= 3, let mean = current.weight,
              let age = Int(profile.age), let height = Double(profile.height) else { return nil }
        if profile.usesWeeklyGoal && energyTrend == nil { return nil }
        return GoalEstimate.make(age: age, height: height, weight: mean, sex: profile.sex,
                                 activity: profile.activity, goal: profile.direction,
                                 weeklyLossKg: profile.weeklyLossKg, targetWeight: profile.targetWeight,
                                 trend: profile.usesWeeklyGoal ? energyTrend : nil,
                                 healthMaintenance: healthEnergy.flatMap { $0.hasCoverage ? $0.total : nil },
                                 customLimits: profile.customDeficitLimits)
    }
}

extension EnergyTrend {
    /// Use consecutive seven-day blocks ending today. Never bridge a missing week.
    static func measure(window: TrendWindow, totals: [Date: MealTotals], marked: Set<String>) -> Self? {
        let snapshot = window.snapshot
        guard snapshot.readableTypes(in: [.weight]).contains(.weight) else { return nil }
        let week = window.week
        let weights = snapshot.dailyWeights
        var readings: [(day: Int, kg: Double)] = []
        var intake: [(day: Int, kcal: Double)] = []
        var weeks = 0
        for block in 0..<4 {
            var samples: [(Int, Double)] = []
            var complete: [(Int, Double)] = []
            for offset in 0..<7 {
                // Calendar offsets, not elapsed seconds, also work on DST transitions.
                let day = -(block * 7 + offset)
                guard let date = week.calendar.date(byAdding: .day, value: day, to: week.today) else { return nil }
                if let mass = weights[date] {
                    guard (30...300).contains(mass) else { return nil }
                    samples.append((day, mass))
                }
                if let energy = totals[date]?.energy, (1...10000).contains(energy),
                   marked.contains(MealAdviceContext.localDate(date, timeZone: week.calendar.timeZone)) {
                    complete.append((day, energy))
                }
            }
            guard samples.count >= 3, complete.count >= 5 else { break }
            // The latest mean feeds the formula, so even a single gross
            // measurement error can skew the estimate despite a robust slope.
            let masses = samples.map { $0.1 }.sorted()
            guard let low = masses.first, let high = masses.last, high <= low * 1.10 else { return nil }
            weeks += 1
            readings.append(contentsOf: samples)
            intake.append(contentsOf: complete)
        }
        guard weeks >= 2, let newest = readings.first, let oldest = readings.last else { return nil }

        // Median of pairwise slopes over at least seven days limits the
        // influence of isolated weigh-ins. Positive slopes here denote loss.
        var rates: [Double] = []
        for (index, newer) in readings.enumerated() {
            for older in readings.dropFirst(index + 1) {
                let days = newer.day - older.day
                if days >= 7 { rates.append((older.kg - newer.kg) * 7 / Double(days)) }
            }
        }
        guard rates.count >= 3 else { return nil }
        rates.sort()
        let median = (rates[(rates.count - 1) / 2] + rates[rates.count / 2]) / 2
        let span = oldest.day..<newest.day
        let matched = intake.filter { span.contains($0.day) }
        guard matched.count * 7 >= span.count * 5 else { return nil }
        let mean = matched.reduce(0.0) { $0 + $1.kcal } / Double(matched.count)
        return Self(weeks: weeks, intakeDays: matched.count, weighIns: readings.count,
                    meanIntake: mean, lossPerWeek: median)
    }
}

/// A rolling seven-day period. Store the actual closing day so saved reports don't
/// shift by a day every midnight. The current period always stops at the live time.
struct ReportPeriod {
    let week: HealthWeek
    let today: Date
    var isCurrent: Bool { today == week.today }
    var key: String { MealAdviceContext.localDate(week.today, timeZone: week.calendar.timeZone) }

    init(ending: Date?, now: Date = .now, calendar: Calendar = .current) {
        today = calendar.startOfDay(for: now)
        let last = min(today, calendar.startOfDay(for: ending ?? now))
        let next = calendar.date(byAdding: .day, value: 1, to: last)!
        week = HealthWeek(now: min(now, next.addingTimeInterval(-0.001)), calendar: calendar)
    }

    func shifted(_ weeks: Int) -> Date {
        min(today, week.calendar.date(byAdding: .day, value: weeks * 7, to: week.today)!)
    }

    static func date(for key: String, calendar: Calendar = .current) -> Date? {
        let fields = key.split(separator: "-").compactMap { Int($0) }
        guard fields.count == 3 else { return nil }
        var iso = Calendar(identifier: .gregorian)
        iso.timeZone = calendar.timeZone
        guard let date = iso.date(from: DateComponents(year: fields[0], month: fields[1], day: fields[2])),
              MealAdviceContext.localDate(date, timeZone: iso.timeZone) == key else { return nil }
        return date
    }
}

enum WeekMetric: String, CaseIterable {
    case calories = "热量", protein = "蛋白质"
    var unit: String { self == .calories ? "千卡" : "克" }
}

struct ReportDay: Identifiable {
    let id: Date
    let total: MealTotals?
    let complete: Bool
    let target: DayTarget?
    let weight: Double?

    func value(_ metric: WeekMetric) -> Double? {
        metric == .calories ? total?.energy : total?.protein
    }

    func goal(_ metric: WeekMetric) -> Double? {
        metric == .calories ? target?.calories : target?.protein
    }

    func difference(_ metric: WeekMetric) -> Double? {
        guard complete, let amount = value(metric), let target = goal(metric) else { return nil }
        return amount - target
    }

    var status: String { total == nil ? "未记录" : (complete ? "完整" : "部分记录") }
}

extension JournalReport {
    var weightChange: Double? {
        guard min(current.weighIns, prior.weighIns) >= 3,
              let now = current.weight, let before = prior.weight else { return nil }
        return now - before
    }
}

struct WeekReview {
    let period: ReportPeriod
    let report: JournalReport
    let days: [ReportDay]
    let weights: [Date: Double]
    let metrics: ReviewMetrics
    let profile: PersonalGoals

    init(period: ReportPeriod, snapshot: HealthSnapshot, local: [LocalWorkoutRecord],
         totals: [Date: MealTotals], marked: Set<String>, targets: [String: DayTarget], currentProfile: PersonalGoals) {
        self.period = period
        let week = period.week
        let window = TrendWindow(snapshot: snapshot, local: local, now: week.now, calendar: week.calendar)
        let report = JournalReport(window: window, totals: totals, marked: marked)
        self.report = report
        let weights = snapshot.dailyWeights
        self.weights = weights
        days = week.days.map { date in
            ReportDay(id: date, total: report.current.logged[date], complete: report.current.complete[date] != nil,
                      target: targets[MealAdviceContext.localDate(date, timeZone: week.calendar.timeZone)], weight: weights[date])
        }
        metrics = ReviewMetrics(week: week, complete: report.current.complete, targets: targets)
        if period.isCurrent {
            profile = currentProfile
        } else {
            // No fallback to today's profile, budget or preferences in a historical report.
            profile = targets[period.key]?.applying(to: PersonalGoals(), baseOnly: true) ?? PersonalGoals()
        }
    }

    var plannedLoss: Double? { metrics.plannedLoss ?? (period.isCurrent ? profile.weeklyLossKg : nil) }
    var budgetDeltas: [Double] { days.compactMap { $0.difference(.calories) } }
    var proteinShortfalls: [ReportDay] { days.filter { ($0.difference(.protein) ?? 0) < 0 } }

    func focus(_ metric: WeekMetric) -> Date {
        if metric == .protein, let shortfall = proteinShortfalls.last { return shortfall.id }
        return days.last(where: \.complete)?.id ?? days.last(where: { $0.total != nil })?.id ?? period.week.today
    }

    var recordGap: String? {
        let a = report.current, b = report.prior
        if a.logged.isEmpty { return period.isCurrent ? "在「今天」确认餐食，记全后再标为完整。" : "这七天没有已确认的餐食。" }
        if a.complete.count < 5 { return "本期还差 \(5 - a.complete.count) 个完整饮食日，暂不比较两期摄入。" }
        if b.complete.count < 5 { return "前一期还差 \(5 - b.complete.count) 个完整饮食日，暂不比较两期摄入。" }
        return nil
    }

    var nutritionContext: String {
        report.current.nutritionSummary + "。前一期" + report.prior.nutritionSummary + "。"
    }
}
