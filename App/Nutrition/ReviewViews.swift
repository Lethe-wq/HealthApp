import SwiftUI
import Charts

struct NutritionReview: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.journalStyle) private var style
    let window: TrendWindow
    let report: JournalReport
    let days: [Date: MealTotals]
    let marked: Set<String>

    var body: some View {
        let summary = ReviewMetrics(week: window.week, complete: report.current.complete, targets: settings.targets)
        Section {
            NavigationLink { JournalCalendar() } label: {
                Label("记录日历", systemImage: "calendar").foregroundStyle(style.ink)
            }.accessibilityLabel("记录日历")
            if summary.proteinDays > 0 {
                let fraction = Double(summary.metProtein) / Double(summary.proteinDays)
                VStack(alignment: .leading, spacing: 10) {
                    LabeledContent("蛋白质达成率", value: "\(summary.metProtein) / \(summary.proteinDays) 天 · \((fraction * 100).mealNumber())%")
                    ProgressView(value: fraction).tint(style.tint)
                }.padding(.vertical, 4)
            } else {
                Text("保存目标并标记完整日后，可查看蛋白质达成率。").foregroundStyle(.secondary)
            }
            if let rate = summary.plannedLoss ?? settings.profile.weeklyLossKg {
                LabeledContent(summary.plannedLoss == nil ? "当前每周计划" : "本周平均计划",
                               value: "减少 \(rate.mealNumber(2)) 千克")
                if let diff = report.weightChange {
                    LabeledContent("两周均重对比", value: abs(diff) < 0.005 ? "持平" :
                        "\(diff > 0 ? "增加" : "减少") \(abs(diff).mealNumber(2)) 千克")
                } else {
                    Text("近七天与此前七天各至少测量 3 天，才能对比均重。").font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: { Text("近七天 · 目标回顾") } footer: {
            Text("蛋白质按当日目标计算，仅包含有目标的完整日。")
        }

        let comparison = EnergyComparison(week: window.week, totals: days, marked: marked, snapshot: window.snapshot)
        Section {
            if comparison.days.isEmpty {
                Text("暂无可对比的日期。请标记完整日，并在「健康数据」选择静息和活动能量。").foregroundStyle(.secondary)
            } else {
                HStack(spacing: 18) {
                    Label("摄入", systemImage: "circle.fill").foregroundStyle(style.ink)
                    Label("消耗", systemImage: "circle.fill").foregroundStyle(style.comparison)
                    Spacer()
                    Text("千卡").foregroundStyle(.secondary)
                }.font(.caption)
                Chart(comparison.days) { point in
                    BarMark(x: .value("日期", point.id, unit: .day), y: .value("摄入", point.intake))
                        .position(by: .value("类别", "摄入")).foregroundStyle(style.ink).cornerRadius(3)
                    BarMark(x: .value("日期", point.id, unit: .day), y: .value("消耗", point.spent))
                        .position(by: .value("类别", "消耗")).foregroundStyle(style.comparison).cornerRadius(3)
                }
                .chartXScale(domain: comparison.start...window.week.today)
                .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.day()) } }
                .frame(height: 165).padding(.vertical, 6)
                DisclosureGroup("查看每日数值") {
                    ForEach(comparison.days.reversed()) { point in
                        LabeledContent(point.id.formatted(.dateTime.month().day()),
                                       value: "摄入 \(point.intake.mealNumber()) · 消耗 \(point.spent.mealNumber())")
                    }.font(.footnote.monospacedDigit())
                }
            }
        } header: { Text("摄入与消耗 · 截至昨天的七天") }
        footer: { Text("只比较已记完整且同时有静息、活动能量的日期。消耗为 Apple 健康两项能量之和，缺测日期留空。") }
    }
}
