import SwiftUI

struct VesselList: View {
    @EnvironmentObject private var settings: AppSettings
    var select: ((Vessel) -> Void)?
    @State private var name = ""
    @State private var volume = ""

    private var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section {
                ForEach(settings.vessels) { vessel in
                    if let select {
                        Button { select(vessel) } label: {
                            Label(vessel.description, systemImage: "plus.circle")
                        }
                    } else {
                        LabeledContent(vessel.name, value: "\(vessel.milliliters) 毫升")
                    }
                }.onDelete { settings.vessels.remove(atOffsets: $0) }
                if settings.vessels.isEmpty { Text("还没有保存餐具").foregroundStyle(.secondary) }
            } header: { Text("我的餐具") } footer: {
                Text(select == nil ? "左滑可移除。仅保存在本机。" : "点选后将容量填入 AI 输入框。只有点击识别才会发送，可先补充装了几成、吃了多少。")
            }
            Section {
                TextField("名称，例如家里的饭碗", text: $name)
                LabeledContent("容量（毫升）") {
                    TextField("例如 350", text: $volume).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                }
                Button("保存餐具") {
                    guard let ml = Int(volume) else { return }
                    settings.vessels.append(Vessel(name: title, milliliters: ml))
                    name = ""
                    volume = ""
                }.disabled(!(1...30).contains(title.count) || !(1...50_000).contains(Int(volume) ?? 0))
            } header: { Text("添加餐具") } footer: {
                Text("填写装满时的容量。不同食物的密度不同，容量不能直接换算成重量。")
            }
        }.journalForm().navigationTitle("餐具参考").navigationBarTitleDisplayMode(.inline)
    }
}

struct PersonalizationView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var confirmClear = false

    var body: some View {
        List {
            Section {
                NavigationLink("我的餐具") { VesselList() }
            }
            Section {
                if settings.samples.isEmpty {
                    ContentUnavailableView("暂无份量对照", systemImage: "scalemass",
                        description: Text("应用 AI 识别后，开启「保存本次 AI 份量对照」，确认记餐后即可查看。"))
                } else {
                    breakdown(by: \.model)
                }
            } header: { Text("模型 · 平均绝对偏差率") } footer: {
                Text("每项取估算与确认份量之差的绝对值，除以确认量后求平均。确认量可能未经称量，未修改项也参与计算。这里反映你的调整习惯，不能直接衡量模型准确率。")
            }
            if !settings.samples.isEmpty {
                Section("食物 · 平均绝对偏差率") { breakdown(by: \.name) }
                Section {
                    ForEach(Array(settings.samples.prefix(20).enumerated()), id: \.offset) { _, item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).font(.headline)
                            Text("\(item.model) · \(item.estimated.mealNumber(2)) → \(item.confirmed.mealNumber(2)) \(item.basis.unit)")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Button("清除全部份量对照", role: .destructive) { confirmClear = true }
                } header: { Text("最近对照 · 估算 → 确认") }
                footer: { Text("仅本机保留最近 500 项，列表展示最近 20 项。清除不影响餐食和份量纠错记录。") }
            }
        }.journalForm().navigationTitle("餐具与识别统计").navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("清除全部份量对照？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清除", role: .destructive) { settings.clearSamples() }
            }
    }

    private func breakdown(by key: KeyPath<EstimateSample, String>) -> some View {
        let groups = Dictionary(grouping: settings.samples, by: { $0[keyPath: key] })
        return ForEach(groups.keys.sorted(), id: \.self) { name in
            if let rows = groups[name] {
                let average = rows.reduce(0.0) { $0 + $1.absolutePercent } / Double(rows.count)
                LabeledContent(name, value: "\(rows.count) 项 · \(average.mealNumber(1))%").monospacedDigit()
            }
        }
    }
}
