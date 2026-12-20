import SwiftUI
import SwiftData

struct HistoricalGoals: View {
    let review: WeekReview

    var body: some View {
        List {
            Section {
                ForEach(review.days) { day in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(day.id.formatted(.dateTime.month().day().weekday(.wide))).font(.headline)
                        if let target = day.target {
                            Text("基础 \(target.base.mealNumber()) · 预算 \(target.calories.mealNumber()) 千卡")
                            Text("蛋白质 \(target.protein.mealNumber(1)) 克" +
                                 (target.weeklyLoss.map { " · 每周计划减 \($0.mealNumber(3)) 千克" } ?? ""))
                                .foregroundStyle(.secondary)
                            if let weight = target.targetWeight {
                                Text("目标体重 \(weight.mealNumber(2)) 千克").foregroundStyle(.secondary)
                            }
                        } else { Text("当天未保存目标").foregroundStyle(.secondary) }
                    }.font(.subheadline)
                }
            } header: { Text(review.period.week.reportRange) }
            footer: { Text("按当天最后一次保存的目标展示。历史周报不会调整今天的目标。") }
        }.journalForm().navigationTitle("历史目标")
    }
}

struct WeeklyMarks: View {
    let review: WeekReview
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var settings: AppSettings
    @Query private var marks: [CompleteDay]
    @State private var problem: String?

    var body: some View {
        let report = review.report
        let marked = Set(marks.map(\.key))
        List {
            if report.current.logged.isEmpty && report.prior.logged.isEmpty {
                Text("请先在今天页确认餐食。")
            }
            section("本期", report.current, marked: marked)
            section("前一期", report.prior, marked: marked)
            if let problem { Text(problem).foregroundStyle(.orange) }
        }.journalForm().navigationTitle("核对完整日")
    }

    private func section(_ title: String, _ period: PeriodReview, marked: Set<String>) -> some View {
        Section {
            ForEach(period.days.reversed(), id: \.self) { date in
                if let total = period.logged[date] {
                    Toggle(isOn: Binding(get: { marked.contains(MealAdviceContext.localDate(date)) }, set: { value in
                        do {
                            try MealService(context: context, settings: settings).mark(date, complete: value)
                            problem = nil
                        } catch { problem = "标记未保存。\(error.localizedDescription)" }
                    })) {
                        Text("\(date.formatted(.dateTime.month().day())) · \(total.energy.mealNumber()) 千卡")
                    }
                }
            }
        } header: { Text(title) }
        footer: {
            if !period.logged.isEmpty { Text("只在当天餐食都记完后标为完整。") }
        }
    }
}

struct WeeklyComparison: View {
    let review: WeekReview

    var body: some View {
        let report = review.report, now = report.current, before = report.prior
        List {
            Section {
                LabeledContent("本期", value: review.period.week.reportRange)
                LabeledContent("前一期", value: "\(before.days[0].formatted(.dateTime.month().day())) – \(before.days[6].formatted(.dateTime.month().day()))")
            }
            Section {
                row("完整饮食日", Double(now.complete.count), Double(before.complete.count), "天")
                row("日均摄入", now.calories, before.calories, "千卡", compare: report.canCompareNutrition)
                row("日均蛋白质", now.protein, before.protein, "克", compare: report.canCompareNutrition)
            } footer: { Text("饮食只计算完整日。两期各满 5 天后比较均值。") }
            Section {
                row("平均体重", now.weight, before.weight, "千克", places: 2, compare: report.weightChange != nil)
                row("日均步数", now.steps, before.steps, "步")
                row("已记录训练", now.workouts > 0 ? Double(now.workouts) : nil,
                    before.workouts > 0 ? Double(before.workouts) : nil, "次")
            } footer: {
                Text("称重 \(now.weighIns) / \(before.weighIns) 天，两期各满 3 天后比较。步数按可见日平均。已关联的训练只计算一次。")
            }
            if let target = review.profile.targetWeight {
                Section("长期目标") {
                    LabeledContent(review.period.isCurrent ? "目标体重" : "期末目标体重", value: "\(target.mealNumber(2)) 千克")
                    if let mean = now.weight {
                        LabeledContent("本期均重与目标之差", value: "\(signed(mean - target, 2)) 千克")
                    }
                    if review.period.isCurrent, let first = review.weights.min(by: { $0.key < $1.key })?.value,
                       let mean = now.weight, abs(first - target) > 0.01 {
                        let fraction = min(1, max(0, (mean-first)/(target-first)))
                        ProgressView(value: fraction) {
                            Text("近 90 天起点 \(first.mealNumber(2)) 千克 · \((fraction*100).mealNumber())%")
                        }.font(.subheadline)
                    }
                }
            }
        }.journalForm().navigationTitle("两周明细")
    }

    private func signed(_ amount: Double, _ places: Int) -> String {
        (amount > 0 ? "+" : "") + amount.mealNumber(places)
    }

    private func row(_ name: String, _ now: Double?, _ before: Double?, _ unit: String,
                     places: Int = 0, compare: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent(name) {
                Text(now.map { "\($0.mealNumber(places)) \(unit)" } ?? "无记录").bold().foregroundStyle(.primary)
            }
            if let before {
                let delta = now.map { signed($0 - before, places) + " " + unit }
                Text("前一期 \(before.mealNumber(places)) \(unit)" + (now == nil ? "" :
                        (compare ? " · 变化 " + (delta ?? "") : " · 记录不足，暂不比较")))
                    .font(.footnote).foregroundStyle(.secondary)
            } else { Text("前一期无记录").font(.footnote).foregroundStyle(.secondary) }
        }.monospacedDigit()
    }
}

struct WeeklyReflection: View {
    let review: WeekReview
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var health: HealthStore
    @State private var response: AIResponse?
    @State private var problem: String?
    @State private var task: Task<Void, Never>?
    @State private var deleting = false
    private var advice: WeeklyAdvice {
        let include = review.period.isCurrent && review.report.canCompareNutrition
        return WeeklyAdvice(report: review.report, profile: review.profile,
                            health: include ? health.aiSummary(for: settings.provider) : nil,
                            historical: !review.period.isCurrent)
    }

    var body: some View {
        let saved = settings.weeklyReviews[review.period.key]
        List {
            if let saved {
                Section {
                    result("一个发现", saved.finding)
                    result("下周行动", saved.action)
                    if saved.nutrition != review.nutritionContext {
                        Text("饮食记录已变化，以上为生成时的复盘。").font(.footnote).foregroundStyle(.secondary)
                    }
                    DisclosureGroup("生成时的记录与目标") {
                        Text(saved.nutrition)
                        if let base = saved.base, let protein = saved.protein {
                            Text("基础目标 \(base.mealNumber()) 千卡 · 蛋白质 \(protein.mealNumber(1)) 克")
                        } else { Text("当时没有保存目标。") }
                        Text(saved.model).foregroundStyle(.secondary)
                    }.font(.footnote)
                } header: { Text("\(review.period.week.reportRange) · \(saved.created.formatted(date: .abbreviated, time: .shortened)) 生成") }
            }
            Section {
                Text(advice.coverage)
                Text(advice.comparison)
                if let response { AIResponseButton(response: response) }
                if let problem { Text(problem).foregroundStyle(.secondary) }
                if task != nil { ProgressView("正在生成周总结…") }
                Button(saved == nil ? "生成 AI 周总结" : "重新生成并替换本期复盘", systemImage: "sparkles") { generate() }
                    .disabled(task != nil || review.report.current.logged.isEmpty)
                DisclosureGroup("查看发给\(settings.provider.rawValue)的统计") { Text(advice.prompt.input).font(.footnote) }
            } header: { Text("本期统计 · \(review.period.week.reportRange)") } footer: {
                Text((review.report.canCompareNutrition
                      ? (review.period.isCurrent ? "仅在已允许时附加近七天健康摘要。" : "历史复盘不附加健康摘要，仅使用期末保存的基础目标。")
                      : "仅发送完整与部分记录天数，不附加均值、目标或健康摘要。") +
                    "复盘保存在本机，可在历史周报中查看。")
            }
            if saved != nil {
                Button("删除本期 AI 复盘", role: .destructive) { deleting = true }.disabled(task != nil)
                    .confirmationDialog("删除后无法恢复，原始记录保留。", isPresented: $deleting, titleVisibility: .visible) {
                        Button("删除复盘", role: .destructive) { clear(); settings.weeklyReviews[review.period.key] = nil }
                    }
            }
        }.journalForm().navigationTitle("AI 复盘")
            .onChange(of: settings.model) { _, _ in clear() }
            .onChange(of: advice.prompt.input) { _, _ in clear() }
            .onDisappear { clear() }
    }

    private func result(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(text).textSelection(.enabled)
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
        let prompt = advice.prompt
        let profile = review.profile
        task = Task {
            do {
                let reply = try await AIClient.complete(prompt: prompt, model: model)
                try Task.checkCancellation()
                if advice.prompt.input == prompt.input && settings.model == model {
                    response = reply
                    let result = try WeeklyAdvice.decode(reply.content)
                    settings.weeklyReviews[review.period.key] = SavedWeeklyReview(
                        created: .now, model: model, finding: result.finding, action: result.action,
                        nutrition: review.nutritionContext, base: profile.confirmed ? profile.calories : nil,
                        protein: profile.confirmed ? profile.protein : nil)
                }
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            if !Task.isCancelled { task = nil }
        }
    }
}
