import SwiftUI
import SwiftData

struct QuickMeals: View {
    @Environment(FavoriteFoods.self) private var favorites
    @Environment(\.journalStyle) private var style
    @Query private var recent: [Meal]
    let now: Date
    let slot: MealSlot
    let choose: (MealDraft) -> Void

    init(now: Date, choose: @escaping (MealDraft) -> Void) {
        self.now = now
        self.choose = choose
        slot = .at(now)
        let name = slot.rawValue
        let end = Calendar.current.startOfDay(for: now)
        let start = Calendar.current.date(byAdding: .day, value: -14, to: end)!
        var query = FetchDescriptor<Meal>(predicate: #Predicate {
            $0.confirmed && $0.slotRaw == name && $0.date >= start && $0.date < end
        }, sortBy: [SortDescriptor(\.date, order: .reverse)])
        query.fetchLimit = 4
        _recent = Query(query)
    }

    var body: some View {
        let latest = recent.first { MealLog.Entry($0).counted }
        let meals = favorites.templates.filter { $0.slot == slot }
        if latest != nil || !meals.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let latest {
                        let yesterday = Calendar.current.isDateInYesterday(latest.date)
                        Button {
                            var draft = MealDraft(meal: latest, copyTo: now)
                            draft.date = now
                            choose(draft)
                        } label: {
                            Label((yesterday ? "昨天的" : "上次的") + slot.rawValue, systemImage: "clock.arrow.circlepath")
                        }
                    }
                    ForEach(meals) { meal in
                        Button { choose(meal.draft(on: now)) } label: {
                            Label(meal.name, systemImage: "star.fill")
                        }
                    }
                }.buttonStyle(.bordered).buttonBorderShape(.capsule).foregroundStyle(style.ink)
                    .font(.subheadline.weight(.medium))
            }
        }
    }
}

struct MealHistory: View {
    @Environment(\.journalStyle) private var style
    let day: Date
    let choose: (MealDraft) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(FavoriteFoods.self) private var favorites
    @State private var slot: MealSlot?
    @State private var includeNote = false
    @State private var includePhoto = false
    @State private var removing: MealTemplate?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    let templates = favorites.templates.filter { slot == nil || $0.slot == slot }
                    if templates.isEmpty {
                        Text("在餐食记录的「…」中，把常吃的一餐存为套餐。").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(templates) { meal in
                        Button {
                            choose(meal.draft(on: day))
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Label(meal.name, systemImage: "star.fill").font(.headline).foregroundStyle(style.ink)
                                Text("\(meal.slot.rawValue) · \(meal.portions.map(\.name).joined(separator: "、"))")
                                    .font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel)).lineLimit(2)
                            }
                        }.swipeActions {
                            Button("删除", role: .destructive) { removing = meal }
                        }
                    }
                } header: { Text("常吃套餐").textCase(nil) }
                Section {
                    DisclosureGroup("复制选项") {
                        Toggle("带上原备注", isOn: $includeNote)
                        Toggle("带上原餐照", isOn: $includePhoto)
                        Text("只对下方历史餐食生效。带入的餐照会在使用 AI 修正时发送。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    MealPages(slot: slot) { meal in
                        var draft = MealDraft(meal: meal, copyTo: day)
                        if includePhoto { draft.photo = meal.photo }
                        if includeNote { draft.note = meal.note }
                        choose(draft)
                        dismiss()
                    }.id(slot)
                } header: { Text("历史餐食") }
            }
            .journalForm()
            .safeAreaInset(edge: .top) {
                Picker("筛选餐别", selection: $slot) {
                    Text("全部").tag(nil as MealSlot?)
                    ForEach(MealSlot.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }.pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8).background(.bar)
            }
            .navigationTitle("复用餐食").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .confirmationDialog("删除这个套餐？已记餐食会保留。", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { meal in
                Button("删除套餐", role: .destructive) { favorites.removeTemplate(meal.id) }
            }
        }
    }
}

private struct MealPages: View {
    let slot: MealSlot?
    let choose: (Meal) -> Void
    @State private var limit = 30
    var body: some View {
        MealRows(slot: slot, limit: limit, choose: choose) { limit += 30 }
    }
}

private struct MealRows: View {
    @Query private var meals: [Meal]
    let limit: Int
    let choose: (Meal) -> Void
    let more: () -> Void

    init(slot: MealSlot?, limit: Int, choose: @escaping (Meal) -> Void, more: @escaping () -> Void) {
        self.limit = limit
        self.choose = choose
        self.more = more
        var query = FetchDescriptor<Meal>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        if let raw = slot?.rawValue { query.predicate = #Predicate { $0.slotRaw == raw } }
        query.fetchLimit = limit + 1
        _meals = Query(query)
    }

    var body: some View {
        if meals.isEmpty { Text("暂无对应的餐食记录").foregroundStyle(.secondary) }
        ForEach(meals.prefix(limit)) { meal in
            let entry = MealLog.Entry(meal)
            Button { choose(meal) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(meal.date.formatted(date: .abbreviated, time: .omitted)) · \(meal.slotRaw)")
                        Spacer()
                        Text(entry.counted ? "\(entry.totals.energy.mealNumber()) 千卡" : (meal.confirmed ? "待核对" : "草稿"))
                    }.font(.subheadline.bold())
                    Text(entry.description).font(.footnote).foregroundStyle(.secondary)
                }.foregroundStyle(Color.primary)
            }.disabled(!entry.readable)
        }
        if meals.count > limit { Button("查看更多", action: more) }
    }
}
