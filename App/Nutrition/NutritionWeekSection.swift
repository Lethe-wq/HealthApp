import SwiftData
import SwiftUI
import Charts

struct ReportSection: View {
    @Environment(\.journalStyle) private var style
    let window: TrendWindow
    let overview: Bool
    @Environment(\.dynamicTypeSize) private var size
    @EnvironmentObject private var settings: AppSettings
    @Query private var meals: [Meal]
    @Query private var marks: [CompleteDay]
    @State private var showingReport = false

    init(window: TrendWindow, overview: Bool) {
        self.window = window
        self.overview = overview
        let week = window.week
        let start = week.calendar.date(byAdding: .day, value: -89, to: week.today)!
        let end = week.calendar.date(byAdding: .day, value: 1, to: week.today)!
        _meals = Query(filter: #Predicate<Meal> { $0.confirmed && $0.date >= start && $0.date < end })
    }

    var body: some View {
        let week = window.week
        let days = MealTotals.byDay(meals, calendar: week.calendar)
        let marked = Set(marks.map(\.key))
        let report = JournalReport(window: window, totals: days, marked: marked)
        if overview {
            weeklyCard(report, days: days)
            Section("近七天") {
                if let calories = report.current.calories {
                    LabeledContent("完整日均摄入", value: "\(calories.mealNumber()) 千卡")
                } else {
                    Text("在「今天」标记完整日后，可查看日均摄入。").foregroundStyle(.secondary)
                }
                if !report.current.logged.isEmpty {
                    let series = HistorySeries(week: week, period: 7, marked: marked, isWeight: false) { days[$0]?.energy }
                    HistoryPlot(series: series, unit: "千卡", isWeight: false, targetWeight: nil)
                    Text("橙色表示部分记录，仅完整日计入均值。").font(.caption).foregroundStyle(.secondary)
                }
                if let weight = report.current.weight {
                    LabeledContent("平均体重", value: "\(weight.mealNumber(2)) 千克")
                }
                if let steps = report.current.steps {
                    LabeledContent("日均步数", value: "\(steps.mealNumber()) 步")
                }
                LabeledContent("训练", value: "\(report.current.workouts) 次")
            }
        } else {
            HistoryChart(week: week, totals: days, weights: window.snapshot.dailyWeights, marked: marked)
        }
        MaintenanceComparisonSection(report: report)
    }

    private func weeklyCard(_ report: JournalReport, days: [Date: MealTotals]) -> some View {
        let week = window.week
        return Section {
            Button { showingReport = true } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("减脂周报").font(.title2.bold())
                        Spacer()
                        Label("查看", systemImage: "arrow.up.right").font(.subheadline.bold())
                    }
                    Text("近 7 天 · \(report.current.complete.count) 天完整 · \(report.current.logged.count - report.current.complete.count) 天部分记录")
                        .font(.subheadline)
                    HStack(spacing: 5) {
                        ForEach(week.days, id: \.self) { date in
                            VStack(spacing: 7) {
                                Capsule().fill(days[date] == nil ? Color.white.opacity(0.18) :
                                    (report.current.complete[date] != nil ? style.highlight : style.apricot))
                                    .frame(height: 7)
                                if !size.isAccessibilitySize {
                                    Text(date.formatted(.dateTime.day())).font(.caption.monospacedDigit())
                                }
                            }
                        }
                    }
                    if size.isAccessibilitySize {
                        Text("\(week.firstDay.formatted(.dateTime.month().day())) 至 \(week.today.formatted(.dateTime.month().day()))")
                            .font(.caption)
                    }
                    if let goal = settings.profile.targetWeight {
                        Divider().overlay(.white.opacity(0.25))
                        if let first = window.snapshot.dailyWeights.min(by: { $0.key < $1.key })?.value,
                           let mean = report.current.weight, abs(first - goal) > 0.01 {
                            let fraction = max(0, min(1, (mean - first) / (goal - first)))
                            HStack {
                                Text("起点 \(first.mealNumber(1)) 千克")
                                Spacer()
                                Text("进度 \((fraction * 100).mealNumber())%")
                            }.font(.caption.monospacedDigit())
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(.white.opacity(0.22))
                                    Capsule().fill(style.highlight).frame(width: proxy.size.width * fraction)
                                }
                            }.frame(height: 5)
                            Text("以近 90 天最早的测量日为起点，按近七天均重计算。").font(.caption2)
                        }
                        Text("目标 \(goal.mealNumber(1)) 千克" + (report.current.weight.map {
                            " · 周均重比目标" + ($0 >= goal ? "高" : "低") + " \(abs($0 - goal).mealNumber(2)) 千克"
                        } ?? "")).font(.footnote)
                    }
                }.padding(20).foregroundStyle(.white)
                    .background(style.hero, in: RoundedRectangle(cornerRadius: 22))
            }.accessibilityIdentifier("weeklyReport").buttonStyle(.plain).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                .sheet(isPresented: $showingReport) { ReportDetail(report: report) }
        }
    }
}

private struct HistoryChart: View {
    @Environment(\.journalStyle) private var style
    enum Metric: String, CaseIterable { case calories = "热量", protein = "蛋白质", carbs = "碳水", fat = "脂肪", weight = "体重" }
    let week: HealthWeek
    let totals: [Date: MealTotals]
    let weights: [Date: Double]
    let marked: Set<String>
    @EnvironmentObject private var settings: AppSettings
    @State private var metric: Metric = .calories
    @State private var period = 7

    private var unit: String { metric == .weight ? "千克" : metric == .calories ? "千卡" : "克" }
    private func value(_ date: Date) -> Double? {
        switch metric {
        case .weight: weights[date]
        case .calories: totals[date]?.energy
        case .protein: totals[date]?.protein
        case .carbs: totals[date]?.carbs
        case .fat: totals[date]?.fat
        }
    }
    var body: some View {
        let series = HistorySeries(week: week, period: period, marked: marked,
                                   isWeight: metric == .weight, value: value)
        Section {
            Picker("时间范围", selection: $period) {
                ForEach([7,30,90], id: \.self) { Text("\($0) 天").tag($0) }
            }.pickerStyle(.segmented)
            Picker("指标", selection: $metric) {
                ForEach(Metric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if let mean = series.mean {
                LabeledContent(metric == .weight ? "测量日均重" : "完整记录日均\(metric.rawValue)") {
                    Text("\(mean.mealNumber(1)) \(unit)").bold()
                }
            }
            if series.points.isEmpty {
                Text(metric == .weight ? "暂无可见体重，请在「健康数据」选择体重并授权。" : "确认餐食后可查看这个时段的趋势。")
                    .foregroundStyle(.secondary)
            } else {
                HistoryPlot(series: series, unit: unit, isWeight: metric == .weight,
                            targetWeight: settings.profile.targetWeight)
                    .id("\(period)-\(metric.rawValue)")
            }
        } header: { Text("长期趋势") } footer: {
            if metric == .weight {
                Text("有测量的 \(series.includedCount) 天，每天取最后一次体重。虚线代表已设置的目标。")
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Label("完整日（\(series.includedCount) 天）", systemImage: "circle.fill").foregroundStyle(style.ink)
                        Label { Text("部分记录") } icon: { Image(systemName: "circle.fill").foregroundStyle(.orange) }
                    }
                    Text("未标记完整的日期不计入均值。")
                }
            }
        }
    }
}

private struct HistoryPlot: View {
    @Environment(\.journalStyle) private var style
    let series: HistorySeries
    let unit: String
    let isWeight: Bool
    let targetWeight: Double?
    @State private var selection: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                ForEach(series.points) { point in
                    if isWeight {
                        PointMark(x: .value("日期", point.day, unit: .day), y: .value(unit, point.value))
                            .foregroundStyle(style.ink)
                    } else {
                        BarMark(x: .value("日期", point.day, unit: .day), y: .value(unit, point.value))
                            .foregroundStyle(point.included ? style.ink : .orange)
                            .cornerRadius(3)
                    }
                }
                if isWeight, let targetWeight {
                    RuleMark(y: .value("目标", targetWeight)).foregroundStyle(.orange)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4,4]))
                }
            }
            .chartXScale(domain: series.domain)
            .chartYScale(domain: .automatic(includesZero: !isWeight))
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.month().day()) } }
            .chartXSelection(value: $selection.snapping { series.nearest(to: $0)?.center })
            .chartOverlay { proxy in
                ChartCursor(proxy: proxy, selection: $selection, color: style.ink) { series.nearest(to: $0)?.value }
            }
            .frame(height: 166).padding(.vertical, 6)
            HistoryReadout(series: series, unit: unit, selection: $selection)
        }
    }
}

private struct HistoryReadout: View {
    let series: HistorySeries
    let unit: String
    @Binding var selection: Date?

    var body: some View {
        Group {
            if let selection, let point = series.nearest(to: selection) {
                Text("\(point.day.formatted(.dateTime.month().day())) · \(point.value.mealNumber(1)) \(unit)")
            } else {
                Text("拖动图表查看数值").foregroundStyle(.secondary)
            }
        }.font(.footnote.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
    }
}

private struct ReportDetail: View {
    let report: JournalReport
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var health: HealthStore
    @Environment(\.dismiss) private var dismiss
    @State private var response: AIResponse?
    @State private var review: WeeklyAdvice.Reply?
    @State private var checkingDays = false
    @State private var problem: String?
    @State private var task: Task<Void, Never>?

    private var advice: WeeklyAdvice {
        WeeklyAdvice(report: report, profile: settings.profile,
                     health: report.canCompareNutrition ? health.aiSummary(for: settings.provider) : nil)
    }

    var body: some View {
        let current = report.current, prior = report.prior
        NavigationStack {
            List {
                Section {
                    if let currentWeight = current.weight, let priorWeight = prior.weight {
                        let change = currentWeight - priorWeight
                        Text(abs(change) < 0.005 ? "两周平均体重持平" :
                            "周均体重比此前七天\(change > 0 ? "高" : "低") \(abs(change).mealNumber(2)) 千克")
                            .font(.headline)
                    } else {
                        Text(current.coverage).font(.headline)
                    }
                    Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 14) {
                        GridRow { Text("指标"); Text("近 7 天"); Text("此前"); Text("变化") }.foregroundStyle(.secondary)
                        row("完整日", Double(current.complete.count), Double(prior.complete.count))
                        row("千卡", current.calories, prior.calories, compare: report.canCompareNutrition)
                        row("蛋白质 g", current.protein, prior.protein, compare: report.canCompareNutrition)
                        row("体重 kg", current.weight, prior.weight, places: 2)
                        row("步数", current.steps, prior.steps)
                        row("训练次", current.workouts > 0 ? Double(current.workouts) : nil, prior.workouts > 0 ? Double(prior.workouts) : nil)
                    }.font(.footnote.monospacedDigit()).frame(maxWidth: .infinity)
                } header: { Text("近七天（含今天）与此前七天") } footer: {
                    Text("饮食只计算完整日，两期各满 5 个完整日后显示变化。体重有 \(current.weighIns) / \(prior.weighIns) 个测量日，步数按可见日平均。训练合并已关联的本机与健康记录。— 表示没有可用记录。")
                }
                Section {
                    if let review {
                        reviewRow("记录覆盖", advice.coverage)
                        reviewRow("饮食变化", advice.comparison)
                        reviewRow("关键发现", review.finding)
                        reviewRow("下周行动", review.action)
                    }
                    if let response { AIResponseButton(response: response) }
                    if let problem { Text(problem).foregroundStyle(.secondary) }
                    if task != nil { ProgressView("正在生成周总结…") }
                    Button("生成 AI 周总结", systemImage: "sparkles") { generate() }
                        .disabled(task != nil || current.logged.isEmpty)
                    DisclosureGroup("查看发给\(settings.provider.rawValue)的统计") { Text(advice.prompt.input).font(.footnote) }
                } header: { Text("本周回顾") } footer: {
                    Text(report.canCompareNutrition
                         ? "发送两周饮食统计和营养目标。仅在已允许时附加近七天健康摘要。不会自动修改目标。"
                         : "两个时段各需至少 5 个完整日才能生成饮食对比。本次只发送记录天数，不附加摄入均值、目标或健康摘要。")
                }
                Section {
                    DisclosureGroup("核对完整日", isExpanded: $checkingDays) {
                        ForEach((prior.days + current.days).reversed(), id: \.self) { date in
                            let period = current.days.contains(date) ? current : prior
                            if let total = period.logged[date] {
                                Toggle(isOn: Binding(get: { period.complete[date] != nil },
                                                     set: { mark(date, complete: $0) })) {
                                    Text("\(date.formatted(.dateTime.month().day())) · \(total.energy.mealNumber()) 千卡")
                                }
                            }
                        }
                        if current.logged.isEmpty && prior.logged.isEmpty { Text("请先在今天页确认餐食。") }
                    }
                }
                MaintenanceComparisonSection(report: report)
                CalorieReviewSection(report: report)
            }.journalForm().navigationTitle("减脂周报").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { dismiss() } }
                .onChange(of: settings.model) { _, _ in clear() }
                .onChange(of: advice.prompt.input) { _, _ in clear() }
                .onDisappear { clear() }
        }
    }

    private func reviewRow(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.subheadline.bold())
            Text(text).font(.subheadline).textSelection(.enabled)
        }
    }

    private func mark(_ date: Date, complete: Bool) {
        do { try MealService(context: context, settings: settings).mark(date, complete: complete) }
        catch { problem = "完整日标记未保存。\(error.localizedDescription)" }
    }

    private func row(_ name: String, _ now: Double?, _ before: Double?, places: Int = 0, compare: Bool = true) -> some View {
        GridRow {
            Text(name).gridColumnAlignment(.leading)
            Text(now?.mealNumber(places) ?? "—").bold()
            Text(before?.mealNumber(places) ?? "—")
            if compare, let now, let before {
                Text((now > before ? "+" : "") + (now - before).mealNumber(places))
            } else { Text("—") }
        }
    }

    private func clear() {
        task?.cancel()
        task = nil
        problem = nil
        response = nil
        review = nil
    }

    private func generate() {
        clear()
        let model = settings.model
        let prompt = advice.prompt
        task = Task {
            do {
                let reply = try await AIClient.complete(prompt: prompt, model: model)
                try Task.checkCancellation()
                if advice.prompt.input == prompt.input && settings.model == model {
                    response = reply
                    review = try WeeklyAdvice.decode(reply.content)
                }
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            if !Task.isCancelled { task = nil }
        }
    }
}
