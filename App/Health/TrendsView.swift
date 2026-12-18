import SwiftUI
import SwiftData
import Charts

enum TrendTab: String, CaseIterable {
    case overview = "总览", food = "饮食", body = "身体", activity = "活动"
}

struct TrendsView: View {
    @State private var tab = TrendTab.overview
    @Environment(\.journalStyle) private var style
    @EnvironmentObject private var health: HealthStore
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<GymSession> { $0.endedAt != nil }, sort: \GymSession.startedAt, order: .reverse)
    private var sessions: [GymSession]
    @State private var showAccess = false
    @State private var metric: HealthMetric = .steps
    @State private var linking: LocalWorkoutRecord?
    @State private var saveError: String?

    private var queryable: Set<HealthMetric> {
        guard health.available, !health.isRequesting, !health.isLoading else { return [] }
        return health.snapshot.readableTypes(in: health.selected)
    }

    private func names(_ metrics: Set<HealthMetric>) -> String {
        HealthMetric.allCases.filter(metrics.contains).map(\.name).joined(separator: "、")
    }

    var body: some View {
        let local = sessions.map {
            LocalWorkoutRecord(id: $0.id, start: $0.startedAt, duration: $0.durationSeconds,
                               title: $0.title, healthID: $0.healthKitUUID)
        }
        let window = TrendWindow(snapshot: health.snapshot, local: local)
        NavigationStack {
            List {
                if tab == .overview || tab == .food {
                    ReportSection(window: window, overview: tab == .overview)
                }
                if tab == .body {
                    if queryable.contains(.weight) { weightSection }
                    if !queryable.isDisjoint(with: HealthMetric.bodyMetrics) {
                        BodyMeasurementsView(enabled: queryable)
                    }
                }
                if tab == .activity {
                    if !queryable.isDisjoint(with: [.steps, .energy, .restingEnergy]) { activitySection }
                    workoutSection(window.workouts)
                }
                accessStatus
            }
            .id(tab)
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("趋势分类", selection: $tab) {
                    ForEach(TrendTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 8).background(style.paper)
            }
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden).background(style.paper)
            .navigationTitle("趋势").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if health.available && !needsConnection {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("健康数据") { showAccess = true }.disabled(health.isRequesting)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if health.isLoading || health.isRequesting {
                        ProgressView().accessibilityLabel("正在读取健康数据")
                    } else if health.available && !needsConnection {
                        Button { Task { await health.refresh() } } label: {
                            Label("刷新健康数据", systemImage: "arrow.clockwise")
                        }
                    }
                }
            }
            .refreshable { await health.refresh() }
            .modifier(HealthAccessPresenter(isPresented: $showAccess))
            .sheet(item: $linking) { local in
                linkSheet(local)
            }
            .alert("无法保存训练关联", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("好") { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
        }
    }

    private var relevantMetrics: Set<HealthMetric> {
        switch tab {
        case .body: return Set(HealthMetric.bodyMetrics).union([.weight])
        case .activity: return [.steps, .energy, .restingEnergy, .workouts]
        case .overview: return Set(HealthMetric.allCases)
        case .food: return []
        }
    }

    private var needsConnection: Bool {
        !relevantMetrics.isEmpty && health.selected.isDisjoint(with: relevantMetrics)
    }

    @ViewBuilder private var accessStatus: some View {
        if needsConnection {
            if health.available {
                Section {
                    Button { showAccess = true } label: {
                        Label("选择健康数据", systemImage: "heart.fill")
                    }.disabled(health.isRequesting)
                } footer: {
                    Text("按需从 Apple 健康读取体重、身体测量或活动记录。")
                }
            } else {
                Section { Label("此设备无法读取 Apple 健康数据。", systemImage: "heart.slash") }
            }
        }
        if health.isRequesting || health.isLoading {
            ProgressView(health.isRequesting ? "正在等待系统授权…" : "正在读取 Apple 健康…")
        } else if !health.snapshot.pending.isEmpty {
            Section("待完成授权") {
                Text("\(names(health.snapshot.pending))尚未完成系统授权。请在系统页面选择要允许的项目，并完成所有确认步骤。")
                Button("继续 Apple 健康授权") {
                    Task { await health.requestAccess(health.selected) }
                }
            }
        }
        if let message = health.message {
            Section {
                if !health.snapshot.failed.isEmpty {
                    Text("\(names(health.snapshot.failed))读取失败")
                }
                Text(message).foregroundStyle(.secondary)
                Button("重新检查") { Task { await health.refresh() } }
            }
        }
        let empty = health.snapshot.emptyTypes(in: queryable.intersection(relevantMetrics))
        if !empty.isEmpty && tab != .overview {
            Text("\(names(empty))暂无可见记录。请在「健康」App 中检查读取权限与可见时间范围。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var activitySection: some View {
        let metrics = [HealthMetric.steps, .energy, .restingEnergy].filter(queryable.contains)
        let active = metrics.contains(metric) ? metric : metrics.first ?? .steps
        let values = active == .steps ? health.snapshot.steps :
            (active == .energy ? health.snapshot.energy : health.snapshot.restingEnergy)
        let unit = active == .steps ? "步" : "千卡"
        let week = health.snapshot.week
        return Section("近七天活动与能量") {
            if metrics.count > 1 {
                Picker("活动指标", selection: Binding(get: { active }, set: { metric = $0 })) {
                    ForEach(metrics) { Text($0.name).tag($0) }
                }.pickerStyle(.segmented)
            }
            HStack(alignment: .firstTextBaseline) {
                Text("今日\(active.name)")
                Spacer()
                if let today = values[week.today] {
                    Text("\(today.formatted(.number.precision(.fractionLength(0)))) \(unit)").bold().monospacedDigit()
                } else {
                    Text("暂无记录").foregroundStyle(.secondary)
                }
            }
            if week.days.contains(where: { values[$0] != nil }) {
                HealthWeekChart(week: week, values: values, unit: unit, metricName: active.name)
            }
        }
    }

    private var weightSection: some View {
        let snapshot = health.snapshot
        let daily = snapshot.dailyWeights
        let average = snapshot.weightAverage(ending: snapshot.week.today, daily: daily)
        return Section {
            if let average {
                LabeledContent("七日平均") {
                    Text("\(average.value.formatted(.number.precision(.fractionLength(1)))) 千克").bold()
                }
                Text("近七天有 \(average.days) 天测量，每天取最后一次体重。")
                    .font(.footnote).foregroundStyle(.secondary)
                if let priorEnd = snapshot.week.calendar.date(byAdding: .day, value: -7, to: snapshot.week.today),
                   let prior = snapshot.weightAverage(ending: priorEnd, daily: daily) {
                    let change = average.value - prior.value
                    LabeledContent("此前七天均重（\(prior.days) 天）", value: "\(prior.value.mealNumber(2)) 千克")
                    LabeledContent("两周均重差", value: "\(change > 0 ? "+" : "")\(change.mealNumber(2)) 千克")
                    if min(prior.days, average.days) < 3 {
                        Text("测量天数较少，均值差可能受单次波动影响。").font(.caption).foregroundStyle(.secondary)
                    }
                }
                let averages = Dictionary(uniqueKeysWithValues: snapshot.week.days.compactMap { day -> (Date, Double)? in
                    guard daily[day] != nil, let trend = snapshot.weightAverage(ending: day, daily: daily) else { return nil }
                    return (day, trend.value)
                })
                HealthWeekChart(week: snapshot.week, values: daily, unit: "千克", averages: averages)
                Text("圆点是当天体重，线段和菱形是截至当天的七日均值。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("近七天暂无体重记录").foregroundStyle(.secondary)
            }
            NavigationLink("近 90 天测量记录（\(snapshot.weights.count)）") { WeightHistoryView() }
        } header: {
            Text("体重趋势")
        }
    }

    private func workoutSection(_ events: [WeekWorkout]) -> some View {
        let occupied = Set(sessions.compactMap(\.healthKitUUID))
        let canLink = health.snapshot.workouts.contains { $0.start >= health.snapshot.week.firstDay && !occupied.contains($0.id) }
        let minutes = events.map(\.duration).filter { $0.isFinite && $0 >= 0 }.reduce(0, +) / 60
        return Section {
            if events.isEmpty {
                Text(queryable.contains(.workouts) ? "近七天暂无可见训练" : "近七天暂无本机训练记录").foregroundStyle(.secondary)
            } else {
                LabeledContent("合计", value: "\(events.count) 次 · \(minutes.formatted(.number.precision(.fractionLength(0)))) 分钟")
                ForEach(events) { event in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(event.title).font(.headline)
                            Spacer()
                            Text("\((event.duration / 60).formatted(.number.precision(.fractionLength(0)))) 分钟")
                        }
                        Text(event.start.formatted(date: .abbreviated, time: .shortened))
                            .font(.subheadline)
                        Text(sourceLabel(event)).font(.caption).foregroundStyle(.secondary)
                        if let local = event.local {
                            if local.healthID != nil {
                                Button("解除关联") { updateLink(localID: local.id, healthID: nil) }
                                    .buttonStyle(.borderless).font(.subheadline)
                            } else if canLink {
                                Button("关联同一次健康训练") { linking = local }
                                    .buttonStyle(.borderless).font(.subheadline)
                            }
                        }
                    }.padding(.vertical, 3)
                }
            }
        } header: {
            Text("近七天训练")
        } footer: {
            if events.contains(where: { $0.local != nil && $0.health != nil }) {
                Text("已关联的训练按一次统计，时长采用本机训练计时。")
            }
        }
    }

    private func sourceLabel(_ event: WeekWorkout) -> String {
        if let remote = event.health {
            let source = "Apple 健康 · \(remote.source)"
            return event.local == nil ? source : "本机记录 + \(source)"
        }
        return event.local?.healthID == nil ? "本机记录" : "本机记录 · 已关联的健康记录当前不可见"
    }

    private func linkCandidates(for local: LocalWorkoutRecord) -> [HealthWorkout] {
        let occupied = Set(sessions.compactMap(\.healthKitUUID))
        return health.snapshot.workouts.filter { $0.start >= health.snapshot.week.firstDay && !occupied.contains($0.id) }
            .sorted { abs($0.start.timeIntervalSince(local.start)) < abs($1.start.timeIntervalSince(local.start)) }
    }

    private func linkSheet(_ local: LocalWorkoutRecord) -> some View {
        NavigationStack {
            List {
                Section {
                    Text(local.title)
                    Text(local.start.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                } header: { Text("本机训练") }
                Section("选择同一次训练") {
                    let candidates = linkCandidates(for: local)
                    if candidates.isEmpty {
                        Text("暂无可关联的健康记录").foregroundStyle(.secondary)
                    }
                    ForEach(candidates) { candidate in
                        Button {
                            linking = nil
                            updateLink(localID: local.id, healthID: candidate.id)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(candidate.title).font(.headline)
                                Text("\(candidate.start.formatted(date: .abbreviated, time: .shortened)) · \((candidate.duration / 60).formatted(.number.precision(.fractionLength(0)))) 分钟")
                                Text(candidate.source).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("关联训练")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { linking = nil } }
            }
        }
    }

    private func updateLink(localID: UUID, healthID: UUID?) {
        guard let session = sessions.first(where: { $0.id == localID }) else { return }
        if let healthID {
            guard health.snapshot.workouts.contains(where: { $0.id == healthID }),
                  !sessions.contains(where: { $0.healthKitUUID == healthID && $0.id != localID }) else {
                saveError = "健康记录已更新，请刷新后重新选择。"
                return
            }
        }
        let previous = session.healthKitUUID
        session.healthKitUUID = healthID
        do { try context.save() } catch {
            session.healthKitUUID = previous
            saveError = "无法保存到本机，请重试。"
        }
    }
}

struct HealthWeekChart: View {
    @Environment(\.journalStyle) private var style
    let week: HealthWeek
    let values: [Date: Double]
    let unit: String
    var averages: [Date: Double]? = nil
    var metricName: String = "活动"

    // Separate the line series at missing days so Charts cannot bridge an unmeasured interval.
    private func segment(for day: Date) -> Int {
        week.days.prefix { $0 < day }.filter { values[$0] == nil }.count
    }

    var body: some View {
        Chart(week.days, id: \.self) { day in
            if let value = values[day] {
                if let averages {
                    PointMark(x: .value("日期", day, unit: .day), y: .value(unit, value))
                        .symbolSize(54)
                        .foregroundStyle(style.tint)
                    if let mean = averages[day] {
                        LineMark(x: .value("日期", day, unit: .day), y: .value("七日均值", mean),
                                 series: .value("连续测量区间", segment(for: day)))
                            .foregroundStyle(style.comparison)
                            .symbol(.diamond)
                            .symbolSize(27)
                    }
                } else {
                    BarMark(x: .value("日期", day, unit: .day), y: .value(unit, value))
                        .cornerRadius(4)
                }
            }
        }
        .foregroundStyle(style.tint)
        .chartXScale(domain: week.firstDay...(week.calendar.date(byAdding: .day, value: 1, to: week.today)!))
        .chartXAxis {
            AxisMarks(values: week.days) { _ in AxisValueLabel(format: .dateTime.day(), centered: true) }
        }
        .chartYScale(domain: .automatic(includesZero: averages == nil))
        .frame(height: 145)
        .accessibilityLabel(averages != nil ? "近七天体重" : "近七天\(metricName)")
    }
}

private struct WeightHistoryView: View {
    @EnvironmentObject private var health: HealthStore

    var body: some View {
        List {
            if health.snapshot.weights.isEmpty {
                Text("暂无可读取的体重记录").foregroundStyle(.secondary)
            }
            ForEach(health.snapshot.weights) { weight in
                LabeledContent(weight.date.formatted(date: .abbreviated, time: .shortened),
                               value: "\(weight.kilograms.formatted(.number.precision(.fractionLength(1)))) 千克")
            }
        }
        .navigationTitle("近 90 天体重")
    }
}
