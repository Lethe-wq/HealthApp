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
    var nutritionSummary: String {
        let coverage = "完整记录 \(complete.count)/7 天，部分记录 \(logged.count - complete.count) 天"
        guard let calories, let protein else { return coverage + "，无完整日均值" }
        return coverage + "，完整记录日平均 \(calories.rounded()) 千卡、蛋白质 \(protein.rounded()) 克"
    }
}

struct JournalReport {
    let current: PeriodReview
    let prior: PeriodReview

    init(window: TrendWindow, totals: [Date: MealTotals], marked: Set<String>) {
        current = PeriodReview(week: window.week, totals: totals, marked: marked,
                               snapshot: window.snapshot, workouts: window.workouts.count)
        prior = PeriodReview(week: window.previousWeek, totals: totals, marked: marked,
                             snapshot: window.snapshot, workouts: window.previousWorkoutCount)
    }

    func reassessment(profile: PersonalGoals) -> GoalEstimate? {
        guard min(current.complete.count, prior.complete.count) >= 5,
              min(current.weighIns, prior.weighIns) >= 3, let mean = current.weight,
              let age = Int(profile.age), let height = Double(profile.height) else { return nil }
        return GoalEstimate.make(age: age, height: height, weight: mean, sex: profile.sex,
                                 activity: profile.activity, goal: profile.direction)
    }
}
