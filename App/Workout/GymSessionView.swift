import SwiftUI
import SwiftData

struct GymSessionView: View {
    @Environment(\.journalStyle) private var style
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let session: GymSession
    let history: [GymSession]
    @State private var replacing: GymBlock?
    @State private var confirmEnd = false
    @State private var errorMessage: String?
    @State private var previousSets: [String: GymSession.History] = [:]
    @FocusState private var editing: Bool

    private var finished: Bool { session.endedAt != nil }
    private var paused: Bool { session.pausedAt != nil }

    var body: some View {
        let blocks = session.blocks
        let completedCount = blocks.reduce(0) { $0 + $1.entries.count }
        let exercises = Set(blocks.map(\.goal.exerciseID))
        List {
            Section {
                VStack(alignment: .leading, spacing: 9) {
                    Text(session.title).font(.headline)
                    Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.secondary).font(.caption)
                    if finished {
                        LabeledContent(clock(session.durationSeconds), value: "已完成 \(completedCount) 组")
                            .font(.subheadline.bold()).monospacedDigit()
                    }
                }.padding(.vertical, 4)
            }
            ForEach(blocks) { block in
                Section {
                    blockCard(block)
                } header: {
                    if let move = GymMove.byID[block.goal.exerciseID] {
                        Text("\(move.muscle) · \(move.equipment)")
                    }
                }
            }
            if !finished {
                Section {
                    Button(completedCount == 0 ? "放弃本次训练" : "结束并保存训练", role: completedCount == 0 ? .destructive : nil) {
                        editing = false
                        confirmEnd = true
                    }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if !finished {
                statusBar(completed: completedCount, total: blocks.reduce(0) { $0 + $1.goal.sets })
            }
        }
        .scrollContentBackground(.hidden).background(style.paper)
        .listSectionSpacing(.compact)
        .navigationTitle(finished ? "训练详情" : (paused ? "已暂停" : "训练中"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: exercises) {
            guard !finished else { return }
            previousSets = GymSession.previousSets(for: exercises, before: session, in: history)
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成输入") { editing = false } }
        }
        .sheet(item: $replacing) { block in
            GymCatalogueView(excludingID: block.goal.exerciseID) { move in
                session.replace(block.id, with: move.id)
                save()
            }
        }
        .confirmationDialog(completedCount == 0 ? "放弃这次空训练？" : "保存本次已完成的训练组？",
                            isPresented: $confirmEnd, titleVisibility: .visible) {
            if completedCount == 0 {
                Button("放弃本次训练", role: .destructive) {
                    context.delete(session)
                    if save() { dismiss() }
                }
            } else {
                Button("结束并保存") { session.finish(); if save() { dismiss() } }
            }
            Button("返回", role: .cancel) {}
        }
        .alert("保存失败", isPresented: .constant(errorMessage != nil)) {
            Button("知道了") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .onChange(of: phase) { _, newPhase in
            if newPhase != .active && context.hasChanges { save() }
        }
    }

    private func statusBar(completed: Int, total: Int) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { time in
            VStack(spacing: 8) {
                HStack {
                    Label(clock(session.elapsed(at: time.date)), systemImage: "timer")
                    Spacer()
                    Text("\(completed) / \(total) 组")
                    Spacer()
                    Button {
                        editing = false
                        if paused { session.resume() } else { session.pause() }
                        save()
                    } label: {
                        Label(paused ? "继续" : "暂停", systemImage: paused ? "play.fill" : "pause.fill")
                            .frame(minHeight: 30)
                    }.buttonStyle(.bordered).accessibilityLabel(paused ? "继续训练" : "暂停训练")
                }
                if let end = session.restUntil, end > time.date {
                    HStack {
                        Label("组间休息 \(clock(ceil(end.timeIntervalSince(time.date))))", systemImage: "hourglass")
                        Spacer()
                        Button("跳过") { session.restUntil = nil; save() }.frame(minHeight: 32)
                    }.foregroundStyle(style.ink)
                }
                ProgressView(value: Double(completed), total: Double(max(1, total)))
                    .accessibilityLabel("训练进度")
            }.font(.subheadline.bold()).monospacedDigit()
                .padding(.horizontal, 20).padding(.bottom, 10).background(style.paper)
        }
    }

    @ViewBuilder
    private func blockCard(_ block: GymBlock) -> some View {
        let move = GymMove.byID[block.goal.exerciseID]
        let previous = finished ? nil : previousSets[block.goal.exerciseID]
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(move?.name ?? block.goal.exerciseID).font(.headline)
                    Text("\(block.goal.sets) 组 × \(block.goal.reps) 次 · 休息 \(block.goal.rest) 秒")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !finished && !paused && block.entries.count < block.goal.sets {
                    Button { editing = false; replacing = block } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                        .buttonStyle(.borderless).accessibilityLabel("替换动作")
                }
            }
            if !finished, let move {
                DisclosureGroup("动作提示") { Text(move.cue).frame(maxWidth: .infinity, alignment: .leading) }
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let previous {
                VStack(alignment: .leading, spacing: 4) {
                    Text("上次实绩 · \(previous.date.formatted(.dateTime.month().day()))").font(.caption.bold())
                    Text(previous.entries.enumerated().map { i, set in "第\(i + 1)组 \(values(set))" }.joined(separator: "　"))
                        .font(.footnote).monospacedDigit()
                }
                .foregroundStyle(.secondary)
            }
            ForEach(Array(block.entries.enumerated()), id: \.element.id) { index, set in
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(style.tint)
                    Text("第 \(index + 1) 组")
                    Spacer()
                    Text(values(set)).monospacedDigit()
                }.font(.subheadline)
            }
            if !finished && block.entries.count < block.goal.sets {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("第 \(block.entries.count + 1) 组").font(.subheadline.bold())
                        Spacer()
                        if let previous, !previous.entries.isEmpty {
                            Button("沿用上次") {
                                let index = min(block.entries.count, previous.entries.count - 1)
                                let entry = previous.entries[index]
                                session.setDraft(block.id, weight: weightString(entry.weight), reps: String(entry.reps))
                                save()
                            }.buttonStyle(.borderless).font(.caption)
                        }
                    }
                    HStack(spacing: 8) {
                        TextField("重量", text: draft(block, weight: true))
                            .keyboardType(.decimalPad).accessibilityLabel("重量，千克")
                        Text("kg").foregroundStyle(.secondary)
                        TextField("次数", text: draft(block, weight: false))
                            .keyboardType(.numberPad).accessibilityLabel("次数")
                        Text("次").foregroundStyle(.secondary)
                        Button {
                            editing = false
                            if session.record(block.id) { save() }
                        } label: {
                            Image(systemName: "checkmark").font(.body.bold()).frame(minWidth: 28, minHeight: 25)
                        }
                        .buttonStyle(.borderedProminent).tint(style.onWhite).foregroundStyle(.white)
                        .disabled(block.pendingSet == nil).accessibilityLabel("记录这一组")
                    }.textFieldStyle(.roundedBorder).focused($editing)
                }.disabled(paused)
            }
            if finished && block.entries.isEmpty { Text("未记录训练组").font(.footnote).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 4)
    }

    private func draft(_ block: GymBlock, weight: Bool) -> Binding<String> {
        Binding {
            guard let current = session.blocks.first(where: { $0.id == block.id }) else { return "" }
            return weight ? current.weightText : current.repText
        } set: { text in
            if weight { session.setDraft(block.id, weight: text) }
            else { session.setDraft(block.id, reps: text) }
            save()
        }
    }

    private func values(_ entry: GymSet) -> String {
        "\(entry.weight.formatted()) kg × \(entry.reps) 次"
    }

    private func weightString(_ number: Double) -> String {
        number == number.rounded() ? String(Int(number)) : String(number)
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    @discardableResult
    private func save() -> Bool {
        do { try context.save(); return true }
        catch {
            context.rollback()
            errorMessage = error.localizedDescription
            return false
        }
    }
}
