import SwiftData
import SwiftUI

struct TodayView: View {
    @State private var day = Date()

    var body: some View { DayMeals(day: day) { day = $0 } }
}

private struct DayMeals: View {
    let day: Date
    let selectDay: (Date) -> Void
    @Query private var meals: [Meal]
    @Query private var marks: [CompleteDay]

    init(day: Date, selectDay: @escaping (Date) -> Void) {
        self.day = day
        self.selectDay = selectDay
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!
        _meals = Query(Meal.records(from: start, until: end))
        let key = MealAdviceContext.localDate(day)
        _marks = Query(filter: #Predicate<CompleteDay> { $0.key == key })
    }

    var body: some View { JournalView(day: day, selectDay: selectDay, log: MealLog(meals), complete: !marks.isEmpty) }
}

private struct JournalView: View {
    @Environment(\.journalStyle) private var style
    let day: Date
    let selectDay: (Date) -> Void
    let log: MealLog
    let complete: Bool
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var health: HealthStore
    @Environment(\.modelContext) private var context
    @State private var draft: MealDraft?
    @State private var settingsOpen = false
    @State private var goalsOpen = false
    @State private var calendarOpen = false
    @State private var nextMealOpen = false
    @State private var nextDraft: MealDraft?
    @State private var copyOpen = false
    @State private var copySelection: Meal?
    @State private var deleting: Meal?
    @State private var errorMessage: String?
    @State private var followsToday = true

    private var card: Color { Color(uiColor: .secondarySystemGroupedBackground) }
    private var calendar: Calendar { .current }
    private var isToday: Bool { calendar.isDateInToday(day) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    dateStrip
                    IntakeCard(totals: log.totals, mealCount: log.confirmed.count, day: day) { goalsOpen = true }
                    JournalActions(start: { draft = MealDraft(day: day, start: $0) }, reuse: { copyOpen = true })
                    journal
                    if !log.confirmed.isEmpty || (isToday && !complete) {
                        MealAdvice(day: day, log: log, complete: complete, isToday: isToday) {
                            nextMealOpen = true
                        }
                    }
                    if isToday { TodayActivity() }
                }.padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 32)
            }
            .background(style.paper).navigationTitle(isToday ? "今日饮食" : "饮食日记")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await health.refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { settingsOpen = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("设置")
                }
            }
            .navigationDestination(isPresented: $goalsOpen) {
                ProfileEditor(page: .goals, profile: settings.profile)
            }
            .navigationDestination(isPresented: $settingsOpen) { AppSettingsView() }
            .sheet(isPresented: $calendarOpen) { calendarSheet }
            .sheet(isPresented: $nextMealOpen, onDismiss: {
                if let nextDraft { draft = nextDraft; self.nextDraft = nil }
            }) {
                NextMealView(log: log, model: settings.model) { nextDraft = $0 }
            }
            .sheet(isPresented: $copyOpen, onDismiss: {
                if let selection = copySelection {
                    draft = MealDraft(meal: selection, copyTo: day)
                    copySelection = nil
                }
            }) { MealHistory { copySelection = $0 } }
            .sheet(item: $draft) { MealEditor(draft: $0) { select($0) } }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                if followsToday { select(Date()) }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                if followsToday && !isToday { select(Date()) }
            }
            .alert("删除这条餐食记录？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("取消", role: .cancel) { deleting = nil }
                Button("删除", role: .destructive) { deleteMeal() }
            } message: { Text("餐食和附带的照片会从本机移除。") }
            .alert("饮食日记", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("好") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private var dateStrip: some View {
        HStack {
            Button { calendarOpen = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "calendar")
                    Text(day.formatted(.dateTime.year().month().day().weekday(.wide).locale(Locale(identifier: "zh_CN"))))
                    Image(systemName: "chevron.down").font(.caption2)
                }
            }.font(.subheadline.weight(.medium)).foregroundStyle(.primary)
            Spacer()
            Button { shift(-1) } label: { Image(systemName: "chevron.left").frame(width: 32, height: 40) }.accessibilityLabel("前一天")
            Button { shift(1) } label: { Image(systemName: "chevron.right").frame(width: 32, height: 40) }.accessibilityLabel("后一天")
        }
    }

    private var meals: MealService { MealService(context: context, settings: settings) }

    private func markComplete(_ value: Bool) {
        do { try meals.mark(day, complete: value) }
        catch { errorMessage = "完整日标记未保存。\(error.localizedDescription)" }
    }

    private var journal: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            Text("餐食记录").font(.title2.weight(.bold))
            if log.entries.isEmpty {
                HStack(spacing: 14) {
                    Image(systemName: "takeoutbag.and.cup.and.straw").font(.title2)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("这一天还没有餐食").font(.headline)
                        Text("选常用食物、拍餐照，或手动记下第一餐。").font(.footnote).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(18).background(card, in: RoundedRectangle(cornerRadius: 16))
            }
            ForEach(log.entries.reversed()) { entry in
                let meal = entry.meal
                HStack {
                    Button { draft = MealDraft(meal: meal) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: meal.slot.symbol).frame(width: 34, height: 34).background(.secondary.opacity(0.1), in: Circle())
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(meal.slot.rawValue) · \(meal.date.formatted(date: .omitted, time: .shortened))")
                                    .font(.subheadline.weight(.semibold))
                                Text(entry.description)
                                    .lineLimit(2).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            if !entry.readable {
                                Text("读取失败").font(.caption).foregroundStyle(.orange)
                            } else if meal.confirmed && !entry.counted {
                                Text("待核对").font(.caption).foregroundStyle(.orange)
                            } else if meal.confirmed {
                                Text("\(entry.totals.energy.mealNumber()) 千卡").font(.footnote.weight(.medium))
                            } else { Text("草稿").font(.caption.weight(.medium)).foregroundStyle(.secondary) }
                        }.foregroundStyle(.primary)
                    }.buttonStyle(.plain).disabled(!entry.readable)
                    Menu {
                        if entry.readable {
                            Button("编辑", systemImage: "pencil") { draft = MealDraft(meal: meal) }
                            Button("复制并编辑", systemImage: "doc.on.doc") { draft = MealDraft(meal: meal, copyTo: day) }
                        }
                        Button("删除", systemImage: "trash", role: .destructive) { deleting = meal }
                    } label: { Image(systemName: "ellipsis").frame(width: 28, height: 40) }.accessibilityLabel("更多餐食操作")
                }.padding(.horizontal, 12).padding(.vertical, 6).background(card, in: RoundedRectangle(cornerRadius: 14))
            }
            if !log.confirmed.isEmpty && (day <= Date() || isToday) {
                Toggle(isOn: Binding(get: { complete }, set: markComplete)) {
                    Text("这一天已记完整").font(.subheadline.bold())
                    Text("只用完整日计算周报均值。修改已确认餐食后需重新标记。").font(.caption).foregroundStyle(.secondary)
                }.padding(14).background(card, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private var calendarSheet: some View {
        NavigationStack {
            VStack {
                DatePicker("选择日期", selection: Binding(get: { day }, set: select), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                Button("回到今天") { select(Date()); calendarOpen = false }
            }.padding().navigationTitle("选择日期").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { calendarOpen = false } } }
        }.presentationDetents([.medium, .large])
    }

    private func select(_ date: Date) { selectDay(date); followsToday = calendar.isDateInToday(date) }
    private func shift(_ days: Int) { if let date = calendar.date(byAdding: .day, value: days, to: day) { select(date) } }
    private func deleteMeal() {
        guard let meal = deleting else { return }
        do { try meals.delete(meal) }
        catch { errorMessage = "删除失败，请重试。\(error.localizedDescription)" }
        deleting = nil
    }
}

private struct TodayActivity: View {
    @Environment(\.journalStyle) private var style
    @EnvironmentObject private var health: HealthStore
    @EnvironmentObject private var settings: AppSettings

    private var activeEnergy: Double? {
        if settings.budgetMode == .dynamic, case .ready(let comparison) = health.budgetActivity,
           comparison.week.today == health.snapshot.week.today { return comparison.today }
        return health.snapshot.energy[health.snapshot.week.today]
    }

    var body: some View {
        let snapshot = health.snapshot
        let steps = snapshot.steps[snapshot.week.today]
        let energy = activeEnergy
        if health.available && !health.selected.isDisjoint(with: [.steps, .energy]) {
            HStack {
                if steps == nil && energy == nil {
                    Label(activityStatus, systemImage: "figure.walk").foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                } else {
                    if let steps { Label("\(steps.mealNumber()) 步", systemImage: "figure.walk") }
                    Spacer(minLength: 4)
                    if let energy { Label("活动 \(energy.mealNumber()) 千卡", systemImage: "flame.fill") }
                }
            }.font(.subheadline.weight(.medium)).foregroundStyle(style.ink)
                .padding(.horizontal, 6).accessibilityElement(children: .combine)
        }
    }

    private var activityStatus: String {
        if health.isLoading || health.isRequesting { return "正在读取今日活动…" }
        let issues = health.snapshot.pending.union(health.snapshot.failed)
        if !issues.isDisjoint(with: [.steps, .energy]) { return "请在「趋势」检查活动数据访问" }
        return "今日暂无可见活动记录"
    }
}

// Keep HealthKit publications and AI request state local to the views that use them.
private struct MealAdvice: View {
    @Environment(\.journalStyle) private var style
    let day: Date
    let log: MealLog
    let complete: Bool
    let isToday: Bool
    let openNextMeal: () -> Void
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var health: HealthStore
    @State private var errorMessage: String?
    @State private var submittedInput: String?
    @State private var aiAdvice: [String] = []
    @State private var adviceResponse: AIResponse?
    @State private var adviceToken = UUID()
    @State private var adviceTask: Task<Void, Never>?
    private var busy: Bool { adviceTask != nil }

    private var totals: MealTotals { log.totals }
    private var card: Color { Color(uiColor: .secondarySystemGroupedBackground) }

    private func localAdvice(at now: Date) -> [String] {
        let missing = log.overdue(on: day, now: now)
        guard !log.confirmed.isEmpty else { return [] }
        var tips: [String] = []
        if !complete && !missing.isEmpty { tips.append("回想\(missing.joined(separator: "、"))是否用餐，有的话把它补进日记。") }
        if settings.hasConfirmedGoals, totals.protein < settings.proteinGoal {
            let preference = settings.dietPreferences.isEmpty ? "自己常吃的" : "符合「\(settings.dietPreferences)」的"
            tips.append("已记蛋白质 \(totals.protein.mealNumber(1)) 克，目标 \(settings.proteinGoal.mealNumber()) 克。下次用餐时留意一份\(preference)蛋白质食物。")
        } else if totals.hasRange { tips.append("这天的份量估算有区间。下次记录时可称一下主食，并注明烹调用油。") }
        else { tips.append("核对这一天的饮料、零食和调味用油，有遗漏可补在对应餐次。") }
        if !settings.allergies.isEmpty { tips.append("选购和加餐前核对配料表，避开你记录的「\(settings.allergies)」。") }
        return tips
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !log.confirmed.isEmpty { Text("饮食建议").font(.title2.bold()) }
            VStack(alignment: .leading, spacing: 12) {
                if isToday && !complete {
                    Button(action: openNextMeal) {
                        HStack {
                            Label("下一餐吃什么", systemImage: "sparkles").font(.headline)
                            Spacer()
                            Text(settings.hasConfirmedGoals ? "按目标搭配" : "选择食材").font(.subheadline)
                            Image(systemName: "chevron.right").font(.caption)
                        }.foregroundStyle(style.ink).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if !log.confirmed.isEmpty { Divider() }
                }
                TimelineView(.everyMinute) { clock in
                    ForEach(Array((aiAdvice.isEmpty ? localAdvice(at: clock.date) : aiAdvice).enumerated()), id: \.offset) { _, tip in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: "circle.fill").font(.system(size: 5)).foregroundStyle(style.tint)
                            Text(tip).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                if !log.confirmed.isEmpty {
                    Divider()
                    Button { generateAdvice() } label: {
                        if busy { ProgressView("正在生成建议…") }
                        else { Label(aiAdvice.isEmpty ? "用\(settings.provider.rawValue)生成建议" : "重新生成 AI 建议", systemImage: "sparkles") }
                    }.disabled(busy).font(.subheadline.weight(.semibold))
                    if let adviceResponse { AIResponseButton(response: adviceResponse) }
                    Text("发送已确认餐食、基础目标、偏好与忌口\(dayHealthSummary == nil ? "。" : "，并附上已允许的健康摘要。")动态预算仅在本机使用。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(16).background(card, in: RoundedRectangle(cornerRadius: 16))
        }
        .onChange(of: settings.model) { _, _ in clearAdvice() }
        .onChange(of: submittedInput == nil ? nil : advicePrompt.input) { _, current in
            if current != submittedInput { clearAdvice() }
        }
        .alert("饮食建议", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private var dayHealthSummary: String? {
        MealAdviceContext.healthSummary(for: day, summary: health.aiSummary(for: settings.provider))
    }

    private var advicePrompt: AIPrompt {
        DailyAdvice.prompt(day: day, log: log, complete: complete, profile: settings.profile, health: dayHealthSummary)
    }

    private func generateAdvice() {
        let token = UUID()
        adviceToken = token
        adviceTask?.cancel()
        adviceResponse = nil
        aiAdvice = []
        let model = settings.model
        let prompt = advicePrompt
        submittedInput = prompt.input
        adviceTask = Task {
            do {
                let response = try await AIClient.complete(prompt: prompt, model: model)
                guard adviceToken == token else { return }
                adviceResponse = response
                let tips = try DailyAdvice.decode(response.content)
                if adviceToken == token, advicePrompt.input == prompt.input { aiAdvice = tips }
            } catch {
                if adviceToken == token {
                    if adviceResponse == nil { submittedInput = nil }
                    errorMessage = error.localizedDescription
                }
            }
            if adviceToken == token { adviceTask = nil }
        }
    }

    private func clearAdvice() {
        adviceTask?.cancel()
        adviceTask = nil
        submittedInput = nil
        adviceToken = UUID()
        adviceResponse = nil
        aiAdvice = []
    }
}

private struct MealHistory: View {
    @Environment(\.journalStyle) private var style
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Meal.date, order: .reverse) private var meals: [Meal]
    @State private var slot: MealSlot?
    let choose: (Meal) -> Void

    var body: some View {
        NavigationStack {
            let visible = meals.filter { slot == nil || $0.slot == slot }
            List(visible) { meal in
                let entry = MealLog.Entry(meal)
                Button {
                    choose(meal)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("\(meal.date.formatted(date: .abbreviated, time: .omitted)) · \(meal.slotRaw)")
                            Spacer()
                            if entry.counted {
                                Text("\(entry.totals.energy.mealNumber()) 千卡").foregroundStyle(style.ink)
                            } else {
                                Text(meal.confirmed ? "待核对" : "草稿").foregroundStyle(.secondary)
                            }
                        }.font(.subheadline.bold())
                        Text(entry.description).font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
                    }.foregroundStyle(Color.primary)
                }.disabled(!entry.readable)
            }
            .overlay {
                if visible.isEmpty {
                    ContentUnavailableView("还没有\(slot?.rawValue ?? "餐食")记录", systemImage: "doc.on.doc",
                                           description: Text("记下一餐后，可以在这里复制整餐。"))
                }
            }
            .safeAreaInset(edge: .top) {
                Picker("筛选餐别", selection: $slot) {
                    Text("全部").tag(nil as MealSlot?)
                    ForEach(MealSlot.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }.pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8).background(.bar)
            }
            .navigationTitle("选择要复用的餐食").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
    }
}
