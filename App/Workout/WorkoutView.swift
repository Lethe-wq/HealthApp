import SwiftUI
import SwiftData

extension Color {
    static let gymPine = Color(red: 0.12, green: 0.43, blue: 0.32)
}

private enum GymSheet: Identifiable {
    case newPlan, ai, edit(GymPlan), editStarter, library

    var id: String {
        switch self {
        case .newPlan: "new"
        case .ai: "ai"
        case .edit(let plan): plan.id.uuidString
        case .editStarter: "starter"
        case .library: "library"
        }
    }
}

struct WorkoutView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \GymPlan.createdAt, order: .reverse) private var plans: [GymPlan]
    @Query(sort: \GymSession.startedAt, order: .reverse) private var sessions: [GymSession]
    @State private var sheet: GymSheet?
    @State private var selectedSession: UUID?
    @State private var errorMessage: String?
    @State private var checkedRecovery = false
    private var active: GymSession? { sessions.first { $0.endedAt == nil } }
    private var finished: [GymSession] { sessions.filter { $0.endedAt != nil } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let active {
                        hero(title: active.title,
                             subtitle: active.pausedAt == nil ? "训练进行中" : "训练已暂停",
                             button: "回到训练", symbol: "play.fill") { selectedSession = active.id }
                    } else {
                        hero(title: "今天练什么？", subtitle: "力量训练", button: "生成训练计划", symbol: "sparkles") { sheet = .ai }
                    }
                }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                Section {
                    if plans.isEmpty {
                        planRow(.starter, edit: { sheet = .editStarter })
                    } else {
                        ForEach(plans) { plan in
                            let program = plan.program
                            if program.days.isEmpty {
                                Label("无法读取「\(plan.title)」，已保留原计划。", systemImage: "exclamationmark.triangle")
                            } else {
                                planRow(program, edit: { sheet = .edit(plan) })
                            }
                        }
                    }
                    Button { sheet = .newPlan } label: { Label("手动创建计划", systemImage: "plus") }
                    if active != nil {
                        Button { sheet = .ai } label: { Label("AI 编排计划", systemImage: "sparkles") }
                    }
                } header: { Text("我的计划") }
                if !finished.isEmpty {
                    Section("训练历史") {
                        ForEach(finished) { session in
                            Button { selectedSession = session.id } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(session.title).foregroundStyle(.primary)
                                        Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("\(session.blocks.reduce(0) { $0 + $1.entries.count }) 组").foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("训练")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { sheet = .library } label: { Image(systemName: "books.vertical") }
                        .accessibilityLabel("动作库")
                }
            }
            .navigationDestination(item: $selectedSession) { id in
                if let session = sessions.first(where: { $0.id == id }) {
                    if session.blocks.isEmpty {
                        ContentUnavailableView("无法读取训练动作", systemImage: "exclamationmark.triangle",
                                               description: Text("已保留原记录，请检查应用版本。"))
                    } else {
                        GymSessionView(session: session, history: finished)
                    }
                }
            }
            .onAppear {
                if !checkedRecovery {
                    checkedRecovery = true
                    selectedSession = active?.id
                }
            }
            .sheet(item: $sheet) { item in
                switch item {
                case .newPlan:
                    GymPlanEditor(program: GymProgram(title: "我的训练计划", days: [GymDay(name: "训练日 1", moves: [])]))
                case .editStarter:
                    GymPlanEditor(program: .starter)
                case .edit(let plan):
                    GymPlanEditor(program: plan.program, existing: plan)
                case .ai:
                    GymAIPlanView()
                case .library:
                    GymCatalogueView()
                }
            }
            .alert("训练记录", isPresented: .constant(errorMessage != nil)) {
                Button("知道了") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func hero(title: String, subtitle: String, button: String, symbol: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(subtitle, systemImage: "dumbbell.fill").font(.subheadline.bold()).foregroundStyle(.white.opacity(0.85))
            Text(title).font(.title.bold()).foregroundStyle(.white)
            Button(action: action) {
                Label(button, systemImage: symbol).font(.subheadline.bold())
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .foregroundStyle(Color.gymPine).background(.white, in: Capsule())
            }.buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(LinearGradient(colors: [.gymPine, Color(red: 0.08, green: 0.28, blue: 0.23)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func planRow(_ plan: GymProgram, edit: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(plan.title).font(.headline)
                Spacer()
                Button(action: edit) { Image(systemName: "pencil") }
                    .accessibilityLabel("编辑\(plan.title)")
            }
            ForEach(plan.days) { day in
                Button {
                    start(plan, day: day)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(day.name).font(.subheadline).foregroundStyle(.primary)
                            Text("\(day.moves.count) 个动作 · \(day.moves.reduce(0) { $0 + $1.sets }) 组")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "play.circle.fill").font(.title2)
                    }
                }.disabled(active != nil).accessibilityLabel("开始\(day.name)")
            }
        }
        .padding(.vertical, 5).buttonStyle(.borderless)
    }

    private func start(_ program: GymProgram, day: GymDay) {
        if let active { selectedSession = active.id; return }
        guard program.valid else { errorMessage = "请先编辑计划并加入动作。"; return }
        do {
            // Check the store as well as the list; rapid taps can precede the next @Query update.
            let open = FetchDescriptor<GymSession>(predicate: #Predicate { $0.endedAt == nil })
            if let existing = try context.fetch(open).first { selectedSession = existing.id; return }
            if plans.isEmpty { context.insert(GymPlan(program)) }
            let session = GymSession(title: "\(program.title) · \(day.name)", day: day)
            context.insert(session)
            try context.save()
            selectedSession = session.id
        } catch {
            context.rollback()
            errorMessage = "无法保存本次训练。\(error.localizedDescription)"
        }
    }
}

struct GymCatalogueView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    var excludingID: String? = nil
    var onSelect: ((GymMove) -> Void)? = nil

    var body: some View {
        NavigationStack {
            List {
                ForEach(GymMove.all.filter(matches)) { move in
                    if let onSelect {
                        Button { onSelect(move); dismiss() } label: { details(move) }
                    } else {
                        details(move)
                    }
                }
                Section {
                    Link("Free Exercise DB · 公有领域动作数据", destination: URL(string: "https://github.com/yuhonas/free-exercise-db")!)
                        .font(.footnote)
                }
            }
            .searchable(text: $search, prompt: "搜索动作、别名、肌群或器械")
            .navigationTitle(onSelect == nil ? "动作库" : "选择动作")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
    }

    private func matches(_ move: GymMove) -> Bool {
        move.id != excludingID && (search.isEmpty || [move.name, move.alias, move.id, move.equipment, move.muscle]
            .joined(separator: " ").localizedCaseInsensitiveContains(search))
    }

    private func details(_ move: GymMove) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(move.name).font(.headline).foregroundStyle(.primary)
            Text("\(move.equipment) · \(move.muscle) · \(move.alias)").font(.caption).foregroundStyle(.secondary)
            Text(move.cue).font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3)
    }
}
