import Foundation
import Combine
import HealthKit

@MainActor
final class HealthStore: ObservableObject {
    private static let selectionKey = "healthReadTypes"

    @Published private(set) var selected: Set<HealthMetric>
    @Published private(set) var snapshot = HealthSnapshot()
    @Published private(set) var budgetActivity: ActivityRead = .waiting
    @Published private(set) var isLoading = false
    @Published private(set) var isRequesting = false
    @Published private(set) var message: String?

    let available = HKHealthStore.isHealthDataAvailable()
    private lazy var store = HKHealthStore()
    private var generation = UUID()
    private var isForeground = true

    init() {
        let stored = UserDefaults.standard.stringArray(forKey: Self.selectionKey) ?? []
        selected = Set(stored.compactMap(HealthMetric.init(rawValue:)))
    }

    func aiSummary(for provider: AIProvider) -> String? {
        guard isForeground, !isLoading else { return nil }
        return snapshot.summary(selected: selected, share: UserDefaults.standard.bool(forKey: provider.summaryKey))
    }

    func invalidate() {
        isForeground = false
        clearSnapshot()
    }

    private func clearSnapshot() {
        generation = UUID()
        snapshot = HealthSnapshot()
        budgetActivity = .waiting
        isLoading = false
        message = nil
    }

    func requestAccess(_ choices: Set<HealthMetric>) async {
        guard !isRequesting else { return }
        clearSnapshot()
        selected = choices
        UserDefaults.standard.set(choices.map(\.rawValue), forKey: Self.selectionKey)
        guard available, !choices.isEmpty else { return }
        guard isForeground else { return }
        isRequesting = true
        var requestError: String?
        do {
            try await store.requestAuthorization(toShare: [], read: Set(choices.map(\.objectType)))
        } catch {
            requestError = Self.explanation(error, requesting: true)
        }
        isRequesting = false
        if isForeground { await refresh(requestError: requestError) }
    }

    func refresh() async {
        guard isForeground else { return }
        await refresh(requestError: nil)
    }

    func becomeActive() async {
        isForeground = true
        await refresh()
    }

    func budget(for day: Date, settings: AppSettings) -> DailyBudget {
        DailyBudget(base: settings.profile, mode: settings.budgetMode, day: day,
                    snapshot: snapshot, selected: selected, read: available ? budgetActivity : .failed)
    }

    /// Owned by a foreground SwiftUI task. A mode switch, refresh, permission change
    /// or background transition invalidates in-flight results.
    func monitorBudget(enabled: Bool) async {
        guard !Task.isCancelled else { return }
        budgetActivity = .waiting
        guard enabled, available, isForeground, selected.contains(.energy),
              snapshot.readableTypes(in: selected).contains(.energy) else { return }
        let token = generation
        while !Task.isCancelled && token == generation && isForeground {
            let result: ActivityRead
            do {
                result = .ready(try await activityComparison(week: HealthWeek()))
            } catch {
                result = .failed
            }
            guard !Task.isCancelled, token == generation, isForeground else { return }
            budgetActivity = result
            do { try await Task.sleep(for: .seconds(300)) } catch { return }
        }
    }

    private func activityComparison(week: HealthWeek) async throws -> ActivityComparison {
        let start = week.calendar.date(byAdding: .day, value: -HealthEnergyAverage.windowDays, to: week.today)!
        let window = HKQuery.predicateForSamples(withStart: start, end: week.now, options: [])
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.activeEnergyBurned), predicate: window),
            options: .cumulativeSum, anchorDate: week.today, intervalComponents: DateComponents(minute: 15)
        )
        let collection = try await query.result(for: store)
        var comparison = ActivityComparison(week: week)
        collection.enumerateStatistics(from: start, to: week.now) { interval, _ in
            guard let sum = interval.sumQuantity() else { return }
            comparison.add(start: interval.startDate, end: interval.endDate,
                           kcal: sum.doubleValue(for: .kilocalorie()))
        }
        return comparison
    }

    private func refresh(requestError: String?) async {
        clearSnapshot()
        guard available, !selected.isEmpty, !isRequesting else { return }
        let token = generation
        isLoading = true
        var next = HealthSnapshot()
        var issue = requestError
        let week = next.week
        let metrics = HealthMetric.allCases.filter(selected.contains)
        // Bound simultaneous HealthKit reads. Only the parent mutates the snapshot.
        for start in stride(from: 0, to: metrics.count, by: 3) {
            guard generation == token else { return }
            await withTaskGroup(of: MetricResult.self) { group in
                for metric in metrics.dropFirst(start).prefix(3) {
                    group.addTask { await self.read(metric, week: week, token: token) }
                }
                for await result in group {
                    next.apply(result)
                    if case .failed(_, let reason) = result { issue = issue ?? reason }
                }
            }
        }
        guard generation == token else { return }
        isLoading = false
        if !Task.isCancelled {
            snapshot = next
            message = issue
        }
    }

    // Loading a past report must not replace the live snapshot or change sharing permissions.
    func reportSnapshot(for week: HealthWeek) async -> HealthSnapshot {
        var result = HealthSnapshot(week: week)
        guard available, isForeground, !isRequesting else { return result }
        let token = generation
        for metric in [HealthMetric.weight, .steps, .workouts] where selected.contains(metric) {
            let value = await read(metric, week: week, token: token, weightDays: 14)
            guard token == generation, !Task.isCancelled, isForeground else { return HealthSnapshot(week: week) }
            result.apply(value)
        }
        return result
    }

    private func read(_ metric: HealthMetric, week: HealthWeek, token: UUID, weightDays: Int = 90) async -> MetricResult {
        guard !Task.isCancelled, generation == token else { return .empty }
        let status = try? await store.statusForAuthorizationRequest(toShare: [], read: [metric.objectType])
        guard !Task.isCancelled, generation == token else { return .empty }
        if status == .shouldRequest { return .pending(metric) }
        do {
            switch metric {
            case .steps: return .steps(try await totals(.stepCount, unit: .count(), week: week))
            case .energy: return .energy(try await totals(.activeEnergyBurned, unit: .kilocalorie(), week: week))
            case .restingEnergy: return .resting(try await totals(.basalEnergyBurned, unit: .kilocalorie(), week: week))
            case .weight: return .weights(try await weights(week: week, days: weightDays))
            case .workouts: return .workouts(try await workouts(week: week))
            case .bmi, .bodyFat, .leanMass, .waist, .height:
                return .body(metric, try await bodyReadings(metric, now: week.now))
            }
        } catch {
            switch (error as? HKError)?.code {
            case .errorNoData: return .empty
            case .errorAuthorizationNotDetermined: return .pending(metric)
            default: return .failed(metric, Self.explanation(error, requesting: false))
            }
        }
    }

    private static func explanation(_ error: Error, requesting: Bool) -> String {
        switch (error as? HKError)?.code {
        case .errorUserCanceled: return "系统授权已取消，可以重新申请。"
        case .errorDatabaseInaccessible: return "健康数据库暂时锁定，请解锁手机后刷新。"
        case .errorHealthDataRestricted: return "这台设备限制了健康数据访问，请检查设备管理设置。"
        case .errorHealthDataUnavailable: return "此设备的 Apple 健康服务不可用。"
        default:
            let action = requesting ? "无法完成系统授权" : "健康查询失败"
            return "\(action)（错误码 \((error as NSError).code)）。请重试或在「健康」App 中检查权限。"
        }
    }

    private func totals(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, week: HealthWeek) async throws -> [Date: Double] {
        let type = HKQuantityType(identifier)
        // Energy comparisons need 14 *past* days in addition to today's live chart.
        let oldest = identifier == .stepCount ? -13 : -HealthEnergyAverage.windowDays
        let start = week.calendar.date(byAdding: .day, value: oldest, to: week.today)!
        let window = HKQuery.predicateForSamples(withStart: start, end: week.now, options: [])
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: window),
            options: .cumulativeSum, anchorDate: week.firstDay, intervalComponents: DateComponents(day: 1)
        )
        let collection = try await query.result(for: store)
        var result: [Date: Double] = [:]
        for offset in oldest...0 {
            guard let day = week.calendar.date(byAdding: .day, value: offset, to: week.today) else { continue }
            if let value = collection.statistics(for: day)?.sumQuantity()?.doubleValue(for: unit),
               value.isFinite, value >= 0 {
                result[day] = value
            }
        }
        return result
    }

    private func weights(week: HealthWeek, days: Int) async throws -> [WeightReading] {
        let start = week.calendar.date(byAdding: .day, value: 1 - days, to: week.today)!
        let window = HKQuery.predicateForSamples(withStart: start, end: week.now, options: .strictStartDate)
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.bodyMass), predicate: window)],
                                            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)])
        return try await query.result(for: store).compactMap { sample in
            let kg = sample.quantity.doubleValue(for: .gramUnit(with: .kilo))
            guard kg.isFinite, kg > 0 else { return nil }
            return WeightReading(id: sample.uuid, date: sample.startDate, kilograms: kg)
        }
    }

    private func bodyReadings(_ metric: HealthMetric, now: Date) async throws -> [BodyReading] {
        guard let type = metric.objectType as? HKQuantityType else { return [] }
        let unit: HKUnit
        switch metric {
        case .bmi: unit = .count()
        case .bodyFat: unit = .percent()
        case .leanMass: unit = .gramUnit(with: .kilo)
        case .height, .waist: unit = .meterUnit(with: .centi)
        default: return []
        }
        // Some measurements (notably height) are recorded very infrequently.
        let window = HKQuery.predicateForSamples(withStart: nil, end: now, options: .strictEndDate)
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: type, predicate: window)],
                                           sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: BodyHistory.limit)
        return try await query.result(for: store).compactMap { sample in
            BodyReading(id: sample.uuid, date: sample.startDate, metric: metric,
                        rawValue: sample.quantity.doubleValue(for: unit))
        }
    }

    private func workouts(week: HealthWeek) async throws -> [HealthWorkout] {
        let start = week.calendar.date(byAdding: .day, value: -7, to: week.firstDay)!
        let window = HKQuery.predicateForSamples(withStart: start, end: week.now, options: .strictStartDate)
        let query = HKSampleQueryDescriptor(predicates: [.workout(window)],
                                            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)])
        return try await query.result(for: store).compactMap { workout in
            guard workout.duration.isFinite, workout.duration >= 0, workout.endDate <= week.now else { return nil }
            return HealthWorkout(id: workout.uuid, start: workout.startDate, duration: workout.duration,
                                 title: workout.workoutActivityType.displayTitle, source: workout.sourceRevision.source.name)
        }
    }
}

private extension HealthMetric {
    var objectType: HKObjectType {
        switch self {
        case .steps: HKQuantityType(.stepCount)
        case .energy: HKQuantityType(.activeEnergyBurned)
        case .restingEnergy: HKQuantityType(.basalEnergyBurned)
        case .workouts: HKObjectType.workoutType()
        case .weight: HKQuantityType(.bodyMass)
        case .bmi: HKQuantityType(.bodyMassIndex)
        case .bodyFat: HKQuantityType(.bodyFatPercentage)
        case .leanMass: HKQuantityType(.leanBodyMass)
        case .waist: HKQuantityType(.waistCircumference)
        case .height: HKQuantityType(.height)
        }
    }
}

private extension HKWorkoutActivityType {
    var displayTitle: String {
        switch self {
        case .traditionalStrengthTraining, .functionalStrengthTraining: "力量训练"
        case .running: "跑步"
        case .walking: "步行"
        case .cycling: "骑行"
        case .swimming: "游泳"
        case .highIntensityIntervalTraining: "高强度间歇训练"
        case .yoga: "瑜伽"
        case .rowing: "划船"
        case .hiking: "徒步"
        case .elliptical: "椭圆机"
        case .mixedCardio: "混合有氧"
        case .coreTraining: "核心训练"
        case .pilates: "普拉提"
        default: "体能训练"
        }
    }
}
