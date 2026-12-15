import Charts
import SwiftUI

struct BodyMeasurementsView: View {
    @EnvironmentObject private var health: HealthStore
    @EnvironmentObject private var settings: AppSettings
    let enabled: Set<HealthMetric>

    var body: some View {
        Section {
            ForEach(HealthMetric.bodyMetrics.filter(enabled.contains)) { metric in
                let history = health.snapshot.bodyHistory(for: metric, selected: enabled,
                                                          profileHeight: Double(settings.profile.height))
                if let latest = history.readings.last {
                    NavigationLink {
                        BodyHistoryView(metric: metric)
                    } label: {
                        let source = history.estimatedFrom.map { "按体重和\($0)估算" } ?? "Apple 健康"
                        row(metric, value: latest.value, date: latest.date, source: source)
                    }
                    if metric == .bmi || metric == .bodyFat {
                        BodyTrendChart(metric: metric, history: history)
                    }
                } else {
                    LabeledContent(metric.name, value: "暂无记录")
                }
            }
        } header: {
            Text("身体测量")
        } footer: {
            Text("点指标查看最近 \(BodyHistory.limit) 条记录。折线连接相邻记录，拖动可查看各次数据。体脂率只显示健康中的测量值。")
        }
    }

    private func row(_ metric: HealthMetric, value: Double, date: Date, source: String) -> some View {
        LabeledContent {
            Text("\(value.mealNumber(1))\(metric.unit)").font(.headline).monospacedDigit()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(metric.name)
                Text("\(source) · \(date.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct BodyTrendChart: View {
    let metric: HealthMetric
    let history: BodyHistory
    @State private var selectedDate: Date?
    @Environment(\.colorScheme) private var scheme

    private var color: Color {
        if metric == .bodyFat { return .indigo }
        return scheme == .dark ? .teal : Color(red: 0, green: 0.45, blue: 0.44)
    }

    private var ticks: [Date] {
        guard let start = history.readings.first?.date, let end = history.readings.last?.date else { return [] }
        let span = end.timeIntervalSince(start)
        if span < 60 { return [start] }
        if span < 3 * 86400 { return [start, end] }
        return [start, start.addingTimeInterval(span / 2), end]
    }

    private func tickLabel(_ date: Date) -> String {
        if let first = history.readings.first, let last = history.readings.last,
           Calendar.current.isDate(first.date, inSameDayAs: last.date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month(.twoDigits).day(.twoDigits))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BodyChartHeader(metric: metric, history: history, color: color, selection: $selectedDate)
            Chart {
                ForEach(history.readings) { sample in
                    LineMark(x: .value("测量时间", sample.date), y: .value(metric.name, sample.value))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                        .foregroundStyle(color)
                        .accessibilityHidden(true)
                    PointMark(x: .value("测量时间", sample.date), y: .value(metric.name, sample.value))
                        .symbolSize(28)
                        .foregroundStyle(color)
                        .accessibilityLabel(sample.date.formatted(date: .abbreviated, time: .shortened))
                        .accessibilityValue("\(sample.value.mealNumber(2))\(metric.unit)")
                }
            }
            .chartXScale(range: .plotDimension(startPadding: 6, endPadding: 6))
            .chartYScale(domain: history.valueRange)
            .chartXAxis {
                AxisMarks(values: ticks) { mark in
                    AxisTick()
                    if let date = mark.as(Date.self) {
                        let anchor: UnitPoint = mark.count == 1 ? .top :
                            (mark.index == 0 ? .topLeading : mark.index == mark.count - 1 ? .topTrailing : .top)
                        AxisValueLabel(anchor: anchor) { Text(tickLabel(date)) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { mark in
                    AxisGridLine()
                    if let value = mark.as(Double.self) {
                        AxisValueLabel { Text("\(value.mealNumber(2))\(metric.unit)") }
                    }
                }
            }
            .chartXSelection(value: $selectedDate.snapping { history.nearest(to: $0)?.date })
            .chartOverlay { proxy in
                ChartCursor(proxy: proxy, selection: $selectedDate, color: color) { history.nearest(to: $0)?.value }
            }
            .frame(height: 150)
            .accessibilityLabel("\(metric.name)变化折线图")
            if history.readings.count == 1 {
                Text("再记录一次即可看到变化趋势。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct BodyChartHeader: View {
    let metric: HealthMetric
    let history: BodyHistory
    let color: Color
    @Binding var selection: Date?

    private func change(_ difference: Double) -> String {
        let rounded = (difference * 100).rounded() / 100
        if rounded == 0 { return "与首次持平" }
        let unit = metric == .bodyFat ? " 个百分点" : ""
        return "较首次 \(rounded > 0 ? "+" : "−")\(abs(rounded).mealNumber(2))\(unit)"
    }

    var body: some View {
        let selected = selection.flatMap { history.nearest(to: $0) }
        HStack(alignment: .firstTextBaseline) {
            if let sample = selected {
                Text(sample.date.formatted(date: .abbreviated, time: .shortened))
                Spacer()
                Text("\(sample.value.mealNumber(2))\(metric.unit)").bold().foregroundStyle(color)
            } else if let first = history.readings.first, let last = history.readings.last {
                Text("最近 \(history.readings.count) 次记录")
                Spacer()
                if history.readings.count > 1 {
                    Text(change(last.value - first.value)).bold().foregroundStyle(color)
                }
            }
        }
        .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
        .lineLimit(1).minimumScaleFactor(0.75)
    }
}

private struct BodyHistoryView: View {
    @EnvironmentObject private var health: HealthStore
    @EnvironmentObject private var settings: AppSettings
    let metric: HealthMetric

    var body: some View {
        let history = health.snapshot.bodyHistory(for: metric, selected: health.selected,
                                                  profileHeight: Double(settings.profile.height))
        List {
            if let source = history.estimatedFrom {
                Text("以下 BMI 用每次体重和\(source)统一估算。").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(history.readings.reversed()) { sample in
                LabeledContent(sample.date.formatted(date: .abbreviated, time: .shortened),
                               value: "\(sample.value.mealNumber(2))\(metric.unit)")
            }
        }
        .navigationTitle(metric.name)
    }
}
