import SwiftUI

struct NextMealView: View {
    @Environment(\.journalStyle) private var style
    let totals: MealTotals
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var health: HealthStore
    private var profile: PersonalGoals { health.budget(for: .now, settings: settings).applied }
    let model: String
    let edit: (MealDraft) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var slot: MealSlot
    @State private var selected: Set<String> = []
    @State private var local: NextMeal.Suggestion?
    @State private var suggestion: NextMeal.Suggestion?
    @State private var response: AIResponse?
    @State private var error: String?
    @State private var request: Task<Void, Never>?

    init(log: MealLog, model: String, edit: @escaping (MealDraft) -> Void) {
        totals = log.totals
        self.model = model
        self.edit = edit
        _slot = State(initialValue: NextMeal.upcoming(at: .now, logged: Set(log.confirmed.map { $0.meal.slot })))
    }

    private var plan: NextMeal { NextMeal(totals: totals, profile: profile, slot: slot, selected: selected) }
    private var noMatch: Bool { response != nil && suggestion == nil && error == nil }
    private var provider: String { AIProvider.provider(for: model)?.rawValue ?? "AI" }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("餐次", selection: $slot) {
                        ForEach(MealSlot.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    if profile.confirmed {
                        remaining(after: MealTotals([]))
                    } else {
                        Text("未设置目标，可按餐次和偏好选择搭配。").foregroundStyle(.secondary)
                    }
                } header: { Text("今天 · 已确认 \(totals.energy.mealNumber()) 千卡") }
                footer: { Text("仅参考已记餐食，未记录不等于没吃。无需一餐补齐差额，也不必因超出目标而跳餐。") }

                Section {
                    DisclosureGroup(selected.isEmpty ? "选择可用食材" : "已选 \(selected.count) 种食材") {
                        ForEach(NextMeal.foods) { food in
                            Toggle(food.title, isOn: Binding(get: { selected.contains(food.id) }, set: { enabled in
                                if enabled { selected.insert(food.id) } else { selected.remove(food.id) }
                            }))
                        }
                        if !selected.isEmpty { Button("清除选择") { selected.removeAll() } }
                    }
                    if plan.restricted {
                        Text("过敏或忌口 · \(profile.allergies)").foregroundStyle(.orange)
                        Text("请先选择你确认可食用的食材，食用前再核对配料和交叉接触风险。").font(.footnote)
                    }
                    if !profile.preferences.isEmpty { Text("偏好 · \(profile.preferences)").font(.footnote) }
                    if request != nil {
                        HStack {
                            ProgressView("正在搭配…")
                            Spacer()
                            Button("取消") { reset() }.buttonStyle(.borderless)
                        }
                    } else {
                        Button(action: generate) {
                            Label(suggestion == nil ? "用 \(provider) 搭配下一餐" : "用 \(provider) 换个搭配", systemImage: "sparkles")
                        }.disabled(plan.options.isEmpty)
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
                    if let response {
                        if noMatch {
                            Text("AI 没找到符合限制的搭配。可以更换食材或手动记录。").foregroundStyle(.secondary)
                            if local != nil { Button("查看本机搭配") { reset() } }
                        }
                        AIResponseButton(response: response)
                    }
                } footer: {
                    Text("点击生成才发送今日营养合计、基础目标差额、餐次、可用食材、偏好及忌口给 \(provider)。动态预算用于本机搭配和剩余量，不发送给 AI。")
                }
                if !noMatch, let choice = suggestion ?? local {
                    Section {
                        ForEach(choice.portions) { item in
                            LabeledContent(item.name, value: "\(item.amount.mealNumber(1)) 克")
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("约 \(choice.totals.energy.mealNumber()) 千卡").font(.title3.bold())
                            Text("蛋白质 \(choice.totals.protein.mealNumber(1)) 克 · 碳水 \(choice.totals.carbs.mealNumber(1)) 克 · 脂肪 \(choice.totals.fat.mealNumber(1)) 克")
                                .font(.footnote)
                        }.monospacedDigit().foregroundStyle(style.ink)
                        if profile.confirmed {
                            DisclosureGroup("按此搭配，全天还差多少") { remaining(after: choice.totals) }
                        }
                        Button {
                            edit(choice.draft(slot: slot))
                            dismiss()
                        } label: {
                            Label("带入记餐，核对后确认", systemImage: "square.and.pencil")
                        }.disabled(request != nil)
                        if let suggestion, let local {
                            if plan.prefersLocal(local, over: suggestion) {
                                Text("按已设置的营养目标和今日记录，本机搭配更接近这餐的参考份量。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Button("查看本机搭配") { reset() }
                        }
                    } header: { Text(suggestion == nil ? "本机搭配" : "\(provider) 搭配 · 本机计算营养") }
                    footer: { Text("按食材标注的生熟状态称重，生重指烹饪前称重。烹调用油及调味料请另记。确认餐食前不计入日记。") }
                } else if !plan.options.isEmpty && request == nil && response == nil && error == nil {
                    Text("本机暂无匹配的组合。可以调整食材，或让 AI 根据偏好搭配。").foregroundStyle(.secondary)
                }
            }
            .journalForm().navigationTitle("下一餐吃什么").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .onChange(of: slot, initial: true) { _, _ in reset() }
            .onChange(of: selected) { _, _ in reset() }
            .onChange(of: model) { _, _ in reset() }
            .onChange(of: profile) { _, _ in local = plan.local }
            .onDisappear { request?.cancel() }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in dismiss() }
        }
    }

    private func difference(_ amount: Double, target: Double, unit: String) -> String {
        let gap = ((target - amount) * 10).rounded() / 10
        return gap == 0 ? "已达到" : "\(gap > 0 ? "剩余" : "超出") \(abs(gap).mealNumber(1)) \(unit)"
    }

    @ViewBuilder private func remaining(after extra: MealTotals) -> some View {
        LabeledContent("热量", value: difference(totals.energy + extra.energy, target: profile.calories, unit: "千卡"))
        LabeledContent("蛋白质", value: difference(totals.protein + extra.protein, target: profile.protein, unit: "克"))
        if let macros = profile.macroTargets {
            LabeledContent("碳水", value: difference(totals.carbs + extra.carbs, target: macros.carbs, unit: "克"))
            LabeledContent("脂肪", value: difference(totals.fat + extra.fat, target: macros.fat, unit: "克"))
        }
    }

    private func reset() {
        request?.cancel()
        request = nil
        response = nil
        error = nil
        suggestion = nil
        local = plan.local
    }

    private func generate() {
        guard request == nil else { return }
        response = nil
        suggestion = nil
        error = nil
        // The local plan can use the dynamic budget. AI only receives the confirmed base.
        let input = NextMeal(totals: totals, profile: settings.profile, slot: slot, selected: selected)
        request = Task { @MainActor in
            defer { if !Task.isCancelled { request = nil } }
            do {
                let result = try await AIClient.complete(prompt: input.prompt, model: model)
                try Task.checkCancellation()
                response = result
                suggestion = try input.decode(result.content)
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
