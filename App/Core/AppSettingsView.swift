import SwiftUI

struct AppSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @AppStorage("shareHealthSummary") private var shareHealth = false
    @State private var edit = PersonalGoals()
    @State private var calories = ""
    @State private var protein = ""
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
                    Picker("模型", selection: $settings.model) {
                        ForEach(AIWire.models, id: \.self) { Text($0).tag($0) }
                    }
                    SecureField(hasKey ? "输入新 Key 以替换" : "输入智谱标准 API Key", text: $key)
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
                } header: { Text("智谱 AI") } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("请完整复制标准 API Key。保存后可用内置香蕉图片测试一次，按所选模型计费，不读取你的照片或健康数据。")
                        Text("识别餐照时会将选中的图片发送给智谱。AI 饮食建议使用已确认的餐食、饮食目标和忌口。密钥仅保存在本机。")
                        Text("示例图 [Banana-Single](https://commons.wikimedia.org/wiki/File:Banana-Single.jpg) · Evan-Amos · 已缩小 · [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/)")
                    }
                }
                .disabled(keyTest != nil)
                Section("数据管理") {
                    NavigationLink("备份、恢复与导出") { BackupView() }
                }
                Section {
                    Toggle("允许智谱使用健康摘要", isOn: $shareHealth)
                } header: { Text("Apple 健康") } footer: {
                    Text("开启后，建议请求可附上近七天体重变化、平均步数、平均活动能量和训练次数。前往「趋势」选择要读取的项目。")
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
                calories = edit.confirmed ? String(Int(edit.calories.rounded())) : ""
                protein = edit.confirmed ? String(Int(edit.protein.rounded())) : ""
                hasKey = (try? KeyVault.read()) != nil
            }
            .alert("设置", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {
                Button("好") { note = nil }
            } message: { Text(note ?? "") }
            .confirmationDialog("移除本机保存的智谱密钥？", isPresented: $confirmingRemove) {
                Button("移除密钥", role: .destructive) { changeKey(remove: true) }
            }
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
        if calories.isEmpty && protein.isEmpty {
            edit.calories = 0; edit.protein = 0; edit.confirmed = false
        } else {
            guard let energy = Double(calories), let grams = Double(protein),
                  (1...10000).contains(energy), (1...1000).contains(grams) else {
                note = "请输入有效的热量与蛋白质目标，或同时留空以只保存饮食习惯。"; return
            }
            edit.calories = energy; edit.protein = grams; edit.confirmed = true
        }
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

    private func changeKey(remove: Bool) {
        do {
            if remove { try KeyVault.remove() } else { try KeyVault.set(AIWire.normalizedKey(key)) }
            hasKey = !remove
            testResponse = nil
            key = ""
            note = remove ? "已移除密钥。" : "密钥已保存，尚未验证。可点击「测试已保存的密钥」检查餐照识别。"
        } catch { note = error.localizedDescription }
    }
}
