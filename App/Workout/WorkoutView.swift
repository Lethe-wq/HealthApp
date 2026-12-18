import SwiftUI
import SwiftData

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
    @Environment(\.journalStyle) private var style
    @Environment(\.modelContext) private var context
    @Query(sort: \GymPlan.createdAt, order: .reverse) private var plans: [GymPlan]
    @Query(sort: \GymSession.startedAt, order: .reverse) private var sessions: [GymSession]
    @State private var sheet: GymSheet?
    @State private var selectedSession: UUID?
    @State private var errorMessage: String?
    @State private var selectedDay: UUID?
    @State private var checkedRecovery = false
    private var active: GymSession? { sessions.first { $0.endedAt == nil } }
    private var finished: [GymSession] { sessions.filter { $0.endedAt != nil } }

    var body: some View {
        NavigationStack {
            List {
                let defaultPlan = plans.isEmpty ? GymProgram.starter : plans.lazy.map(\.program).first(where: \.valid)
                Section {
                    if let active {
                        hero(title: active.title,
                             subtitle: active.pausedAt == nil ? "训练进行中" : "训练已暂停",
                             button: "回到训练", symbol: "play.fill") { selectedSession = active.id }
                    } else if let plan = defaultPlan,
                              let day = plan.days.first(where: { $0.id == selectedDay }) ?? plan.days.first {
                        hero(title: day.name, subtitle: plan.title, button: "开始\(day.name)", symbol: "play.fill",
                             program: plan, day: day) { start(plan, day: day) }
                    } else {
                        hero(title: "创建训练计划", subtitle: "力量训练", button: "手动创建", symbol: "plus") { sheet = .newPlan }
                    }
                }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                Section {
                    if plans.isEmpty, let defaultPlan {
                        planRow(defaultPlan, edit: { sheet = .editStarter })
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
                    Button { sheet = .ai } label: { Label("AI 编排计划", systemImage: "sparkles") }
                } header: { Text("我的计划") }
                if !finished.isEmpty {
                    Section("训练历史") {
                        ForEach(finished) { session in
                            Button { selectedSession = session.id } label: {
                                HStack {
                                    let blocks = session.blocks
                                    let count = blocks.filter { !$0.entries.isEmpty }.count
                                    let sets = blocks.reduce(0) { $0 + $1.entries.count }
                                    let minutes = Int(session.durationSeconds / 60)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(session.title).foregroundStyle(Color.primary)
                                        Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
                                        Text("\(minutes == 0 ? "不足 1 分钟" : "\(minutes) 分钟") · \(count) 个动作 · \(sets) 组")
                                            .font(.subheadline.weight(.medium)).foregroundStyle(style.ink)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden).background(style.paper)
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

    private func hero(title: String, subtitle: String, button: String, symbol: String,
                      program: GymProgram? = nil, day: GymDay? = nil, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(subtitle, systemImage: "dumbbell.fill").font(.subheadline.bold()).foregroundStyle(.white.opacity(0.85))
            if let program, program.days.count > 1 {
                Menu {
                    ForEach(program.days) { candidate in
                        Button(candidate.name) { selectedDay = candidate.id }
                    }
                } label: {
                    Label(title, systemImage: "chevron.up.chevron.down").font(.title.bold()).foregroundStyle(.white)
                }.buttonStyle(.plain).accessibilityHint("切换训练日")
            } else {
                Text(title).font(.title.bold()).foregroundStyle(.white)
            }
            if let day {
                Text("\(day.moves.count) 个动作  ·  \(day.moves.reduce(0) { $0 + $1.sets }) 组")
                    .font(.subheadline.weight(.medium)).foregroundStyle(style.highlight)
            }
            Button(action: action) {
                Label(button, systemImage: symbol).font(.subheadline.bold())
                    .padding(.horizontal, 18).frame(minHeight: 44)
                    .foregroundStyle(style.onWhite).background(.white, in: Capsule())
            }.buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(style.hero)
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
                            Text(day.name).font(.subheadline).foregroundStyle(Color.primary)
                            Text("\(day.moves.count) 个动作 · \(day.moves.reduce(0) { $0 + $1.sets }) 组")
                                .font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
                        }
                        Spacer()
                        Image(systemName: "play.circle.fill").font(.title2)
                    }
                }.disabled(active != nil).accessibilityLabel("开始\(plan.title) · \(day.name)")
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
    @State private var muscle = ""
    @State private var equipment = ""
    var excludingID: String? = nil
    var onSelect: ((GymMove) -> Void)? = nil

    var body: some View {
        NavigationStack {
            List {
                let moves = GymMove.all.filter(matches)
                if moves.isEmpty {
                    ContentUnavailableView {
                        Label("没有匹配的动作", systemImage: "magnifyingglass")
                    } actions: {
                        Button("清除筛选") { search = ""; muscle = ""; equipment = "" }
                    }
                }
                ForEach(moves) { move in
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
            .journalForm()
            .safeAreaInset(edge: .top) {
                HStack {
                    filterMenu("全部肌群", value: $muscle, options: GymMove.all.map(\.muscle))
                    filterMenu("全部器械", value: $equipment, options: GymMove.all.map(\.equipment))
                }.padding(.horizontal).padding(.vertical, 6).background(.bar)
            }
            .searchable(text: $search, prompt: "搜索动作、别名、肌群或器械")
            .navigationTitle(onSelect == nil ? "动作库" : "选择动作")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
    }

    private func filterMenu(_ title: String, value: Binding<String>, options: [String]) -> some View {
        let current = value.wrappedValue.isEmpty ? title : value.wrappedValue
        return Menu {
            Picker(title, selection: value) {
                Text(title).tag("")
                ForEach(Set(options).sorted(), id: \.self) { Text($0).tag($0) }
            }
        } label: {
            HStack {
                Text(current)
                Image(systemName: "chevron.down").font(.caption)
            }.frame(maxWidth: .infinity, minHeight: 40)
                .background(.tint.opacity(0.1), in: Capsule())
        }.font(.subheadline.bold()).accessibilityLabel(current)
    }

    private func matches(_ move: GymMove) -> Bool {
        (muscle.isEmpty || muscle == move.muscle) && (equipment.isEmpty || equipment == move.equipment) &&
        move.id != excludingID && (search.isEmpty || [move.name, move.alias, move.id, move.equipment, move.muscle]
            .joined(separator: " ").localizedCaseInsensitiveContains(search))
    }

    private func details(_ move: GymMove) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(move.name).font(.headline).foregroundStyle(Color.primary)
            Text("\(move.equipment) · \(move.muscle) · \(move.alias)").font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
            Text(move.cue).font(.subheadline).foregroundStyle(Color(uiColor: .secondaryLabel))
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3)
    }
}
