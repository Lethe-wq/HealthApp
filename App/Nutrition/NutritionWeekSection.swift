import SwiftData
import SwiftUI
import Charts

struct ReportSection: View {
    let window: TrendWindow
    @EnvironmentObject private var settings: AppSettings
    @Query private var meals: [Meal]
    @Query private var marks: [CompleteDay]
    @State private var showingReport = false

    init(window: TrendWindow) {
        self.window = window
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
        Section {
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
                                    (report.current.complete[date] != nil ? JournalStyle.mint : JournalStyle.apricot))
                                    .frame(height: 7)
                                Text(date.formatted(.dateTime.day())).font(.caption.monospacedDigit())
                            }
                        }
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
                                    Capsule().fill(JournalStyle.mint).frame(width: proxy.size.width * fraction)
                                }
                            }.frame(height: 5)
                            Text("以近 90 天最早的测量日为起点，按近七天均重计算。").font(.caption2)
                        }
                        Text("目标 \(goal.mealNumber(1)) 千克" + (report.current.weight.map {
                            " · 周均重比目标" + ($0 >= goal ? "高" : "低") + " \(abs($0 - goal).mealNumber(2)) 千克"
                        } ?? "")).font(.footnote)
                    }
                }.padding(20).foregroundStyle(.white)
                    .background(JournalStyle.hero, in: RoundedRectangle(cornerRadius: 22))
            }.buttonStyle(.plain).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                .sheet(isPresented: $showingReport) { ReportDetail(report: report) }
        }
        HistoryChart(week: week, totals: days, weights: window.snapshot.dailyWeights, marked: marked)
    }
}

private struct HistoryChart: View {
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
            Text(metric == .weight ? "有测量的 \(series.includedCount) 天，每天取最后一次体重。虚线代表已设置的目标。" :
                    "绿色为完整日（\(series.includedCount) 天），橙色为部分记录。未标记完整的日期不计入均值。")
        }
    }
}

private struct HistoryPlot: View {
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
                            .foregroundStyle(JournalStyle.ink)
                    } else {
                        BarMark(x: .value("日期", point.day, unit: .day), y: .value(unit, point.value))
                            .foregroundStyle(point.included ? JournalStyle.ink : .orange)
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
                ChartCursor(proxy: proxy, selection: $selection, color: JournalStyle.ink) { series.nearest(to: $0)?.value }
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
    @State private var problem: String?
    @State private var task: Task<Void, Never>?
    @State private var confirm = false

    private var input: String {
        let p = settings.profile
        return """
        近七天（含今天）\(report.current.nutritionSummary)
        此前七天\(report.prior.nutritionSummary)
        \(p.confirmed ? "目标 \(p.calories) 千卡、蛋白质 \(p.protein) 克" : "没有设置目标")
        \(health.aiSummary(for: settings.provider) ?? "")
        """
    }

    var body: some View {
        let current = report.current, prior = report.prior
        NavigationStack {
            List {
                Section {
                    Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 14) {
                        GridRow { Text("指标"); Text("近 7 天"); Text("此前"); Text("变化") }.foregroundStyle(.secondary)
                        row("完整日", Double(current.complete.count), Double(prior.complete.count))
                        row("千卡", current.calories, prior.calories)
                        row("蛋白质 g", current.protein, prior.protein)
                        row("体重 kg", current.weight, prior.weight, places: 2)
                        row("步数", current.steps, prior.steps)
                        row("训练次", current.workouts > 0 ? Double(current.workouts) : nil, prior.workouts > 0 ? Double(prior.workouts) : nil)
                    }.font(.footnote.monospacedDigit()).frame(maxWidth: .infinity)
                } header: { Text("近七天（含今天）与此前七天") } footer: {
                    Text("饮食只计算记录完整的日期。体重有 \(current.weighIns) / \(prior.weighIns) 个测量日，步数按可见日平均。训练合并已关联的本机与健康记录。— 表示没有可用记录。")
                }
                Section("核对完整日") {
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
                Section("目标复核") {
                    if let estimate = report.reassessment(profile: settings.profile) {
                        Text("用近七天均重和设置中的个人资料重新估算，参考目标为 \(estimate.calories.mealNumber()) 千卡／天。")
                        if let calories = current.calories {
                            Text("记录完整的日均摄入与参考值相差 \(abs(calories - estimate.calories).mealNumber()) 千卡。").foregroundStyle(.secondary)
                        }
                        Button("查看并确认热量目标") { confirm = true }
                            .confirmationDialog("将每日热量设为 \(estimate.calories.mealNumber()) 千卡？", isPresented: $confirm, titleVisibility: .visible) {
                                Button("确认更新") {
                                    var updated = settings.profile
                                    updated.calories = estimate.calories
                                    if !updated.confirmed { updated.protein = estimate.protein }
                                    updated.confirmed = true
                                    do { try settings.save(updated) } catch { problem = error.localizedDescription }
                                }
                                Button("取消", role: .cancel) {}
                            } message: {
                                Text(settings.profile.confirmed ? "蛋白质目标保持不变。" : "同时设置蛋白质目标 \(estimate.protein.mealNumber()) 克。")
                                Text(settings.profile.customMacros == nil ? "碳水和脂肪将随热量重新估算。" : "自定义碳水和脂肪目标保持不变。")
                            }
                    } else {
                        Text("请在设置中补全可用于估算的成人资料，并在两个七天时段各积累至少 5 个完整记录日、3 个体重测量日。资料不足时保留原目标。").font(.subheadline)
                    }
                }
                Section {
                    if let response {
                        Text(response.message).textSelection(.enabled)
                        AIResponseButton(response: response)
                    }
                    if let problem { Text(problem).foregroundStyle(.secondary) }
                    if task != nil { ProgressView("正在生成周总结…") }
                    Button("生成 AI 周总结", systemImage: "sparkles") { generate() }
                        .disabled(task != nil || current.logged.isEmpty)
                    DisclosureGroup("查看发给\(settings.provider.rawValue)的统计") { Text(input).font(.footnote) }
                } header: { Text("本周回顾") } footer: {
                    Text("仅发送两周饮食统计和营养目标。已允许分享健康摘要时，附加近七天健康摘要。不会自动修改目标。")
                }
            }.navigationTitle("减脂周报").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { dismiss() } }
                .onChange(of: settings.model) { _, _ in clear() }
                .onChange(of: input) { _, _ in clear() }
                .onDisappear { clear() }
        }
    }

    private func mark(_ date: Date, complete: Bool) {
        do { try MealService(context: context, settings: settings).mark(date, complete: complete) }
        catch { problem = "完整日标记未保存。\(error.localizedDescription)" }
    }

    private func row(_ name: String, _ now: Double?, _ before: Double?, places: Int = 0) -> some View {
        GridRow {
            Text(name).gridColumnAlignment(.leading)
            Text(now?.mealNumber(places) ?? "—").bold()
            Text(before?.mealNumber(places) ?? "—")
            if let now, let before {
                Text((now > before ? "+" : "") + (now - before).mealNumber(places))
            } else { Text("—") }
        }
    }

    private func clear() {
        task?.cancel()
        task = nil
        problem = nil
        response = nil
    }

    private func generate() {
        clear()
        let model = settings.model
        let prompt = "用中文写一段简短饮食周报和一个下周可执行的记录建议。区分完整和部分记录，缺失不等于零。不做诊断，不调整热量、不建议节食或补偿运动。不输出 Markdown。\n" + input
        task = Task {
            do {
                let reply = try await AIClient.complete(prompt: prompt, model: model)
                _ = try reply.content
                try Task.checkCancellation()
                response = reply
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            if !Task.isCancelled { task = nil }
        }
    }
}
