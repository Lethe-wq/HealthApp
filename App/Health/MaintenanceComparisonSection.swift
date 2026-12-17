import SwiftUI

struct MaintenanceComparisonSection: View {
    @Environment(\.journalStyle) private var style
    let report: JournalReport
    var openHealthAccess: (() -> Void)?
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var health: HealthStore

    var body: some View {
        let formula = report.formulaEstimate(profile: settings.profile)
        Section {
            source("公式估算", symbol: "function", value: formula?.maintenance, note: formulaNote(formula))
            source("Apple 健康", symbol: "heart.fill", value: report.healthEnergy?.total, note: healthNote)
            source("饮食与体重反推", symbol: "chart.line.uptrend.xyaxis",
                   value: observed, note: recordsNote(formula))
            if let openHealthAccess, health.available, !HealthMetric.energyMetrics.isSubset(of: health.selected) {
                Button("选择要读取的能量数据", action: openHealthAccess)
                    .disabled(health.isRequesting)
            }
        } header: {
            HStack {
                Text("每日维持热量")
                Spacer()
                Text("千卡／天").fontWeight(.regular)
            }
        } footer: {
            Text("Apple 健康取截至昨天的 14 天，仅统计两项能量都有记录的日期。三种估算分别计算，不相加。")
        }
    }

    private func source(_ title: String, symbol: String, value: Double?, note: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent {
                Text(value?.mealNumber() ?? "—").font(.headline.monospacedDigit())
                    .foregroundStyle(value == nil ? Color.secondary : style.ink)
                    .accessibilityLabel(value.map { "\($0.mealNumber()) 千卡每天" } ?? "暂无估算")
            } label: {
                Label {
                    Text(title).font(.subheadline.weight(.medium))
                } icon: {
                    Image(systemName: symbol).foregroundStyle(style.ink)
                }
            }
            Text(note).font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func formulaNote(_ formula: GoalEstimate?) -> String {
        guard let formula else { return "在「设置」核对年龄、身高、体重和活动水平。" }
        let source = report.recentWeight == nil ? "设置体重" : "七日均重"
        return "\(source) · 静息 \(formula.resting.mealNumber()) × \(settings.profile.activity.factor.mealNumber(3))"
    }

    private var healthNote: String {
        let types = HealthMetric.energyMetrics
        guard health.available else { return "此设备无法读取 Apple 健康。" }
        guard types.isSubset(of: health.selected) else {
            return "在「趋势 → 健康数据」选择静息能量和活动能量。"
        }
        if health.isRequesting || health.isLoading { return "正在读取能量记录…" }
        if !health.snapshot.pending.isDisjoint(with: types) { return "请在「趋势」继续 Apple 健康授权。" }
        if !health.snapshot.failed.isDisjoint(with: types) { return "能量读取失败，请解锁设备后在「趋势」刷新。" }
        guard let energy = report.healthEnergy else {
            return "暂无同日的静息和活动能量。请核对「健康」App 的记录和读取权限。"
        }
        let detail = "静息 \(energy.resting.mealNumber()) + 活动 \(energy.active.mealNumber()) · \(energy.days)/14 天"
        return energy.hasCoverage ? detail : detail + "，每周需至少 5 天才能参与校准。"
    }

    private var observed: Double? {
        guard let value = report.energyTrend?.observedMaintenance, value.isFinite, value > 0 else { return nil }
        return value
    }

    private func recordsNote(_ formula: GoalEstimate?) -> String {
        guard let trend = report.energyTrend else {
            if !health.selected.contains(.weight) { return "请在「趋势 → 健康数据」选择体重并授权。" }
            if health.isRequesting || health.isLoading { return "正在读取体重记录…" }
            if !report.canCompareNutrition || min(report.current.weighIns, report.prior.weighIns) < 3 {
                return "需连续 2 周，每周至少记完整 5 天、称重 3 天。"
            }
            return "请核对称重间隔、异常读数和称重期间的完整饮食日。"
        }
        if observed == nil { return "反推结果异常，请核对饮食与体重记录。" }
        let change = trend.lossPerWeek
        let pace = abs(change) < 0.005 ? "体重持平" :
            (change > 0 ? "每周减 " : "每周增 ") + abs(change).mealNumber(2) + " 千克"
        let detail = "近 \(trend.weeks) 周 · 日均摄入 \(trend.meanIntake.mealNumber()) · \(pace)"
        if let formula, let weight = report.recentWeight,
           !trend.isConsistent(weight: weight, formula: formula.maintenance) {
            return detail + "，偏差过大，暂停校准。"
        }
        return detail
    }
}
