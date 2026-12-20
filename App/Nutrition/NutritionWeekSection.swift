import SwiftData
import SwiftUI
import Charts

struct ReportSection: View {
    @Environment(\.journalStyle) private var style
    let window: TrendWindow
    let overview: Bool
    @EnvironmentObject private var settings: AppSettings
    @Query private var meals: [Meal]
    @Query private var marks: [CompleteDay]
    @State private var cache = MealTotalsCache()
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
        let days = cache.totals(meals, calendar: week.calendar)
        let marked = Set(marks.map(\.key))
        let report = JournalReport(window: window, totals: days, marked: marked)
        if overview {
            weeklyCard(report)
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
            NutritionReview(window: window, report: report, days: days, marked: marked)
        }
        MaintenanceComparisonSection(report: report)
    }

    private func weeklyCard(_ report: JournalReport) -> some View {
        Section {
            Button { showingReport = true } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("减脂周报").font(.headline)
                        Spacer()
                        Label("查看", systemImage: "arrow.up.right").font(.subheadline.bold())
                    }
                    if let change = report.weightChange {
                        Text("周均体重" + (abs(change) < 0.005 ? "持平" :
                            (change < 0 ? "下降 " : "上升 ") + abs(change).mealNumber(2) + " 千克"))
                            .font(.title2.bold()).monospacedDigit()
                    } else {
                        Text("近 7 天 · \(report.current.complete.count) 天饮食记完整").font(.title3.bold())
                    }
                    Text(WeeklyGoalStatus(report: report, profile: settings.profile).summary)
                        .font(.subheadline.weight(.medium)).foregroundStyle(style.highlight)
                    if report.weightChange != nil {
                        Text(report.current.coverage).font(.footnote)
                    } else {
                        Text("称重 \(report.current.weighIns) 天 · 前一期 \(report.prior.weighIns) 天，需各满 3 天才能对比。").font(.footnote)
                    }
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white)
                .background(style.hero, in: RoundedRectangle(cornerRadius: 22))
            }
            .accessibilityIdentifier("weeklyReport").buttonStyle(.plain)
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            .sheet(isPresented: $showingReport) { ReportDetail() }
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

    private var rolling: [WeightMean] {
        var segment = 0
        return ((1 - period)...0).compactMap { offset in
            guard let day = week.calendar.date(byAdding: .day, value: offset, to: week.today),
                  let average = ReviewMetrics.movingMean(on: day, weights: weights, calendar: week.calendar) else {
                segment += 1
                return nil
            }
            return WeightMean(id: day, average: average, segment: segment)
        }
    }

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
                            targetWeight: settings.profile.targetWeight, rolling: metric == .weight ? rolling : [])
                    .id("\(period)-\(metric.rawValue)")
            }
        } header: { Text("长期趋势") } footer: {
            if metric == .weight {
                Text("有测量的 \(series.includedCount) 天，散点为当天最后一次体重，实线为截至当日七天内可见测量的均值，缺测不补零。虚线为目标。")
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

private struct WeightMean: Identifiable {
    let id: Date
    let average: Double
    let segment: Int
}

private struct HistoryPlot: View {
    @Environment(\.journalStyle) private var style
    let series: HistorySeries
    let unit: String
    let isWeight: Bool
    let targetWeight: Double?
    var rolling: [WeightMean] = []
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
                ForEach(rolling) { point in
                    LineMark(x: .value("日期", point.id, unit: .day), y: .value("七日均重", point.average),
                             series: .value("连续区间", point.segment))
                        .foregroundStyle(style.comparison).lineStyle(StrokeStyle(lineWidth: 2.5))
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
