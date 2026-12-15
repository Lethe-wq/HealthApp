import SwiftUI
import UniformTypeIdentifiers

/// Holds only the return value of the current action. Never persists prompts, headers or results.
struct AIResponseButton: View {
    let response: AIResponse
    @State private var showing = false

    var body: some View {
        Button {
            showing = true
        } label: {
            Label("查看完整返回", systemImage: "doc.text.magnifyingglass")
        }
        .sheet(isPresented: $showing) { AIResponseDetail(response: response) }
    }
}

private struct AIResponseDetail: View {
    @Environment(\.dismiss) private var dismiss
    let response: AIResponse
    @State private var showJSON = false
    @State private var copied = false

    private var text: String { showJSON ? response.body : response.message }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text(response.model).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Picker("返回内容", selection: $showJSON) {
                    Text("模型原文").tag(false)
                    Text("完整响应 JSON").tag(true)
                }.pickerStyle(.segmented)
                ScrollView {
                    Text(verbatim: text.isEmpty ? "未返回正文，可查看完整响应 JSON。" : text)
                        .font(showJSON ? .system(.footnote, design: .monospaced) : .body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.id(showJSON)
                Text("仅在本次结果中显示。复制内容可能包含个人信息。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle("AI 完整返回").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(copied ? "已复制" : "复制全文") {
                        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]],
                                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
                        copied = true
                    }.disabled(text.isEmpty)
                }
            }
            .onChange(of: showJSON) { _, _ in copied = false }
        }
    }
}
