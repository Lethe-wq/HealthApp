import SwiftUI
import SwiftData

struct GymPlanEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var program: GymProgram
    @State private var errorMessage: String?
    let existing: GymPlan?
    let response: AIResponse?

    init(program: GymProgram, existing: GymPlan? = nil, response: AIResponse? = nil) {
        _program = State(initialValue: program)
        self.existing = existing
        self.response = response
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("计划名称") { TextField("例如：每周三练", text: $program.title) }
                if let response { AIResponseButton(response: response) }
                Section {
                    ForEach($program.days) { $day in
                        NavigationLink {
                            GymDayEditor(day: $day)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(day.name)
                                Text("\(day.moves.count) 个动作 · \(day.moves.reduce(0) { $0 + $1.sets }) 组")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.onDelete { program.days.remove(atOffsets: $0) }
                    if program.days.count < 7 {
                        Button {
                            program.days.append(GymDay(name: "训练日 \(program.days.count + 1)", moves: []))
                        } label: { Label("添加训练日", systemImage: "plus") }
                    }
                } header: { Text("每周训练安排") }
                  footer: { Text("点开训练日，调整动作顺序、组数、次数和休息时长。每个训练日至少需要一个动作。") }
                if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
            }
            .journalForm().navigationTitle("编辑计划").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).disabled(!program.valid)
                }
            }
        }
    }
    private func save() {
        guard program.valid else { return }
        if let existing { existing.program = program }
        else { context.insert(GymPlan(program)) }
        do { try context.save(); dismiss() }
        catch {
            context.rollback()
            errorMessage = "保存失败。\(error.localizedDescription)"
        }
    }
}

private struct GymDayEditor: View {
    @Binding var day: GymDay
    @State private var showLibrary = false

    var body: some View {
        Form {
            Section("训练日名称") { TextField("训练日", text: $day.name) }
            Section("动作顺序") {
                ForEach($day.moves) { $goal in
                    DisclosureGroup {
                        Stepper("目标 \(goal.sets) 组", value: $goal.sets, in: 1...12)
                        Stepper("每组 \(goal.reps) 次", value: $goal.reps, in: 1...100)
                        Stepper("组间休息 \(goal.rest) 秒", value: $goal.rest, in: 0...600, step: 5)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(GymMove.byID[goal.exerciseID]?.name ?? goal.exerciseID)
                            Text("\(goal.sets) 组 × \(goal.reps) 次 · 休息 \(goal.rest) 秒")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { day.moves.remove(atOffsets: $0) }
                .onMove { day.moves.move(fromOffsets: $0, toOffset: $1) }
                if day.moves.count < 12 {
                    Button { showLibrary = true } label: { Label("添加动作", systemImage: "plus") }
                }
            }
        }
        .journalForm().navigationTitle("训练日").navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .sheet(isPresented: $showLibrary) {
            GymCatalogueView { move in day.moves.append(GymPrescription(exerciseID: move.id)) }
        }
    }
}

struct GymAIPlanView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var health: HealthStore
    @State private var experience = "刚开始"
    @State private var frequency = 3
    @State private var minutes = 45
    @State private var equipment: Set<String> = ["哑铃"]
    @State private var busy = false
    @State private var request: Task<Void, Never>?
    @State private var proposal: GymProgram?
    @State private var response: AIResponse?
    @State private var errorMessage: String?

    var body: some View {
        if let proposal {
            GymPlanEditor(program: proposal, response: response)
        } else {
            NavigationStack {
                Form {
                    Section("训练习惯") {
                        Picker("训练经验", selection: $experience) {
                            ForEach(["刚开始", "规律训练", "经验丰富"], id: \.self) { Text($0) }
                        }
                        Stepper("每周 \(frequency) 天", value: $frequency, in: 1...7)
                        Stepper("每次 \(minutes) 分钟", value: $minutes, in: 15...120, step: 5)
                    }
                    Section {
                        ForEach(GymMove.optionalEquipment, id: \.self) { kind in
                            Toggle(kind, isOn: Binding(get: { equipment.contains(kind) }, set: {
                                if $0 { equipment.insert(kind) } else { equipment.remove(kind) }
                            }))
                        }
                    } header: { Text("可用器械") } footer: { Text("徒手动作始终可用。") }
                    if let errorMessage {
                        Section {
                            Text(errorMessage).foregroundStyle(.secondary)
                            if let response { AIResponseButton(response: response) }
                            Button("使用本地徒手计划") { response = nil; proposal = .starter }
                        }
                    }
                    Section {
                        Button {
                            request = Task { await generate() }
                        } label: {
                            HStack {
                                if busy { ProgressView() } else { Image(systemName: "sparkles") }
                                Text(busy ? "正在编排…" : "生成并预览")
                            }
                        }
                    } footer: {
                        Text(health.aiSummary(for: settings.provider) == nil ? "将训练条件发送给\(settings.provider.rawValue)生成计划。" : "将训练条件和已允许分享的健康摘要发送给\(settings.provider.rawValue)。")
                    }
                }
                .disabled(busy)
                .journalForm().navigationTitle("AI 训练计划").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { request?.cancel(); dismiss() } } }
            }
            .onDisappear { request?.cancel() }
        }
    }

    @MainActor
    private func generate() async {
        guard !busy else { return }
        busy = true
        response = nil
        errorMessage = nil
        defer { busy = false }
        let moves = GymMove.all.filter { $0.equipment == "徒手" || equipment.contains($0.equipment) }
        let options = moves.map { "\($0.id) | \($0.name) | \($0.equipment) | \($0.muscle)" }.joined(separator: "\n")
        let rules = """
        请用中文编排一个可重复执行的每周力量训练计划。按用户提供的训练经验、每周天数、单次时长和可用动作目录编排。
        每个训练日的动作、组数、休息和总量应适应该经验与时长。每个动作只用目录中的准确 ID。
        只返回 JSON 对象 {"title":"计划名称","days":[{"name":"训练日名称","moves":[{"exerciseID":"动作 ID","sets":3,"reps":8,"rest":90}]}]}。
        days 项数必须等于每周天数，每天 1–12 个动作，每个动作 1–12 组、每组 1–100 次、组间休息 0–600 秒。
        """
        do {
            let summary = health.aiSummary(for: settings.provider).map { "\n已授权的健康摘要 \($0)" } ?? ""
            let input = "经验 \(experience)，每周 \(frequency) 天，每次约 \(minutes) 分钟。\n动作目录\n\(options)\(summary)"
            let prompt = AIPrompt(instructions: rules, input: input, output: .training)
            let result = try await AIClient.complete(prompt: prompt, model: settings.model)
            try Task.checkCancellation()
            response = result
            proposal = try GymPlanner.decode(result.content, allowed: Set(moves.map(\.id)), frequency: frequency)
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }
}
