import SwiftUI

struct BudgetSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var health: HealthStore
    @State private var confirm = false

    var body: some View {
        Form {
            budgetMode
            if settings.hasConfirmedGoals {
                Section {
                    LabeledContent("基础目标", value: "\(settings.calorieGoal.mealNumber(1)) 千卡")
                    if settings.budgetMode == .dynamic {
                        let budget = health.budget(for: .now, settings: settings)
                        if let activity = budget.activity, let today = activity.today, let usual = activity.typicalSoFar {
                            LabeledContent("今日活动能量", value: "\(today.mealNumber()) 千卡")
                            LabeledContent("历史同时段均值", value: "\(usual.mealNumber()) 千卡")
                        }
                        LabeledContent("实际调整", value: "\(budget.adjustment.mealNumber(1)) 千卡")
                        LabeledContent("今日预算", value: "\(budget.applied.calories.mealNumber(1)) 千卡")
                        if let note = budget.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
            } else {
                NavigationLink("设置每日基础目标") { ProfileEditor(page: .goals, profile: settings.profile) }
            }
            if settings.budgetMode == .dynamic {
                NavigationLink("Apple 健康") { HealthSettingsView() }
            }
        }
        .journalForm().navigationTitle("热量预算")
    }

    private var budgetMode: some View {
        Section {
            Picker("热量预算", selection: Binding(get: { settings.budgetMode }, set: { next in
                if next == .dynamic { confirm = true }
                else { settings.selectBudget(.fixed) }
            })) {
                Text("固定").tag(BudgetMode.fixed)
                Text("动态").tag(BudgetMode.dynamic)
            }
            .pickerStyle(.segmented)
            .confirmationDialog("启用动态热量预算？", isPresented: $confirm, titleVisibility: .visible) {
                Button("确认启用动态预算") { settings.selectBudget(.dynamic) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("今天的摄入目标会随 Apple 健康的活动量上调或下调。只计算与平常同一时刻的差额，保留已确认的基础目标。设备佩戴和同步情况会影响估算。")
            }
        } header: {
            Text("预算模式")
        } footer: {
            Text(settings.budgetMode == .fixed
                ? "固定模式每天使用基础目标。动态模式根据 Apple 健康的活动能量调整今天的预算。切换模式单独保存。"
                : "今日预算 = 基础目标 + 今日活动能量 − 过去 14 天同时段均值。至少需要 5 天可对比记录。下拉刷新「今天」可重新读取。仅调整今天，手动营养目标保持不变。")
        }
    }
}

struct BudgetDetails: View {
    @Environment(\.journalStyle) private var style
    let budget: DailyBudget

    private var change: String {
        let value = budget.adjustment
        return (value > 0 ? "+" : "") + value.mealNumber(1) + " 千卡"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let activity = budget.activity, let today = activity.today, let usual = activity.typicalSoFar {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 7) {
                        row("基础目标", budget.base.calories)
                        row("今日活动能量", today)
                        row("同时段均值（\(activity.days) 天）", usual)
                        row("预计全天活动能量", budget.projectedActivity)
                        row(budget.measuredResting ? "静息能量（健康日均）" : "静息能量（公式）", budget.resting)
                        row("预计全天消耗", budget.projectedTotal)
                        if budget.base.usesWeeklyGoal, let rate = budget.base.weeklyLossKg {
                            row("期望每日缺口", GoalEstimate.dailyDeficit(for: rate))
                        }
                        if let total = budget.projectedTotal {
                            let gap = total - budget.applied.calories
                            row(gap >= 0 ? "按今日预算估计缺口" : "按今日预算估计盈余", abs(gap))
                        }
                        Text("截至 \(activity.week.now.formatted(date: .omitted, time: .shortened))，只按活动差额调整。预计消耗包含稍后通常会有的活动。设备误差和目标上限可能使估计缺口与期望不同。")
                            .foregroundStyle(.white.opacity(0.8))
                    }.padding(.top, 6)
                } label: {
                    HStack {
                        Label("动态调整", systemImage: "figure.walk")
                        Spacer()
                        Text(change).monospacedDigit()
                    }.font(.subheadline.bold()).foregroundStyle(style.highlight)
                }.tint(style.highlight)
            } else {
                Label("动态预算 · 暂用基础目标", systemImage: "clock")
                    .font(.subheadline.bold()).foregroundStyle(style.highlight)
            }
            if let note = budget.note { Text(note).foregroundStyle(.white.opacity(0.9)) }
        }.font(.footnote)
    }

    @ViewBuilder private func row(_ label: String, _ value: Double?) -> some View {
        if let value {
            HStack {
                Text(label)
                Spacer()
                Text("\(value.mealNumber()) 千卡").monospacedDigit()
            }
        }
    }
}
