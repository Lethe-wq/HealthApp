import SwiftUI

/// A direct entry from onboarding or the weekly report needs its own navigation bar.
struct GoalSheet: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.journalStyle) private var style
    var firstLaunch = false

    var body: some View {
        NavigationStack {
            if firstLaunch {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 12) {
                            Image(systemName: "fork.knife.circle.fill").font(.largeTitle).foregroundStyle(style.highlight)
                            Text("从第一餐开始").font(.title.bold())
                            Text("设置目标后，首页会显示剩余热量和营养进度。也可以先记餐，稍后再设置。")
                                .font(.subheadline)
                        }.padding(.vertical, 12).foregroundStyle(.white).listRowBackground(style.hero)
                    }
                    Section("选择目标设置方式") {
                        option("自动估算", symbol: "function", detail: "根据身体资料和活动水平计算建议值", manual: false)
                        option("手动填写", symbol: "square.and.pencil", detail: "直接填写每日热量和蛋白质目标", manual: true)
                    }
                    Button("稍后设置") { dismiss() }.frame(maxWidth: .infinity)
                }.journalForm().navigationTitle("设置每日目标").navigationBarTitleDisplayMode(.inline)
            } else {
                ProfileEditor(page: .goals, profile: settings.profile, sheetRoot: true)
            }
        }
    }

    private func option(_ title: String, symbol: String, detail: String, manual: Bool) -> some View {
        NavigationLink {
            ProfileEditor(page: .setup, profile: settings.profile, manualSetup: manual, onSaved: { dismiss() })
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title3).foregroundStyle(style.ink)
                    .frame(width: 40, height: 40).background(style.tint.opacity(0.1), in: Circle())
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }.padding(.vertical, 8)
        }.accessibilityLabel(title).accessibilityHint(detail)
    }
}

struct EditActions: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @State private var discard = false
    let changed: Bool
    var sheetRoot = false
    var cancelTitle = "取消"
    let canSave: Bool
    let save: () -> Void

    private func requestExit() {
        if changed { discard = true } else { dismiss() }
    }

    // Leave ordinary pushes to the system's interactive pop gesture. A sheet root
    // or an edited form needs an explicit exit action instead.
    private var guardedSwipe: some Gesture {
        DragGesture(minimumDistance: 18, coordinateSpace: .local)
            .onEnded { drag in
                let delta = drag.translation
                guard drag.startLocation.x <= 24, delta.width >= 60,
                      delta.width > 2 * abs(delta.height) else { return }
                requestExit()
            }
    }

    func body(content: Content) -> some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(changed)
            .simultaneousGesture(changed || sheetRoot ? guardedSwipe : nil)
            .interactiveDismissDisabled(changed)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                if changed || sheetRoot {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(cancelTitle, action: requestExit)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).disabled(!canSave)
                }
            }
            .alert("放弃未保存的修改？", isPresented: $discard) {
                Button("放弃修改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
    }
}

struct ProfileEditor: View {
    @Environment(\.journalStyle) private var style
    enum Page: String {
        case personal = "个人资料"
        case goals = "热量与减重目标"
        case macros = "营养素目标"
        case diet = "饮食偏好与忌口"
        case setup = "设置每日目标"
    }

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    let page: Page
    let sheetRoot: Bool
    let manualSetup: Bool
    let onSaved: (() -> Void)?
    @State private var draft: GoalDraft
    @State private var pending: GoalSaveRequest?
    @State private var note: String?
    @State private var showProfile: Bool
    @FocusState private var editing: Bool

    init(page: Page, profile: PersonalGoals, sheetRoot: Bool = false,
         manualSetup: Bool = false, onSaved: (() -> Void)? = nil) {
        self.manualSetup = manualSetup
        self.onSaved = onSaved
        self.sheetRoot = sheetRoot
        self.page = page
        var initial = GoalDraft(profile)
        if manualSetup { initial.method = .manual }
        _draft = State(initialValue: initial)
        _showProfile = State(initialValue: page == .setup || (!profile.confirmed && profile.weight.isEmpty))
    }

    private var changed: Bool {
        var initial = GoalDraft(settings.profile)
        if manualSetup { initial.method = .manual }
        return draft != initial
    }
    private var editsGoal: Bool { page == .goals || page == .setup }

    var body: some View {
        Form {
            switch page {
            case .personal:
                Section {
                    profileFields
                } footer: {
                    Text("修改资料会更新估算依据。已确认的热量和营养素目标保持不变。")
                }
            case .diet:
                Section("饮食偏好") {
                    TextField("例如，少油、清淡、喜欢面食", text: $draft.profile.preferences, axis: .vertical)
                        .lineLimit(2...5)
                }
                Section {
                    TextField("例如，花生、虾", text: $draft.profile.allergies, axis: .vertical)
                        .lineLimit(2...5)
                } header: {
                    Text("过敏食物与忌口")
                } footer: {
                    Text("请求 AI 饮食建议时会发送偏好和忌口。用餐前请自行核对配料。")
                }
            case .macros:
                if settings.profile.confirmed {
                    Section {
                        LabeledContent("每日基础目标", value: "\(settings.profile.calories.mealNumber(1)) 千卡")
                        field("蛋白质（克）", text: $draft.protein)
                    }
                    Section("碳水和脂肪") { macroFields }
                } else {
                    Section {
                        NavigationLink("设置每日目标") {
                            ProfileEditor(page: .goals, profile: settings.profile)
                        }
                    } footer: {
                        Text("先确认基础热量，再分配蛋白质、碳水和脂肪。")
                    }
                }
            case .setup, .goals:
                goalFields
            }
        }
        .journalForm()
        .navigationTitle(page == .setup ? (manualSetup ? "手动填写" : "自动估算") : page.rawValue)
        .modifier(EditActions(changed: changed, sheetRoot: sheetRoot,
                              cancelTitle: "取消",
                              canSave: editsGoal || changed, save: save))
        .onChange(of: settings.profile) { _, value in draft = GoalDraft(value) }
        .confirmationDialog(pending?.primary.confirmed == false ? "停用每日目标？" : "确认每日基础目标", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { request in
            Button(primaryLabel(request), role: request.primary.confirmed ? nil : .destructive) {
                persist(request.primary)
            }
            if let keep = request.keepCurrent {
                Button(keep.confirmed ? "保留原目标 \(keep.calories.mealNumber(1)) 千卡" : "仅保存设置，不启用热量目标") {
                    persist(keep)
                }
            }
            Button("继续调整", role: .cancel) {}
        } message: { request in
            Text(confirmation(request))
        }
        .alert("请核对设置", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {
            Button("好") { note = nil }
        } message: { Text(note ?? "") }
    }

    @ViewBuilder private var profileFields: some View {
        field("年龄（岁）", text: $draft.profile.age)
        field("身高（厘米）", text: $draft.profile.height)
        field("体重（千克）", text: $draft.profile.weight)
        Picker("公式性别参数", selection: $draft.profile.sex) {
            ForEach(EquationSex.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        Picker("活动水平", selection: $draft.profile.activity) {
            ForEach(ActivityLevel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    @ViewBuilder private var goalFields: some View {
        Section {
            preview.listRowBackground(style.hero)
        }
        if !manualSetup && (page == .setup || draft.method != .manual || showProfile) {
            Section {
                DisclosureGroup("个人资料", isExpanded: $showProfile) { profileFields }
            }
        }
        Section {
            Picker("目标", selection: Binding(get: { draft.profile.direction }, set: { direction in
                if direction == .maintain && draft.method == .weekly { draft.method = .formula }
                draft.profile.direction = direction
            })) {
                Text("减脂").tag(GoalDirection.gradual)
                Text("维持体重").tag(GoalDirection.maintain)
            }.pickerStyle(.segmented)
            field("目标体重（千克）", text: $draft.targetWeight, placeholder: "选填")
            if let kg = Double(draft.targetWeight), let cm = Double(draft.profile.height),
               (100...240).contains(cm), kg / pow(cm / 100, 2) < 18.5 {
                Text("按已填身高计算，目标体重对应的 BMI 偏低，请核对。")
                    .font(.footnote).foregroundStyle(.orange)
            }
        }
        if !manualSetup {
            Section {
                Picker("计算方式", selection: $draft.method) {
                    if draft.profile.direction == .gradual {
                        Text("按每周期望减重").tag(GoalDraft.Method.weekly)
                    }
                    Text(draft.profile.direction == .gradual ? "按维持热量的 90% 估算" : "按维持热量估算")
                        .tag(GoalDraft.Method.formula)
                    if page != .setup { Text("手动设置热量").tag(GoalDraft.Method.manual) }
                }.pickerStyle(.inline).labelsHidden()
                .onChange(of: draft.method) { _, method in
                    if method == .weekly {
                        draft.weeklyOverride = false
                        if draft.weeklyLoss.isEmpty { draft.weeklyLoss = "0.3" }
                    }
                }
            } header: {
                Text("计算方式")
            } footer: {
                if settings.profile.usesWeeklyGoal && !draft.usePace {
                    Text("保存后将停用按周减重计划及其自定义缺口上限。")
                }
            }
        }
        if draft.usePace { weeklyFields }
        if draft.usesManualEnergy {
            Section("每日基础目标") {
                field("热量（千卡）", text: $draft.calories)
                field("蛋白质（克）", text: $draft.protein)
            }
        } else {
            Section {
                field("蛋白质（克）", text: $draft.protein,
                      placeholder: draft.currentEstimate.map { "建议 \($0.protein.mealNumber())" } ?? "未填写")
            } footer: {
                Text("留空时按体重估算。保存后可在「营养素目标」调整。")
            }
        }
        if !manualSetup { Section { explanation } }
        if settings.profile.confirmed {
            Section {
                Button("停用每日目标", role: .destructive) {
                    var next = settings.profile
                    next.confirmed = false
                    next.calories = 0
                    next.protein = 0
                    next.customMacros = nil
                    next.weeklyLossKg = nil
                    next.customDeficitLimits = nil
                    pending = GoalSaveRequest(primary: next, keepCurrent: nil, estimate: nil)
                }
            }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(draft.usesManualEnergy ? "手动基础目标" : "建议每日摄入")
                .font(.subheadline.weight(.medium)).foregroundStyle(style.highlight)
            if let kcal = draft.previewCalories {
                EnergyValue(calories: kcal)
                if let value = draft.currentEstimate {
                    let gap = value.maintenance - kcal
                    let delta = gap >= 0 ? "缺口" : "盈余"
                    Text("维持 \(value.maintenance.mealNumber()) 千卡   ·   \(delta) \(abs(gap).mealNumber()) 千卡")
                        .font(.subheadline)
                    if draft.usesManualEnergy && DeficitLimits.standard.exceeded(by: gap, maintenance: value.maintenance) {
                        Text(DeficitLimits.caution).font(.footnote).foregroundStyle(style.apricot)
                    }
                }
            } else if draft.usesManualEnergy {
                Text("请填写热量和蛋白质").font(.headline)
            } else if draft.usePace && (draft.rate == nil || !draft.deficit.valid) {
                Text("请核对减重速度和缺口上限").font(.headline)
            } else {
                Text("填写资料后查看估算").font(.headline)
                Text("请核对年龄、身高、体重与目标。达到目标或体重偏低时，减重估算可能暂停。").font(.footnote)
            }
            if settings.profile.confirmed {
                Text("当前基础目标 \(settings.profile.calories.mealNumber(1)) 千卡／天")
                    .font(.footnote).foregroundStyle(.white.opacity(0.85))
            }
        }
        .foregroundStyle(.white).padding(.vertical, 8)
    }

    @ViewBuilder private var weeklyFields: some View {
        Section("每周期望减重") {
            field("每周减重（千克）", text: $draft.weeklyLoss)
            Slider(value: Binding(get: { draft.rate ?? 0.3 }, set: {
                draft.weeklyLoss = GoalDraft.input(($0 * 100).rounded() / 100)
            }), in: GoalEstimate.weeklyRange, step: 0.05) {
                Text("每周减重")
            } minimumValueLabel: { Text("0.05") } maximumValueLabel: { Text("1") }
                .accessibilityValue("\(draft.weeklyLoss) 千克")
            if let rate = draft.rate {
                LabeledContent("期望每日缺口", value: "\(GoalEstimate.dailyDeficit(for: rate).mealNumber()) 千卡")
                if let estimate = draft.currentEstimate {
                    LabeledContent("建议摄入") {
                        Text("\(estimate.calories.mealNumber()) 千卡／天")
                            .monospacedDigit().bold().foregroundStyle(style.ink)
                    }
                    WeeklyDeficitView(estimate: estimate, limits: draft.deficit.limits)
                } else if draft.deficit.valid {
                    Text("暂时无法估算，请核对资料和目标体重。").font(.footnote).foregroundStyle(.orange)
                }
            } else {
                Text("请输入 0.05 至 1 千克。").font(.footnote).foregroundStyle(.orange)
            }
        }
        Section {
            DisclosureGroup("高级设置") {
                Toggle("自定义缺口上限", isOn: $draft.deficit.enabled)
                if draft.deficit.enabled {
                    field("每日上限（千卡）", text: $draft.deficit.daily)
                    Toggle("限制维持热量占比", isOn: $draft.deficit.usePercent)
                    if draft.deficit.usePercent {
                        field("占比上限（%）", text: $draft.deficit.percent)
                    }
                    Button("恢复默认缺口上限") { draft.deficit = DeficitDraft() }
                }
                Toggle("保留周计划，手动填写摄入", isOn: $draft.weeklyOverride)
            }
        } footer: {
            if draft.deficit.valid {
                Text("缺口上限 · \((draft.deficit.limits ?? .standard).summary)")
                if draft.currentEstimate == nil && draft.deficit.limits?.relaxesDefault == true {
                    Text(DeficitLimits.caution).foregroundStyle(.orange)
                }
            } else {
                Text(GoalDraft.limitInputHint).foregroundStyle(.orange)
            }
        }
    }

    private var explanation: some View {
        DisclosureGroup("计算依据与说明") {
            if let result = draft.currentEstimate {
                LabeledContent("BMI", value: result.bmi.mealNumber(1))
                LabeledContent("静息消耗", value: "\(result.resting.mealNumber()) 千卡")
                LabeledContent("活动系数 · \(draft.profile.activity.rawValue)",
                               value: "× \(draft.profile.activity.factor.mealNumber(3))")
                LabeledContent("维持热量", value: "\(result.maintenance.mealNumber()) 千卡")
                if draft.usePace {
                    let delta = result.changeFromGradual
                    Text(delta == 0 ? "与默认 10% 缺口相同。" :
                            "相比默认 10% 的方案，每日缺口\(delta > 0 ? "增加" : "减少") \(abs(delta).mealNumber()) 千卡。")
                }
            }
            Text("用填写的身高、体重和年龄按 Mifflin–St Jeor 公式估算静息消耗，再乘活动系数。起始蛋白质按体重每千克 1.4 克估算。")
            Link("静息能量估算的研究依据", destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/2305711/")!)
            if draft.usePace {
                Text("按每千克约 7700 千卡粗估，除以 7 得到每日缺口。水分变化等会影响体重，实际减重速度可能不同。")
                Text("取各项上限中的最小值。默认每天 600 千卡和维持热量的 20%。自定义后仍按每周体重的 1% 封顶，接近目标时进一步缩小。")
                Text("按周建议不低于估算静息消耗，且按公式参数设下限为男性 1500、女性 1200 千卡。这些限制只用于筛查建议。")
                Text("积累 2 至 4 周记录后，可在「趋势 → 减脂周报」查看校准建议。")
                Link("了解快速减重的风险（NIDDK）", destination: URL(string: "https://www.niddk.nih.gov/health-information/digestive-diseases/gallstones/dieting")!)
            }
            Text("仅供一般健康成人参考。孕期、哺乳期、有进食障碍或需要医疗营养管理时，请咨询专业人员。")
        }
    }

    private func field(_ title: String, text: Binding<String>, placeholder: String = "未填写") -> some View {
        LabeledContent(title) {
            TextField(placeholder, text: text).multilineTextAlignment(.trailing)
                .keyboardType(.decimalPad).focused($editing)
                .accessibilityLabel(title)
                .onChange(of: text.wrappedValue) { _, value in
                    if value.contains(",") { text.wrappedValue = value.replacingOccurrences(of: ",", with: ".") }
                }
        }
    }

    private func save() {
        editing = false
        do {
            switch page {
            case .personal, .diet:
                persist(draft.profile)
            case .macros:
                persist(try draft.updatedMacros())
            case .goals, .setup:
                pending = try draft.saveRequest()
            }
        } catch {
            if editsGoal && !draft.usesManualEnergy && draft.currentEstimate == nil { showProfile = true }
            note = error.localizedDescription
        }
    }

    private func persist(_ next: PersonalGoals) {
        do {
            try settings.save(next)
            if let onSaved { onSaved() } else { dismiss() }
        } catch { note = error.localizedDescription }
    }

    @ViewBuilder private var macroFields: some View {
        Toggle("自定义碳水和脂肪目标", isOn: $draft.manualMacros)
            .onChange(of: draft.manualMacros) { _, enabled in
                if enabled, draft.carbs.isEmpty, draft.fat.isEmpty, let estimate = draft.estimatedMacros {
                    draft.carbs = GoalDraft.input(estimate.carbs)
                    draft.fat = GoalDraft.input(estimate.fat)
                }
            }
        if draft.manualMacros {
            field("碳水（克）", text: $draft.carbs)
            field("脂肪（克）", text: $draft.fat)
            if let targets = draft.enteredMacros, let grams = Double(draft.protein), let kcal = Double(draft.calories) {
                let energy = targets.energy(protein: grams)
                let delta = (energy - kcal).rounded()
                let comparison = delta == 0 ? "与热量目标一致" : "较热量目标\(delta > 0 ? "多" : "少") \(abs(delta).mealNumber()) 千卡"
                Text("三项目标合计约 \(energy.mealNumber()) 千卡，\(comparison)。更新热量时，自定义克数保持不变。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else {
            if let targets = draft.estimatedMacros {
                LabeledContent("碳水 · 估算", value: "\(targets.carbs.mealNumber(1)) 克")
                LabeledContent("脂肪 · 估算", value: "\(targets.fat.mealNumber(1)) 克")
            } else if !draft.calories.isEmpty && !draft.protein.isEmpty {
                Text("无法分配剩余热量，请核对热量与蛋白质目标。").font(.footnote).foregroundStyle(.orange)
            }
            DisclosureGroup("自动分配说明") {
                Text("默认将每日热量的 25% 分给脂肪，扣除脂肪和蛋白质后，剩余热量折算为碳水。蛋白质和碳水每克约 4 千卡，脂肪每克约 9 千卡。估算仅供参考。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func primaryLabel(_ request: GoalSaveRequest) -> String {
        let next = request.primary
        let prefix = request.needsCaution ? "了解风险，" : ""
        guard next.confirmed else { return "确认停用每日目标" }
        let action = request.keepCurrent == nil ? "确认使用" : "采用建议"
        return prefix + action + " \(next.calories.mealNumber(1)) 千卡"
    }

    private func confirmation(_ request: GoalSaveRequest) -> String {
        let next = request.primary
        var lines: [String] = []
        if settings.profile.confirmed {
            lines.append("当前基础目标为 \(settings.profile.calories.mealNumber(1)) 千卡／天。")
        }
        if let rate = next.weeklyLossKg {
            lines.append("期望每周减重 \(rate.mealNumber(3)) 千克。缺口上限为 \((next.customDeficitLimits ?? .standard).summary)。")
        }
        if next.confirmed {
            let action = request.keepCurrent == nil ? "确认后" : "采用建议后"
            lines.append("\(action)每日基础目标为 \(next.calories.mealNumber(1)) 千卡、蛋白质 \(next.protein.mealNumber(1)) 克。")
            if settings.budgetMode == .dynamic {
                lines.append("今日预算还会按活动能量的差额调整。")
            }
            if let estimate = request.estimate {
                let gap = estimate.maintenance - next.calories
                if gap > 0 {
                    lines.append("每日缺口约 \(gap.mealNumber()) 千卡（\((gap / estimate.maintenance * 100).mealNumber(1))%）。")
                }
                if next.usesWeeklyGoal && next.calories != estimate.calories {
                    lines.append("将使用手动填写值，建议为 \(estimate.calories.mealNumber()) 千卡。")
                }
            } else {
                lines.append("目前无法估算缺口，请核对个人资料和目标。")
            }
        } else {
            lines.append("将清除热量、营养素目标与每周减重计划，保留个人资料和饮食记录。未保存的修改将放弃。")
        }
        if request.needsCaution { lines.append(DeficitLimits.caution) }
        return lines.joined(separator: "\n")
    }
}
