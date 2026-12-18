import SwiftUI

struct AISettingsView: View {
    @Environment(\.journalStyle) private var style
    @EnvironmentObject private var settings: AppSettings
    @State private var hasKey = false
    @State private var verified = false
    @State private var confirmTest = false
    @State private var keyTest: Task<Void, Never>?
    @State private var testResponse: AIResponse?
    @State private var note: String?

    private var provider: AIProvider { settings.provider }

    var body: some View {
        Form {
            Section {
                Picker("服务提供商", selection: Binding(get: { provider }, set: { settings.select($0) })) {
                    ForEach(AIProvider.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("当前模型", selection: $settings.model) {
                    ForEach(provider.models, id: \.self) { model in
                        Text(model == "gpt-6.2-sol" ? "GPT-6.2 Sol" : model).tag(model)
                    }
                }
                NavigationLink {
                    APIKeyEditor(provider: provider, hasKey: hasKey) { saved in
                        hasKey = saved
                        resetTest()
                    }
                } label: {
                    LabeledContent("API Key", value: hasKey ? "已保存" : "未设置")
                }
            } footer: {
                Text("模型和密钥分别保存。切换即生效，不自动转发请求。")
            }
            Section {
                Button { confirmTest = true } label: {
                    if keyTest != nil {
                        HStack { ProgressView(); Text("正在识别示例餐照…") }
                    } else {
                        Label("测试连接", systemImage: "checkmark.shield")
                    }
                }
                .disabled(!hasKey)
                .confirmationDialog("测试将按当前模型计费", isPresented: $confirmTest, titleVisibility: .visible) {
                    Button("确认测试") { testSavedKey() }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("向\(provider.rawValue) 的 \(settings.model) 发送一次内置香蕉图片。不会发送个人照片或健康数据，也不会写入日记。")
                }
                if verified {
                    Label("本次连接成功", systemImage: "checkmark.circle.fill").foregroundStyle(style.ink)
                }
                if let testResponse { AIResponseButton(response: testResponse) }
            } footer: {
                if hasKey && !verified {
                    Text("密钥已保存，本次尚未验证连接。测试使用示例图片，按模型计费。")
                } else if !hasKey {
                    Text("先在「API Key」中保存\(provider.rawValue)密钥。")
                }
            }
            Section("隐私") {
                SummarySwitch(provider: provider)
                NavigationLink("数据发送与隐私说明") {
                    Form {
                        Section("发送给\(provider.rawValue)的数据") {
                            Text("识别餐照会发送选中的图片。饮食建议可能使用已确认餐食、饮食目标、偏好与忌口。")
                            Text(SummarySwitch.details)
                        }
                        Section("密钥与费用") {
                            Text("密钥仅保存在本机系统钥匙串。请求按所选服务的 API 账户计费。")
                            if provider == .openAI { Text("OpenAI 官方 API 使用独立的项目密钥和账单。") }
                        }
                        Section("测试图片") {
                            Text("[Banana-Single](https://commons.wikimedia.org/wiki/File:Banana-Single.jpg) · Evan-Amos · 已缩小 · [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/)")
                        }
                    }.journalForm().navigationTitle("数据发送与隐私说明")
                }
            }
        }
        .journalForm().navigationTitle("AI 服务")
        .disabled(keyTest != nil)
        .onAppear { refreshKeyStatus() }
        .onChange(of: settings.model) { _, _ in resetTest(); refreshKeyStatus() }
        .onDisappear { keyTest?.cancel() }
        .alert("AI 服务", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {
            Button("好") { note = nil }
        } message: { Text(note ?? "") }
    }

    private func refreshKeyStatus() {
        do { hasKey = try KeyVault.read(provider) != nil }
        catch { hasKey = false; note = error.localizedDescription }
    }

    private func resetTest() {
        verified = false
        testResponse = nil
    }

    private func testSavedKey() {
        let model = settings.model
        resetTest()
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
                    verified = true
                    note = items.isEmpty ? "\(model) 连接成功，但没能识别示例图。"
                        : "\(model) 连接成功。示例图识别结果：\(items.map(\.name).joined(separator: "、"))。未计入饮食记录。"
                }
            } catch {
                if !Task.isCancelled { note = "\(model) · \(error.localizedDescription)" }
            }
        }
    }
}

private struct APIKeyEditor: View {
    @Environment(\.dismiss) private var dismiss
    let provider: AIProvider
    let hasKey: Bool
    let changed: (Bool) -> Void
    @State private var key = ""
    @State private var confirmingRemove = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                SecureField(hasKey ? "输入新密钥以替换" : "粘贴 API Key", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
            } header: {
                Text("\(provider.rawValue) API Key")
            } footer: {
                Text("保存到本机系统钥匙串。已保存的密钥不会回显或包含在备份中。")
            }
            if hasKey {
                Section {
                    Button("移除已保存的密钥", role: .destructive) { confirmingRemove = true }
                        .confirmationDialog("移除本机保存的\(provider.rawValue)密钥？", isPresented: $confirmingRemove,
                                            titleVisibility: .visible) {
                            Button("移除密钥", role: .destructive) { changeKey(remove: true) }
                        }
                }
            }
        }
        .journalForm().navigationTitle("API Key")
        .modifier(EditActions(changed: !key.isEmpty, canSave: !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            changeKey(remove: false)
        })
        .alert("密钥未更新", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func changeKey(remove: Bool) {
        do {
            if remove { try KeyVault.remove(provider) }
            else { try KeyVault.set(AIWire.normalizedKey(key, for: provider), for: provider) }
            key = ""
            changed(!remove)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}

struct SummarySwitch: View {
    let provider: AIProvider
    @AppStorage(AIProvider.zhipu.summaryKey) private var shareHealth = false
    @AppStorage(AIProvider.openAI.summaryKey) private var shareOpenAI = false

    static let details = "开启后，仅向所选服务附上近七天体重变化、平均步数、平均活动能量和训练次数。"

    var body: some View {
        Toggle("允许\(provider.rawValue)使用健康摘要", isOn: provider == .openAI ? $shareOpenAI : $shareHealth)
    }
}
