import SwiftUI

struct HealthSettingsView: View {
    @EnvironmentObject private var health: HealthStore
    @State private var showAccess = false

    var body: some View {
        Form {
            Section {
                if health.available {
                    Button("管理健康数据访问") { showAccess = true }.disabled(health.isRequesting)
                    if health.isRequesting || health.isLoading {
                        ProgressView(health.isRequesting ? "正在等待系统授权…" : "正在读取健康数据…")
                    }
                    if let message = health.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                } else {
                    Label("此设备无法读取 Apple 健康数据。", systemImage: "heart.slash")
                }
            } footer: {
                if health.available {
                    Text("已选择 \(health.selected.count) 项。实际读取权限由系统「健康」App 管理。")
                }
            }
            Section {
                ForEach(AIProvider.allCases, id: \.self) { SummarySwitch(provider: $0) }
            } header: {
                Text("向 AI 分享健康摘要")
            } footer: {
                Text(SummarySwitch.details)
            }
        }
        .journalForm().navigationTitle("Apple 健康")
        .modifier(HealthAccessPresenter(isPresented: $showAccess))
    }
}

struct HealthAccessPresenter: ViewModifier {
    @EnvironmentObject private var health: HealthStore
    @Binding var isPresented: Bool
    @State private var submittedChoices: Set<HealthMetric>?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented, onDismiss: {
                // HealthKit needs a free presentation host after the picker closes.
                guard let selection = submittedChoices else { return }
                submittedChoices = nil
                Task { await health.requestAccess(selection) }
            }) {
                HealthAccessSheet(choices: health.selected) { submittedChoices = $0 }
            }
    }
}

private struct HealthAccessSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var choices: Set<HealthMetric>
    let submit: (Set<HealthMetric>) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(HealthMetric.allCases) { metric in
                        Toggle(metric.name, isOn: Binding(get: { choices.contains(metric) }, set: { enabled in
                            if enabled { choices.insert(metric) } else { choices.remove(metric) }
                        }))
                    }
                } footer: {
                    Text("点「应用」后请在系统页面确认。向 AI 分享摘要需另行开启。")
                }
                Section {
                    DisclosureGroup("如何选择健康数据") {
                        Text("动态预算需要活动能量。加选静息能量可估算日均消耗，体重可用于饮食记录校准。")
                        Text("动态预算、静息能量、维持热量估算及身体测量指标不加入 AI 摘要。")
                    }.font(.subheadline)
                }
            }
            .journalForm().navigationTitle("健康数据访问")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        submit(choices)
                        dismiss()
                    }
                }
            }
        }
    }
}
