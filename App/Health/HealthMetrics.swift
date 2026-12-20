import Foundation

enum HealthMetric: String, CaseIterable, Identifiable {
    case steps, energy, restingEnergy, workouts, weight, bmi, bodyFat, leanMass, waist, height
    static let energyMetrics: Set<HealthMetric> = [.restingEnergy, .energy]
    static let bodyMetrics: [HealthMetric] = [.bmi, .bodyFat, .leanMass, .waist, .height]
    var id: Self { self }

    var name: String {
        switch self {
        case .steps: "步数"
        case .energy: "活动能量"
        case .restingEnergy: "静息能量"
        case .workouts: "体能训练"
        case .weight: "体重"
        case .bmi: "身体质量指数（BMI）"
        case .bodyFat: "体脂率"
        case .leanMass: "去脂体重"
        case .waist: "腰围"
        case .height: "身高"
        }
    }

    var unit: String {
        switch self {
        case .bmi: ""
        case .bodyFat: "%"
        case .leanMass, .weight: " 千克"
        case .waist, .height: " 厘米"
        case .steps: " 步"
        case .energy, .restingEnergy: " 千卡"
        case .workouts: " 次"
        }
    }
}

struct BodyReading: Identifiable {
    let id: UUID
    let date: Date
    let value: Double

    init?(id: UUID, date: Date, metric: HealthMetric, rawValue: Double) {
        guard HealthMetric.bodyMetrics.contains(metric), rawValue.isFinite, rawValue > 0 else { return nil }
        // HKUnit.percent() reports a fraction, while the journal displays percentage points.
        if metric == .bodyFat && rawValue > 1 { return nil }
        self.id = id
        self.date = date
        value = metric == .bodyFat ? rawValue * 100 : rawValue
    }
}

// Both charts store samples oldest first. Snap to an actual measurement, not
// every fractional timestamp along the drag. On ties keep the earlier point.
func nearestSample<T>(in samples: [T], to date: Date, time: (T) -> Date) -> T? {
    var low = 0, high = samples.count
    while low < high {
        let middle = low + (high - low) / 2
        if time(samples[middle]) < date { low = middle + 1 }
        else { high = middle }
    }
    if low == 0 { return samples.first }
    if low == samples.count { return samples.last }
    let before = samples[low - 1], after = samples[low]
    return date.timeIntervalSince(time(before)) <= time(after).timeIntervalSince(date) ? before : after
}

struct BodyHistory {
    static let limit = 30
    // Oldest first for Charts. The record list displays the same readings in reverse.
    let readings: [BodyReading]
    let estimatedFrom: String?

    init(_ samples: [BodyReading], through now: Date, estimatedFrom: String? = nil) {
        readings = Array(samples.filter { $0.date <= now }.sorted { $0.date < $1.date }.suffix(Self.limit))
        self.estimatedFrom = estimatedFrom
    }

    func nearest(to date: Date) -> BodyReading? {
        nearestSample(in: readings, to: date, time: { $0.date })
    }

    var valueRange: ClosedRange<Double> {
        let values = readings.map(\.value)
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        let padding = max(0.25, (high - low) * 0.15)
        return max(0, low - padding)...(high + padding)
    }
}

struct WeightReading: Identifiable {
    let id: UUID
    let date: Date
    let kilograms: Double
}

struct HealthWorkout: Identifiable {
    let id: UUID
    let start: Date
    let duration: TimeInterval
    let title: String
    let source: String
}

struct LocalWorkoutRecord: Identifiable {
    let id: UUID
    let start: Date
    let duration: TimeInterval
    let title: String
    let healthID: UUID?
}

enum WeekWorkout: Identifiable {
    enum ID: Hashable {
        case local(UUID), health(UUID)
    }

    case recorded(LocalWorkoutRecord, linked: HealthWorkout?)
    case imported(HealthWorkout)

    var id: ID {
        switch self {
        case .recorded(let session, _): .local(session.id)
        case .imported(let workout): .health(workout.id)
        }
    }

    var local: LocalWorkoutRecord? {
        if case .recorded(let session, _) = self { return session }
        return nil
    }

    var health: HealthWorkout? {
        switch self {
        case .recorded(_, let linked): linked
        case .imported(let workout): workout
        }
    }

    var start: Date {
        switch self {
        case .recorded(let session, _): session.start
        case .imported(let workout): workout.start
        }
    }

    var title: String {
        switch self {
        case .recorded(let session, _): session.title
        case .imported(let workout): workout.title
        }
    }

    var duration: TimeInterval {
        switch self {
        case .recorded(let session, _): session.duration
        case .imported(let workout): workout.duration
        }
    }
}

struct HealthWeek {
    let calendar: Calendar
    let now: Date
    let days: [Date]

    init(now: Date = .now, calendar: Calendar = .current) {
        self.now = now
        self.calendar = calendar
        let today = calendar.startOfDay(for: now)
        days = (-6...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    var firstDay: Date { days[0] }
    var today: Date { days[days.count - 1] }

    func workouts(local: [LocalWorkoutRecord], health: [HealthWorkout]) -> [WeekWorkout] {
        // Only an in-window local session may consume an in-window HealthKit workout.
        // A linked pair can straddle midnight at the start of the week.
        let visible = health.filter { $0.start >= firstDay && $0.start <= now }
        var unpaired = Dictionary(visible.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sessions = local.filter { $0.start >= firstDay && $0.start <= now }.map { session in
            WeekWorkout.recorded(session, linked: session.healthID.flatMap { unpaired.removeValue(forKey: $0) })
        }
        let all = sessions + unpaired.values.map(WeekWorkout.imported)
        return all.sorted { $0.start > $1.start }
    }
}

/// Average both components over exactly the same local dates. Today is still accruing.
struct HealthEnergyAverage {
    static let windowDays = 14
    let resting: Double
    let active: Double
    let recentDays: Int
    let previousDays: Int

    var days: Int { recentDays + previousDays }
    var total: Double { resting + active }
    var hasCoverage: Bool { min(recentDays, previousDays) >= 5 }

    init?(snapshot: HealthSnapshot, through week: HealthWeek) {
        guard snapshot.readableTypes(in: HealthMetric.energyMetrics) == HealthMetric.energyMetrics,
              snapshot.week.today == week.today else { return nil }
        var basal = 0.0, activity = 0.0
        var recent = 0, previous = 0
        for offset in 1...Self.windowDays {
            guard let day = week.calendar.date(byAdding: .day, value: -offset, to: week.today),
                  let rest = snapshot.restingEnergy[day], rest.isFinite, rest > 0,
                  let active = snapshot.energy[day], active.isFinite, active >= 0 else { continue }
            basal += rest
            activity += active
            if offset <= 7 { recent += 1 } else { previous += 1 }
        }
        let count = Double(recent + previous)
        guard count > 0, (basal + activity).isFinite else { return nil }
        resting = basal / count
        active = activity / count
        recentDays = recent
        previousDays = previous
    }
}

enum MetricResult {
    case steps([Date: Double]), energy([Date: Double]), resting([Date: Double])
    case weights([WeightReading]), workouts([HealthWorkout]), body(HealthMetric, [BodyReading])
    case pending(HealthMetric), failed(HealthMetric, String), empty
}

struct HealthSnapshot {
    let week: HealthWeek
    var steps: [Date: Double] = [:]
    var energy: [Date: Double] = [:]
    var restingEnergy: [Date: Double] = [:]
    var workouts: [HealthWorkout] = []
    var weights: [WeightReading] = []
    var bodyReadings: [HealthMetric: [BodyReading]] = [:]
    var failed: Set<HealthMetric> = []
    // These types still need the system prompt. A completed prompt does not
    // tell us whether read access was granted.
    var pending: Set<HealthMetric> = []

    mutating func apply(_ result: MetricResult) {
        switch result {
        case .steps(let values): steps = values
        case .energy(let values): energy = values
        case .resting(let values): restingEnergy = values
        case .weights(let values): weights = values
        case .workouts(let values): workouts = values
        case .body(let type, let values): bodyReadings[type] = values
        case .pending(let type): pending.insert(type)
        case .failed(let type, _): failed.insert(type)
        case .empty: break
        }
    }

    func readableTypes(in selection: Set<HealthMetric>) -> Set<HealthMetric> {
        selection.subtracting(pending).subtracting(failed)
    }

    func emptyTypes(in selection: Set<HealthMetric>) -> Set<HealthMetric> {
        readableTypes(in: selection).filter { metric in
            switch metric {
            case .steps: steps.isEmpty
            case .energy: energy.isEmpty
            case .restingEnergy: restingEnergy.isEmpty
            case .workouts: workouts.isEmpty
            case .weight: weights.isEmpty
            case .bmi, .bodyFat, .leanMass, .waist, .height:
                bodyReadings[metric, default: []].isEmpty
            }
        }
    }

    init(week: HealthWeek = HealthWeek()) { self.week = week }

    func bodyHistory(for metric: HealthMetric, selected: Set<HealthMetric>, profileHeight: Double?) -> BodyHistory {
        let enabled = readableTypes(in: selected)
        guard enabled.contains(metric) else { return BodyHistory([], through: week.now) }
        let recorded = BodyHistory(bodyReadings[metric] ?? [], through: week.now)
        // Never join measured BMI values and estimates into one line.
        guard metric == .bmi, recorded.readings.isEmpty, enabled.contains(.weight) else { return recorded }
        let measured = enabled.contains(.height) ? bodyReadings[.height]?
            .filter { $0.date <= week.now && (100...240).contains($0.value) }
            .max { $0.date < $1.date }?.value : nil
        guard let height = measured ?? profileHeight, (100...240).contains(height) else { return recorded }
        let squaredHeight = pow(height / 100, 2)
        let start = week.calendar.date(byAdding: .day, value: -29, to: week.today)!
        let estimates = weights.filter { $0.date >= start }.compactMap { weight in
            BodyReading(id: weight.id, date: weight.date, metric: .bmi, rawValue: weight.kilograms / squaredHeight)
        }
        return BodyHistory(estimates, through: week.now, estimatedFrom: measured == nil ? "设置中的身高" : "健康中的身高")
    }

    /// Use the last real measurement for each local day, giving every observed day equal weight.
    var dailyWeights: [Date: Double] {
        var latest: [Date: WeightReading] = [:]
        for reading in weights where reading.kilograms.isFinite && reading.kilograms > 0 && reading.date <= week.now {
            let day = week.calendar.startOfDay(for: reading.date)
            if let previous = latest[day], previous.date >= reading.date { continue }
            latest[day] = reading
        }
        return latest.mapValues(\.kilograms)
    }

    func weightAverage(ending day: Date, daily: [Date: Double]) -> (value: Double, days: Int)? {
        let samples = (-6...0).compactMap { offset -> Double? in
            guard let date = week.calendar.date(byAdding: .day, value: offset, to: day),
                  let value = daily[date], value.isFinite, value > 0 else { return nil }
            return value
        }
        guard !samples.isEmpty else { return nil }
        return (samples.reduce(0, +) / Double(samples.count), samples.count)
    }

    /// The model receives aggregates only, with missing observations omitted.
    func summary(selected: Set<HealthMetric>, share: Bool, now: Date = .now) -> String? {
        guard share, now >= week.now, now.timeIntervalSince(week.now) < 15 * 60,
              week.calendar.isDate(now, inSameDayAs: week.now) else { return nil }
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.timeZone = week.calendar.timeZone
        date.dateFormat = "yyyy-MM-dd"

        var parts: [String] = []
        let allowed = readableTypes(in: selected)
        if allowed.contains(.steps), let average = activityAverage(steps, unit: "步", singleDayBand: 100) {
            parts.append("日均步数 \(average)")
        }
        if allowed.contains(.energy), let average = activityAverage(energy, unit: "千卡", singleDayBand: 10) {
            parts.append("日均活动能量 \(average)")
        }
        if allowed.contains(.workouts) {
            let visible = workouts.filter { $0.start >= week.firstDay && $0.start <= week.now }
            let count = Set(visible.map(\.id)).count
            if count > 0 { parts.append("Apple 健康可见训练 \(count) 次") }
        }
        if allowed.contains(.weight) {
            let daily = dailyWeights
            let days = week.days.filter { daily[$0] != nil }
            if let first = days.first, let last = days.last, first != last,
               let startWeight = daily[first], let endWeight = daily[last] {
                let change = String(format: "%+.1f", locale: Locale(identifier: "en_US_POSIX"), endWeight - startWeight)
                parts.append("体重变化 \(change) 千克（\(date.string(from: first)) 至 \(date.string(from: last))，\(days.count)/7 天有测量）")
            }
        }
        guard !parts.isEmpty else { return nil }
        return "统计日期 \(date.string(from: week.firstDay)) 至 \(date.string(from: week.today))（当日截至读取时）。" + parts.joined(separator: "；")
    }

    private func activityAverage(_ daily: [Date: Double], unit: String, singleDayBand: Double) -> String? {
        let values = week.days.compactMap { daily[$0] }.filter { $0.isFinite && $0 >= 0 }
        guard !values.isEmpty else { return nil }
        let mean = values.reduce(0) { $0 + $1 / Double(values.count) }
        let format = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0))
        let amount: String
        if values.count == 1 {
            // A one-day average reveals the raw total. Disclose only its band.
            let lower = floor(mean / singleDayBand) * singleDayBand
            amount = "\(lower.formatted(format))–\((lower + singleDayBand - 1).formatted(format))"
        } else {
            amount = mean.formatted(format)
        }
        return "\(amount) \(unit)（\(values.count)/7 天有记录）"
    }
}
