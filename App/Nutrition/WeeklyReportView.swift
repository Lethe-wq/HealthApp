import SwiftUI
import SwiftData

struct WeeklyGoalStatus {
    let summary: String

    init(report: JournalReport, profile: PersonalGoals) {
        guard profile.confirmed else { summary = "设置基础目标"; return }
        guard let estimate = report.reassessment(profile: profile) else {
            summary = "暂未校准 · 查看原因"
            return
        }
        guard let next = profile.applying(estimate) else { summary = "需核对营养目标"; return }
        summary = next.calories == profile.calories ? "基础目标与建议一致" : "建议 \(next.calories.mealNumber()) 千卡 · 待确认"
    }
}

extension HealthWeek {
    var reportRange: String {
        let from = firstDay.formatted(.dateTime.month(.defaultDigits).day())
        let to = today.formatted(.dateTime.month(.defaultDigits).day())
        return "\(from) – \(to)"
    }
}

struct ReportDetail: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var ending: Date?
    @State private var now = Date.now
    @State private var history = false

    var body: some View {
        let period = ReportPeriod(ending: ending, now: now)
        NavigationStack {
            WeeklyReader(period: period, select: select, history: { history = true })
                .id(period.key)
                .navigationTitle("减脂周报").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { history = true } label: {
                            Label("历史周报", systemImage: "calendar.badge.clock")
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                }
        }
        .sheet(isPresented: $history) { ReportHistory(period: period, select: select) }
        .onChange(of: phase) { _, value in if value == .active { now = .now } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in now = .now }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in now = .now }
    }

    private func select(_ date: Date) {
        now = .now
        ending = Calendar.current.isDateInToday(date) ? nil : date
        history = false
    }
}

private struct ReportHistory: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    let period: ReportPeriod
    let select: (Date) -> Void
    @State private var date: Date
    @Query private var marks: [CompleteDay]

    init(period: ReportPeriod, select: @escaping (Date) -> Void) {
        self.period = period
        self.select = select
        _date = State(initialValue: period.week.today)
    }

    var body: some View {
        let current = ReportPeriod(ending: nil)
        let marked = Set(marks.map(\.key))
        let saved = settings.weeklyReviews.keys.sorted(by: >).compactMap { ReportPeriod.date(for: $0) }.filter { $0 <= current.today }
        NavigationStack {
            List {
                Section {
                    DatePicker("截止日期", selection: $date, in: ...current.today, displayedComponents: .date)
                    Button("查看截至该日的七天") { select(date) }
                }
                if !saved.isEmpty {
                    Section("已保存的 AI 复盘") {
                        ForEach(saved, id: \.self) { end in
                            entry(end, marked: marked, saved: true)
                        }
                    }
                }
                Section("最近 12 期 · 含今天倒推") {
                    ForEach(0..<12, id: \.self) { offset in
                        entry(current.shifted(-offset), marked: marked, saved: false)
                    }
                }
            }.journalForm().navigationTitle("历史周报").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("关闭") { dismiss() } }
        }
    }

    private func entry(_ end: Date, marked: Set<String>, saved: Bool) -> some View {
        let value = ReportPeriod(ending: end)
        let count = value.week.days.filter { marked.contains(MealAdviceContext.localDate($0)) }.count
        return Button { select(end) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(value.week.today.formatted(.dateTime.year()) + " · " + value.week.reportRange)
                        .font(.headline).foregroundStyle(.primary)
                    if saved, let review = settings.weeklyReviews[value.key] {
                        Text(review.finding).lineLimit(2).font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text("完整记录 \(count) / 7 天").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if value.key == period.key { Image(systemName: "checkmark") }
                else { Image(systemName: "chevron.right").font(.caption) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier(saved ? "saved-\(value.key)" : "period-\(value.key)")
    }
}

private struct WeeklyReader: View {
    let period: ReportPeriod
    let select: (Date) -> Void
    let history: () -> Void
    @EnvironmentObject private var health: HealthStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.journalStyle) private var style
    @Environment(\.dynamicTypeSize) private var type
    @Query private var meals: [Meal]
    @Query private var sessions: [GymSession]
    @Query private var marks: [CompleteDay]
    @State private var pastSnapshot: HealthSnapshot?
    @State private var cache = MealTotalsCache()

    init(period: ReportPeriod, select: @escaping (Date) -> Void, history: @escaping () -> Void) {
        self.period = period
        self.select = select
        self.history = history
        let week = period.week
        let start = week.calendar.date(byAdding: .day, value: period.isCurrent ? -27 : -13, to: week.today)!
        let end = week.calendar.date(byAdding: .day, value: 1, to: week.today)!
        _meals = Query(filter: #Predicate { $0.confirmed && $0.date >= start && $0.date < end })
        _sessions = Query(filter: #Predicate { $0.endedAt != nil && $0.startedAt >= start && $0.startedAt < end })
        let low = MealAdviceContext.localDate(start), high = MealAdviceContext.localDate(end)
        _marks = Query(filter: #Predicate { $0.key >= low && $0.key < high })
    }

    var body: some View {
        let source = period.isCurrent ? health.snapshot : (pastSnapshot ?? HealthSnapshot(week: period.week))
        let local = sessions.map {
            LocalWorkoutRecord(id: $0.id, start: $0.startedAt, duration: $0.durationSeconds,
                               title: $0.title, healthID: $0.healthKitUUID)
        }
        let review = WeekReview(period: period, snapshot: source, local: local,
                                totals: cache.totals(meals, calendar: period.week.calendar), marked: Set(marks.map(\.key)),
                                targets: settings.targets, currentProfile: settings.profile)
        ScrollView {
            VStack(spacing: 14) {
                chooser
                if !period.isCurrent && pastSnapshot == nil {
                    ProgressView("正在读取这两周的健康数据…")
                } else if !source.failed.isEmpty || !source.pending.isEmpty {
                    Text("部分健康数据暂不可用，请在「趋势」核对读取权限。").font(.footnote).foregroundStyle(.secondary)
                }
                WeeklyHeadline(review: review)
                nutrition(review)
                nextStep(review)
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                layout {
                    NavigationLink { WeeklyComparison(review: review) } label: {
                        Label("两周明细", systemImage: "tablecells").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    if !type.isAccessibilitySize { Divider().frame(height: 18) }
                    NavigationLink { WeeklyReflection(review: review) } label: {
                        Label("AI 复盘", systemImage: "sparkles").frame(maxWidth: .infinity, minHeight: 44)
                    }.accessibilityIdentifier("weeklyAI")
                }.font(.subheadline.bold())
                if !period.isCurrent {
                    Button("返回近 7 天") { select(period.today) }.frame(minHeight: 44)
                }
            }.padding(.horizontal, 16).padding(.bottom, 20)
        }
        .background(style.paper)
        .highPriorityGesture(DragGesture(minimumDistance: 24).onEnded { value in
            let shift = value.translation
            guard abs(shift.width) > 65, abs(shift.width) > abs(shift.height) * 2 else { return }
            if shift.width > 0 || !period.isCurrent { select(period.shifted(shift.width > 0 ? -1 : 1)) }
        })
        .task(id: health.snapshot.week.now) {
            guard !period.isCurrent else { return }
            pastSnapshot = nil
            let result = await health.reportSnapshot(for: period.week)
            if !Task.isCancelled { pastSnapshot = result }
        }
    }

    private var chooser: some View {
        HStack {
            Button { select(period.shifted(-1)) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }.accessibilityLabel("上一周")
            Spacer(minLength: 0)
            Button(action: history) {
                HStack(spacing: 5) {
                    Text((period.isCurrent ? "近 7 天" : period.week.today.formatted(.dateTime.year())) + " · " + period.week.reportRange)
                    Image(systemName: "chevron.down").font(.caption2)
                }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }.accessibilityIdentifier("weeklyDateRange")
            Spacer(minLength: 0)
            Button { select(period.shifted(1)) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }.disabled(period.isCurrent).accessibilityLabel("下一周")
        }
    }

    private func nutrition(_ review: WeekReview) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return VStack(spacing: 2) {
            layout {
                Text("饮食回顾").font(.headline)
                Spacer(minLength: 0)
                NavigationLink { WeeklyMarks(review: review) } label: {
                    HStack(spacing: 3) {
                        Text("核对完整日 · \(review.report.current.complete.count)/7 天")
                        Image(systemName: "chevron.right").font(.caption2)
                    }.font(.footnote.weight(.medium)).frame(minHeight: 44)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(WeekMetric.allCases, id: \.self) { metric in
                    if metric == .protein { Divider() }
                    NavigationLink { WeeklyDailyView(review: review, metric: metric) } label: {
                        WeeklyMetricRow(review: review, metric: metric)
                    }.buttonStyle(.plain)
                        .accessibilityIdentifier(metric == .calories ? "weeklyCalories" : "weeklyProtein")
                }
            }.padding(.horizontal, 16)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 21))
        }
    }

    private func nextStep(_ review: WeekReview) -> some View {
        let saved = settings.weeklyReviews[period.key]
        let fresh = saved?.nutrition == review.nutritionContext
        let gap = review.recordGap
        let title = gap != nil ? "记录进度" : (period.isCurrent ? "下周做一件事" : "这期回顾")
        let fallback: String
        if !period.isCurrent {
            fallback = "这期有 \(review.report.current.complete.count) 个完整日。点上方指标查看每天的摄入与目标。"
        } else if !review.proteinShortfalls.isEmpty {
            fallback = "晚餐前，先看看今天还差多少蛋白质。"
        } else {
            fallback = "晚餐后核对当天的餐食，记全后标为完整。"
        }
        return VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: "target").font(.subheadline.bold()).foregroundStyle(style.ink)
            Text(gap ?? (fresh ? (period.isCurrent ? saved?.action : saved?.finding) : nil) ?? fallback)
                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(style.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 18))
    }
}
