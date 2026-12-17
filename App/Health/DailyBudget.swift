import Foundation

/// Reduce HealthKit's cumulative sums in local clock time. Only aggregates survive the query.
struct ActivityComparison {
    static let minimumDays = 5
    let week: HealthWeek
    private var cutoffs: [Date: Date] = [:]
    private var throughNow: [Date: Double] = [:]
    private var allDay: [Date: Double] = [:]
    private(set) var today: Double?
    private(set) var latest: Date?

    init(week: HealthWeek) {
        self.week = week
        for offset in 1...HealthEnergyAverage.windowDays {
            if let cutoff = week.calendar.date(byAdding: .day, value: -offset, to: week.now) {
                cutoffs[week.calendar.startOfDay(for: cutoff)] = cutoff
            }
        }
    }

    mutating func add(start: Date, end: Date, kcal: Double) {
        guard start < week.now, end > start, kcal.isFinite, kcal >= 0 else { return }
        let day = week.calendar.startOfDay(for: start)
        if day == week.today {
            // Today's partial bucket already contains just the energy reported so far.
            today = (today ?? 0) + kcal
            latest = max(latest ?? start, min(end, week.now))
        } else if let cutoff = cutoffs[day] {
            allDay[day, default: 0] += kcal
            guard start < cutoff else { return }
            // Interpolate only the historical bucket containing the current clock time.
            let fraction = min(1, cutoff.timeIntervalSince(start) / end.timeIntervalSince(start))
            throughNow[day, default: 0] += kcal * fraction
        }
    }

    var days: Int { throughNow.count }
    var typicalSoFar: Double? {
        guard days > 0 else { return nil }
        return throughNow.values.reduce(0, +) / Double(days)
    }
    var typicalFullDay: Double? {
        guard days > 0 else { return nil }
        return throughNow.keys.compactMap { allDay[$0] }.reduce(0, +) / Double(days)
    }
}

enum ActivityRead {
    case waiting, failed, ready(ActivityComparison)
}

/// A one-day projection, never written back to the confirmed profile or a backup.
struct DailyBudget {
    let base: PersonalGoals
    let dynamic: Bool
    private(set) var applied: PersonalGoals
    private(set) var activity: ActivityComparison?
    private(set) var resting: Double?
    private(set) var measuredResting = false
    private(set) var note: String?

    var adjustment: Double { applied.calories - base.calories }
    var projectedActivity: Double? {
        guard let activity, let today = activity.today, let usual = activity.typicalSoFar,
              let full = activity.typicalFullDay else { return nil }
        return today + max(0, full - usual)
    }
    var projectedTotal: Double? {
        guard let resting, let projectedActivity else { return nil }
        return resting + projectedActivity
    }

    init(base: PersonalGoals, mode: BudgetMode, day: Date, snapshot: HealthSnapshot,
         selected: Set<HealthMetric>, read: ActivityRead, now: Date = .now, calendar: Calendar = .current) {
        self.base = base
        applied = base
        dynamic = mode == .dynamic && calendar.isDate(day, inSameDayAs: now)
        guard dynamic, base.confirmed else { return }
        guard selected.contains(.energy) else {
            note = "请在「趋势 → 健康数据」开启活动能量。"
            return
        }
        guard !snapshot.pending.contains(.energy) else {
            note = "请在「趋势」完成活动能量授权。"
            return
        }
        guard !snapshot.failed.contains(.energy) else {
            note = "活动能量读取失败，请刷新。"
            return
        }
        switch read {
        case .waiting: note = "正在读取 Apple 健康…"; return
        case .failed: note = "无法读取分时活动能量，请刷新。"; return
        case .ready(let comparison):
            let week = comparison.week
            guard week.today == calendar.startOfDay(for: now), week.today == snapshot.week.today,
                  now >= week.now, now.timeIntervalSince(week.now) < 15 * 60 else {
                note = "活动数据已过期，请刷新。"
                return
            }
            guard let today = comparison.today, let latest = comparison.latest else {
                note = "今天还没有可见的活动能量，请检查同步和读取权限。"
                return
            }
            guard comparison.days >= ActivityComparison.minimumDays, let typical = comparison.typicalSoFar else {
                note = "近 14 天有 \(comparison.days) 天可对比，至少需要 \(ActivityComparison.minimumDays) 天同时段记录。"
                return
            }
            guard (0...10000).contains(today), (0...10000).contains(typical),
                  let full = comparison.typicalFullDay, (0...10000).contains(full) else {
                note = "活动能量读数异常，请核对。"
                return
            }
            guard now.timeIntervalSince(latest) <= 2 * 3600 else {
                note = "近两小时没有新活动记录，请检查设备同步。"
                return
            }
            activity = comparison
            let formula = base.restingEstimate
            if HealthMetric.energyMetrics.isSubset(of: selected),
               let health = HealthEnergyAverage(snapshot: snapshot, through: week), health.hasCoverage {
                resting = health.resting
                measuredResting = true
            } else {
                resting = formula
            }
            // The confirmed baseline already includes habitual activity. Only apply
            // the difference from the same time, never steps, workouts or resting again.
            let difference = (today - typical).rounded()
            let floor = max(formula ?? resting ?? base.calories, base.sex == .male ? 1500 : 1200)
            let minimum = min(base.calories, floor.rounded(.up))
            let target = max(minimum, base.calories + difference)
            var candidate = base
            candidate.calories = target
            guard (1...10000).contains(target), candidate.macroTargets != nil else {
                note = "预算超出可用范围，请核对活动和营养目标。"
                return
            }
            applied = candidate
            if target > base.calories + difference {
                note = formula == nil && resting == nil
                    ? "缺少静息估值，暂不下调。请补全个人资料或开启静息能量。"
                    : "已限制下调幅度，避免低于应用的摄入下限。"
            }
        }
    }
}

private extension PersonalGoals {
    var restingEstimate: Double? {
        guard let age = Int(age), let height = Double(height), let weight = Double(weight) else { return nil }
        return GoalEstimate.make(age: age, height: height, weight: weight, sex: sex,
                                 activity: activity, goal: .maintain)?.resting
    }
}
