import SwiftUI

struct AppSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AIProvider.zhipu.summaryKey) private var shareHealth = false
    @AppStorage(AIProvider.openAI.summaryKey) private var shareOpenAI = false
    @State private var edit = PersonalGoals()
    @State private var calories = ""
    @State private var protein = ""
    @State private var manualMacros = false
    @State private var carbs = ""
    @State private var fat = ""
    @State private var targetWeight = ""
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
                Section("每日目标") {
                    DisclosureGroup("用个人资料估算", isExpanded: $showProfile) {
                        field("年龄（岁）", text: $edit.age)
                        field("身高（厘米）", text: $edit.height)
                        field("体重（千克）", text: $edit.weight)
                        Picker("公式性别参数", selection: $edit.sex) {
                            ForEach(EquationSex.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        Picker("活动水平", selection: $edit.activity) {
                            ForEach(ActivityLevel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        Picker("目标", selection: $edit.direction) {
                            ForEach(GoalDirection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        Button("计算起始目标", action: estimate)
                        Text("按 Mifflin–St Jeor 公式估算静息消耗，再乘活动系数。温和减脂取维持估值的 90%，蛋白质起始值按 1.4 克/千克计算。适用于一般健康成年训练者，可自行调整。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Link("静息能量估算的研究依据", destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/2305711/")!)
                    }
                    field("目标体重（千克，可选）", text: $targetWeight)
                    if let kg = Double(targetWeight), let cm = Double(edit.height), (100...240).contains(cm),
                       kg / pow(cm / 100, 2) < 18.5 {
                        Text("按已填身高计算，目标体重对应的 BMI 偏低，请核对。")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    field("热量（千卡）", text: $calories)
                    field("蛋白质（克）", text: $protein)
                    macroFields
                    if let result = currentEstimate {
                        DisclosureGroup("热量目标怎么算") {
                            LabeledContent("按填写的身高体重计算 BMI", value: result.bmi.mealNumber(1))
                            LabeledContent("静息消耗", value: "\(result.resting.mealNumber()) 千卡")
                            LabeledContent("活动系数 · \(edit.activity.rawValue)", value: "× \(edit.activity.factor.mealNumber(3))")
                            LabeledContent("估计维持热量", value: "\(result.maintenance.mealNumber()) 千卡")
                            LabeledContent("\(edit.direction.rawValue)参考值", value: "\(result.calories.mealNumber()) 千卡")
                            if let target = Double(calories), target.isFinite, target > 0 {
                                let gap = result.maintenance - target
                                Text("填写的目标比维持估值\(gap >= 0 ? "低" : "高")约 \(abs(gap).mealNumber()) 千卡／天（\(abs(gap / result.maintenance * 100).mealNumber(1))%）。")
                            }
                            Text("维持热量已计入所选活动水平。温和减脂按维持值的 90% 估算，取整至十位。可结合「趋势」中的两周均重和实际饮食记录复核。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("饮食习惯") {
                    TextField("口味、饮食偏好", text: $edit.preferences, axis: .vertical)
                    TextField("过敏食物、忌口", text: $edit.allergies, axis: .vertical)
                    Button("保存目标与饮食习惯", action: saveProfile)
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
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
            .onAppear {
                edit = settings.profile
                targetWeight = edit.targetWeight.map { String($0) } ?? ""
                calories = edit.confirmed ? inputText(edit.calories) : ""
                protein = edit.confirmed ? inputText(edit.protein) : ""
                manualMacros = edit.customMacros != nil
                carbs = edit.customMacros.map { inputText($0.carbs) } ?? ""
                fat = edit.customMacros.map { inputText($0.fat) } ?? ""
                refreshKeyStatus()
            }
            .alert("设置", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {
                Button("好") { note = nil }
            } message: { Text(note ?? "") }
            .confirmationDialog("移除本机保存的\(settings.provider.rawValue) 密钥？", isPresented: $confirmingRemove) {
                Button("移除密钥", role: .destructive) { changeKey(remove: true) }
            }
        }
    }

    private func inputText(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(value)
    }

    private var estimatedMacros: MacroTargets? {
        guard let kcal = Double(calories), let grams = Double(protein) else { return nil }
        return MacroTargets.estimated(calories: kcal, protein: grams)
    }

    private var enteredMacros: MacroTargets? {
        guard let carbs = Double(carbs), let fat = Double(fat) else { return nil }
        let targets = MacroTargets(carbs: carbs, fat: fat)
        return targets.valid ? targets : nil
    }

    @ViewBuilder private var macroFields: some View {
        Toggle("自定义碳水和脂肪目标", isOn: $manualMacros)
            .onChange(of: manualMacros) { _, enabled in
                if enabled, carbs.isEmpty, fat.isEmpty, let estimate = estimatedMacros {
                    carbs = inputText(estimate.carbs)
                    fat = inputText(estimate.fat)
                }
            }
        if manualMacros {
            field("碳水（克）", text: $carbs)
            field("脂肪（克）", text: $fat)
            if let targets = enteredMacros, let grams = Double(protein), let kcal = Double(calories) {
                let energy = targets.energy(protein: grams)
                let delta = (energy - kcal).rounded()
                let comparison = delta == 0 ? "与热量目标一致" : "较热量目标\(delta > 0 ? "多" : "少") \(abs(delta).mealNumber()) 千卡"
                Text("三项目标合计约 \(energy.mealNumber()) 千卡，\(comparison)。更新热量时，自定义克数保持不变。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else {
            if let targets = estimatedMacros {
                LabeledContent("碳水 · 估算", value: "\(targets.carbs.mealNumber(1)) 克")
                LabeledContent("脂肪 · 估算", value: "\(targets.fat.mealNumber(1)) 克")
            } else if !calories.isEmpty && !protein.isEmpty {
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

    private var currentEstimate: GoalEstimate? {
        guard let age = Int(edit.age), let height = Double(edit.height), let weight = Double(edit.weight) else { return nil }
        return GoalEstimate.make(age: age, height: height, weight: weight, sex: edit.sex,
                                 activity: edit.activity, goal: edit.direction)
    }

    private func estimate() {
        editing = false
        guard let result = currentEstimate else {
            note = "请核对年龄、身高和体重。此成人公式适用年龄为 19–78 岁，体重偏低时请使用维持目标或手动设置。"
            return
        }
        calories = String(Int(result.calories))
        protein = String(Int(result.protein))
        note = "建议起点为每日 \(calories) 千卡、蛋白质 \(protein) 克。可调整后点「保存目标与饮食习惯」。"
    }

    private func saveProfile() {
        editing = false
        if targetWeight.isEmpty { edit.targetWeight = nil }
        else if let value = Double(targetWeight), (30...300).contains(value) {
            edit.targetWeight = value
        } else { note = "请核对目标体重或将其留空。"; return }
        if calories.isEmpty && protein.isEmpty && !manualMacros {
            edit.calories = 0; edit.protein = 0; edit.confirmed = false
        } else {
            guard let energy = Double(calories), let grams = Double(protein),
                  (1...10000).contains(energy), (1...1000).contains(grams) else {
                note = "请填写有效的热量与蛋白质目标。只保存饮食习惯时，请关闭自定义目标并留空这两项。"; return
            }
            if manualMacros && enteredMacros == nil {
                note = "请填写碳水（1–2500 克）和脂肪（1–1100 克），或关闭自定义以自动估算。"; return
            }
            if !manualMacros && estimatedMacros == nil {
                note = "无法分配剩余热量，请核对热量与蛋白质目标。"; return
            }
            edit.calories = energy; edit.protein = grams; edit.confirmed = true
        }
        edit.customMacros = manualMacros ? enteredMacros : nil
        do { try settings.save(edit); note = "已保存。" }
        catch { note = error.localizedDescription }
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
                    note = "\(model) 连接成功。示例图识别结果：\(items.map(\.name).joined(separator: "、"))。未计入饮食记录。"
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
