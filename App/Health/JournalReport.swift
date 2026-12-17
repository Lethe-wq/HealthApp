import Foundation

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
