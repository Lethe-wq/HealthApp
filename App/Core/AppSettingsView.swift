import SwiftUI

struct AppSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AIProvider.zhipu.summaryKey) private var shareHealth = false
    @AppStorage(AIProvider.openAI.summaryKey) private var shareOpenAI = false
    @State private var draft = GoalDraft()
    @State private var pending: GoalSaveRequest?
    @State private var confirmDiscard = false
    @State private var savedMessage: String?
    @State private var key = ""
    @State private var hasKey = false
    @State private var keyTest: Task<Void, Never>?
    @State private var testResponse: AIResponse?
    @State private var note: String?
    @State private var confirmingRemove = false
    @State private var showProfile = false
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            Form {
                BudgetModeSection()
                Section("每日基础目标") {
                    LabeledContent("当前基础目标", value: settings.profile.confirmed
                        ? "\(settings.profile.calories.mealNumber(1)) 千卡／天" : "未设置")
                    DisclosureGroup("用个人资料估算", isExpanded: $showProfile) {
                        field("年龄（岁）", text: $draft.profile.age)
                        field("身高（厘米）", text: $draft.profile.height)
                        field("体重（千克）", text: $draft.profile.weight)
                        Picker("公式性别参数", selection: $draft.profile.sex) {
                            ForEach(EquationSex.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        Picker("活动水平", selection: $draft.profile.activity) {
                            ForEach(ActivityLevel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        Text("按 Mifflin–St Jeor 公式估算静息消耗，再乘活动系数。起始蛋白质按体重每千克 1.4 克估算。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Link("静息能量估算的研究依据", destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/2305711/")!)
                    }
                    Picker("目标", selection: $draft.profile.direction) {
                        Text("减脂").tag(GoalDirection.gradual)
                        Text("维持体重").tag(GoalDirection.maintain)
                    }
                    field("目标体重（千克，可选）", text: $draft.targetWeight)
                    if let kg = Double(draft.targetWeight), let cm = Double(draft.profile.height), (100...240).contains(cm),
                       kg / pow(cm / 100, 2) < 18.5 {
                        Text("按已填身高计算，目标体重对应的 BMI 偏低，请核对。")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    if draft.profile.direction == .gradual {
                        Toggle("按每周期望减重计算", isOn: $draft.byWeek)
                    }
                    if draft.usePace {
                        weeklyFields
                    } else {
                        Button("计算并确认基础目标") { review(usingSuggestion: true) }
                        if draft.profile.direction == .gradual {
                            Text("温和减脂按估计维持热量的 90% 计算。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    field("手动基础目标（千卡）", text: $draft.calories)
                    field("蛋白质（克）", text: $draft.protein)
                    macroFields
                    if let result = draft.currentEstimate {
                        DisclosureGroup("热量目标怎么算") {
                            LabeledContent("按填写的身高体重计算 BMI", value: result.bmi.mealNumber(1))
                            LabeledContent("静息消耗", value: "\(result.resting.mealNumber()) 千卡")
                            LabeledContent("活动系数 · \(draft.profile.activity.rawValue)", value: "× \(draft.profile.activity.factor.mealNumber(3))")
                            LabeledContent("估计维持热量", value: "\(result.maintenance.mealNumber()) 千卡")
                            LabeledContent(draft.usePace ? "按周减重参考值" : "\(draft.profile.direction.rawValue)参考值", value: "\(result.calories.mealNumber()) 千卡")
                            if let target = Double(draft.calories), target.isFinite, target > 0 {
                                let gap = result.maintenance - target
                                Text("填写的目标比维持估值\(gap >= 0 ? "低" : "高")约 \(abs(gap).mealNumber()) 千卡／天（\(abs(gap / result.maintenance * 100).mealNumber(1))%）。")
                            }
                            Text("此处按填写的体重和活动水平估算。到「趋势」对比公式、Apple 健康和饮食体重记录，在「减脂周报」查看校准建议。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("饮食习惯") {
                    TextField("口味、饮食偏好", text: $draft.profile.preferences, axis: .vertical)
                    TextField("过敏食物、忌口", text: $draft.profile.allergies, axis: .vertical)
                    Button("保存目标与饮食习惯") { review(usingSuggestion: false) }
                    if let savedMessage, !hasEdits {
                        Label(savedMessage, systemImage: "checkmark.circle.fill")
                            .font(.footnote).foregroundStyle(JournalStyle.ink)
                    }
                }
                Section {
                    Picker("AI 服务", selection: Binding(get: { settings.provider }, set: { provider in
                        settings.select(provider)
                        refreshKeyStatus()
                    })) {
                        ForEach(AIProvider.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    Picker("模型", selection: $settings.model) {
                        ForEach(settings.provider.models, id: \.self) { model in
                            Text(model == "gpt-6.2-sol" ? "GPT-6.2 Sol" : model).tag(model)
                        }
                    }
                    .onChange(of: settings.model) { _, _ in testResponse = nil }
                    SecureField(hasKey ? "输入新 Key 以替换" : "输入\(settings.provider.rawValue) API Key", text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                    Button("保存到系统钥匙串") { changeKey(remove: false) }
                        .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if hasKey {
                        Button(action: testSavedKey) {
                            if keyTest != nil {
                                HStack { ProgressView(); Text("正在识别示例餐照…") }
                            } else {
                                Label("测试已保存的密钥", systemImage: "checkmark.shield")
                            }
                        }
                        .disabled(!key.isEmpty)
                        if let testResponse { AIResponseButton(response: testResponse) }
                        Button("移除已保存的密钥", role: .destructive) { confirmingRemove = true }
                    }
                } header: { Text("AI 服务与密钥") } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("每个服务单独保存密钥，不会自动切换或转发请求。保存后可用内置香蕉图片测试一次，按所选模型计费，不读取你的照片或健康数据。")
                        Text("识别餐照时会将选中的图片发送给\(settings.provider.rawValue)。AI 饮食建议使用已确认的餐食、饮食目标和忌口。密钥仅保存在本机。")
                        if settings.provider == .openAI {
                            Text("使用 OpenAI 官方 API，按 API 账户独立计费。请使用自己的项目密钥。")
                        }
                        Text("示例图 [Banana-Single](https://commons.wikimedia.org/wiki/File:Banana-Single.jpg) · Evan-Amos · 已缩小 · [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/)")
                    }
                }
                .disabled(keyTest != nil)
                Section("数据管理") {
                    NavigationLink {
                        PortionMemoryView()
                    } label: {
                        LabeledContent("AI 份量纠错记录", value: "\(settings.corrections.count) 项")
                    }
                    NavigationLink("备份、恢复与导出") { BackupView() }
                }
                Section {
                    Toggle("允许智谱使用健康摘要", isOn: $shareHealth)
                    Toggle("允许 OpenAI 使用健康摘要", isOn: $shareOpenAI)
                } header: { Text("Apple 健康") } footer: {
                    Text("仅对单独开启的服务，建议请求可附上近七天体重变化、平均步数、平均活动能量和训练次数。前往「趋势」选择要读取的项目。")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .onDisappear { keyTest?.cancel() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") {
                        if hasEdits { confirmDiscard = true }
                        else { dismiss() }
                    }
                }
            }
            .interactiveDismissDisabled(hasEdits)
            .onAppear { refreshKeyStatus() }
            .onChange(of: settings.profile, initial: true) { _, profile in
                draft = GoalDraft(profile)
            }
            .confirmationDialog("目标或饮食习惯尚未保存", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("放弃修改并关闭", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            } message: {
                Text("关闭后首页会保留原来的目标。")
            }
            .confirmationDialog("确认每日基础目标", isPresented: Binding(
                get: { pending != nil }, set: { if !$0 { pending = nil } }
            ), titleVisibility: .visible, presenting: pending) { request in
                Button(primaryLabel(request)) { persistProfile(request.primary) }
                if let keep = request.keepCurrent {
                    Button(keep.confirmed ? "保留原目标 \(keep.calories.mealNumber(1)) 千卡" : "仅保存设置，不启用热量目标") {
                        persistProfile(keep)
                    }
                }
                Button("继续调整", role: .cancel) {}
            } message: { request in
                Text(confirmation(request))
            }
            .alert("设置", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {
                Button("好") { note = nil }
            } message: { Text(note ?? "") }
            .confirmationDialog("移除本机保存的\(settings.provider.rawValue) 密钥？", isPresented: $confirmingRemove) {
                Button("移除密钥", role: .destructive) { changeKey(remove: true) }
            }
        }
    }

    @ViewBuilder private var macroFields: some View {
        Toggle("自定义碳水和脂肪目标", isOn: $draft.manualMacros)
            .onChange(of: draft.manualMacros) { _, enabled in
                if enabled, draft.carbs.isEmpty, draft.fat.isEmpty, let estimate = draft.estimatedMacros {
                    draft.carbs = GoalDraft.input(estimate.carbs)
                    draft.fat = GoalDraft.input(estimate.fat)
                }
            }
        if draft.manualMacros {
            field("碳水（克）", text: $draft.carbs)
            field("脂肪（克）", text: $draft.fat)
            if let targets = draft.enteredMacros, let grams = Double(draft.protein), let kcal = Double(draft.calories) {
                let energy = targets.energy(protein: grams)
                let delta = (energy - kcal).rounded()
                let comparison = delta == 0 ? "与热量目标一致" : "较热量目标\(delta > 0 ? "多" : "少") \(abs(delta).mealNumber()) 千卡"
                Text("三项目标合计约 \(energy.mealNumber()) 千卡，\(comparison)。更新热量时，自定义克数保持不变。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else {
            if let targets = draft.estimatedMacros {
                LabeledContent("碳水 · 估算", value: "\(targets.carbs.mealNumber(1)) 克")
                LabeledContent("脂肪 · 估算", value: "\(targets.fat.mealNumber(1)) 克")
            } else if !draft.calories.isEmpty && !draft.protein.isEmpty {
                Text("无法分配剩余热量，请核对热量与蛋白质目标。").font(.footnote).foregroundStyle(.orange)
            }
            Text("默认将每日热量的 25% 分给脂肪，扣除脂肪和蛋白质后，剩余热量折算为碳水。蛋白质和碳水每克约 4 千卡，脂肪每克约 9 千卡。估算仅供参考。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField("未填写", text: text).multilineTextAlignment(.trailing)
                .keyboardType(.decimalPad).focused($editing)
        }
    }

    @ViewBuilder private var weeklyFields: some View {
        field("期望每周减重（千克）", text: $draft.weeklyLoss)
        Toggle("自定义缺口上限", isOn: $draft.deficit.enabled)
        if draft.deficit.enabled {
            field("每日缺口上限（千卡）", text: $draft.deficit.daily)
            Toggle("同时限制维持热量占比", isOn: $draft.deficit.usePercent)
            if draft.deficit.usePercent {
                field("占维持热量上限（%）", text: $draft.deficit.percent)
            }
            if !draft.deficit.valid {
                Text(GoalDraft.limitInputHint).font(.footnote).foregroundStyle(.orange)
            }
            Button("恢复默认缺口上限") { draft.deficit = DeficitDraft() }
        } else {
            LabeledContent("默认上限", value: DeficitLimits.standard.summary)
        }
        if let rate = draft.rate {
            LabeledContent("期望每日缺口", value: "约 \((GoalEstimate.dailyDeficit(for: rate)).mealNumber()) 千卡")
            if let result = draft.currentEstimate {
                LabeledContent("估计维持热量", value: "\(result.maintenance.mealNumber()) 千卡／天")
                LabeledContent("建议起始摄入") {
                    Text("\(result.calories.mealNumber()) 千卡／天").bold().monospacedDigit()
                }
                WeeklyDeficitView(estimate: result, limits: draft.deficit.limits)
                let delta = result.changeFromGradual
                Text(delta == 0 ? "与原来 10% 缺口的目标相同。" :
                    "与原来 10% 的方案相比，每天的缺口\(delta > 0 ? "增加" : "减少") \(abs(delta).mealNumber()) 千卡。")
                    .font(.footnote).foregroundStyle(.secondary)
                if !hasEdits && settings.profile.confirmed && settings.profile.calories == result.calories {
                    Label("已使用此基础目标", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(JournalStyle.ink)
                } else {
                    Button("使用建议并更新基础目标") { review(usingSuggestion: true) }
                }
            } else if draft.deficit.valid {
                Text("请核对个人资料与目标体重。已达到目标、当前或目标 BMI 偏低、缺口空间不足时，暂停估算。")
                    .font(.footnote).foregroundStyle(.secondary)
                if draft.deficit.limits?.relaxesDefault == true {
                    Text(DeficitLimits.caution).font(.footnote).foregroundStyle(.orange)
                }
                Button("展开个人资料") { showProfile = true }
            }
        } else {
            Text("请输入 0.05 至 1 千克，例如 0.3。数值用作估算起点。")
                .font(.footnote).foregroundStyle(draft.weeklyLoss.isEmpty ? Color.secondary : Color.orange)
        }
        Text("上限用于计算建议。可手动填写每日目标后确认保存。积累 2 至 4 周记录后，到「趋势 → 减脂周报」查看校准建议。")
            .font(.footnote).foregroundStyle(.secondary)
        DisclosureGroup("估算方法与适用范围") {
            Text("按每千克约 7700 千卡粗估，除以 7 得到每日缺口。水分变化等会影响体重，实际减重速度可能不同。")
            Text("按期望速度计算缺口，再取各项上限中的最小值。默认上限为每天 600 千卡和维持热量的 20%。自定义后仍按每周体重的 1% 封顶，接近目标体重时进一步缩小。")
            Text("应用给出的建议不低于估算静息消耗，且按公式参数设下限为男性 1500、女性 1200 千卡。这些限制只用于筛查建议。")
            Text("仅供一般健康成人参考。孕期、哺乳期、有进食障碍或需要医疗营养管理时，请咨询专业人员。")
            Link("了解快速减重的风险（NIDDK）", destination: URL(string: "https://www.niddk.nih.gov/health-information/digestive-diseases/gallstones/dieting")!)
        }.font(.footnote)
    }

    private var hasEdits: Bool { draft != GoalDraft(settings.profile) }

    private func primaryLabel(_ request: GoalSaveRequest) -> String {
        let next = request.primary
        let prefix = request.needsCaution ? "了解风险，" : ""
        guard next.confirmed else { return prefix + "仅保存设置" }
        let action = request.keepCurrent == nil ? "确认使用" : "采用建议"
        return prefix + action + " \(next.calories.mealNumber(1)) 千卡"
    }

    private func confirmation(_ request: GoalSaveRequest) -> String {
        let next = request.primary
        var lines: [String] = []
        if settings.profile.confirmed {
            lines.append("当前基础目标为 \(settings.profile.calories.mealNumber(1)) 千卡／天。")
        }
        if let rate = next.weeklyLossKg {
            lines.append("期望每周减重 \(rate.mealNumber(3)) 千克。缺口上限为 \((next.customDeficitLimits ?? .standard).summary)。")
        }
        if next.confirmed {
            let action = request.keepCurrent == nil ? "确认后" : "采用建议后"
            lines.append("\(action)每日基础目标为 \(next.calories.mealNumber(1)) 千卡、蛋白质 \(next.protein.mealNumber(1)) 克。")
            if settings.budgetMode == .dynamic {
                lines.append("今日预算还会按活动能量的差额调整。")
            }
            if let estimate = request.estimate {
                let gap = estimate.maintenance - next.calories
                if gap > 0 {
                    lines.append("每日缺口约 \(gap.mealNumber()) 千卡（\((gap / estimate.maintenance * 100).mealNumber(1))%）。")
                }
                if next.usesWeeklyGoal && next.calories != estimate.calories {
                    lines.append("将使用手动填写值，建议为 \(estimate.calories.mealNumber()) 千卡。")
                }
            } else {
                lines.append("目前无法估算缺口，请核对个人资料和目标。")
            }
        } else {
            lines.append("本次只保存设置，首页将不再显示每日目标。")
        }
        if request.needsCaution { lines.append(DeficitLimits.caution) }
        return lines.joined(separator: "\n")
    }

    private func review(usingSuggestion: Bool) {
        editing = false
        do {
            let request = try draft.saveRequest(usingSuggestion: usingSuggestion)
            if usingSuggestion || request.primary.usesWeeklyGoal || request.needsCaution {
                pending = request
            } else {
                persistProfile(request.primary)
            }
        } catch {
            if usingSuggestion && draft.currentEstimate == nil { showProfile = true }
            note = error.localizedDescription
        }
    }

    private func persistProfile(_ next: PersonalGoals) {
        do {
            try settings.save(next)
            draft = GoalDraft(settings.profile)
            savedMessage = next.confirmed ? "已保存，基础目标为 \(next.calories.mealNumber(1)) 千卡／天。" : "已保存，未启用热量目标。"
        } catch { note = error.localizedDescription }
    }

    private func testSavedKey() {
        let model = settings.model
        testResponse = nil
        keyTest = Task { @MainActor in
            defer { keyTest = nil }
            do {
                guard let url = Bundle.main.url(forResource: "BananaSample", withExtension: "jpg") else {
                    throw AIError.invalidImage
                }
                let image = try await MealRecognition.prepare(Data(contentsOf: url))
                try Task.checkCancellation()
                let response = try await MealRecognition.identify(image: image, correction: "", model: model)
                try Task.checkCancellation()
                testResponse = response
                let items = try MealEstimate.decode(response.content)
                if !Task.isCancelled {
                    note = items.isEmpty ? "\(model) 连接成功，但没能识别示例图。"
                        : "\(model) 连接成功。示例图识别结果：\(items.map(\.name).joined(separator: "、"))。未计入饮食记录。"
                }
            } catch {
                if !Task.isCancelled { note = "\(model) · \(error.localizedDescription)" }
            }
        }
    }

    private func refreshKeyStatus() {
        key = ""
        testResponse = nil
        hasKey = (try? KeyVault.read(settings.provider)) != nil
    }

    private func changeKey(remove: Bool) {
        do {
            let provider = settings.provider
            if remove { try KeyVault.remove(provider) }
            else { try KeyVault.set(AIWire.normalizedKey(key, for: provider), for: provider) }
            hasKey = !remove
            testResponse = nil
            key = ""
            note = remove ? "已移除密钥。" : "密钥已保存，尚未验证。可点击「测试已保存的密钥」检查餐照识别。"
        } catch { note = error.localizedDescription }
    }
}

private struct PortionMemoryView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var deletingAll = false

    var body: some View {
        List {
            Section {
                if settings.corrections.isEmpty {
                    Text("暂无份量修正。在 AI 记餐后调整份量并确认，这里就会显示记录。").foregroundStyle(.secondary)
                }
                ForEach(settings.corrections) { correction in
                    LabeledContent(correction.name, value: "\(correction.amount.mealNumber(2)) \(correction.basis.unit)")
                }.onDelete { offsets in
                    settings.forget(Set(offsets.map { settings.corrections[$0].id }))
                }
            } footer: {
                Text("仅在本机保存最近 100 种食物的名称、单位和修正后份量。下次识别时可选用，不自动修改餐食。左滑可删除。")
            }
            if !settings.corrections.isEmpty {
                Button("清空纠错记录", role: .destructive) { deletingAll = true }
            }
        }.navigationTitle("AI 份量纠错记录")
            .confirmationDialog("清空所有纠错记录？已保存的餐食不受影响。", isPresented: $deletingAll, titleVisibility: .visible) {
                Button("清空", role: .destructive) { settings.forget(Set(settings.corrections.map(\.id))) }
            }
    }
}
