import SwiftUI
import SwiftData

private struct BudgetRefresh: Equatable {
    let enabled: Bool
    let snapshotTime: Date
}

private struct TargetCapture: Equatable {
    let date: Date
    let target: DayTarget
}

@main
struct FoodJournalApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var health = HealthStore()
    @State private var favorites = FavoriteFoods()
    @Environment(\.scenePhase) private var phase
    @AppStorage("didOfferSetup") private var didOfferSetup = false
    @State private var showSetup = false
    @State private var container: ModelContainer?
    @State private var openFailed = false

    var body: some Scene {
        WindowGroup {
            if let container {
                journal.modelContainer(container)
            } else if openFailed {
                ContentUnavailableView {
                    Label("日记暂时无法打开", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text("未能打开或升级本机数据库。请检查可用空间并重新尝试。请勿卸载应用，以免丢失本机记录。")
                } actions: {
                    Button("重试") { openFailed = false }
                }
            } else {
                ProgressView("正在打开日记…").task {
                    do { container = try JournalStore.open() }
                    catch { openFailed = true }
                }
            }
        }
    }

    private var capture: TargetCapture? {
        guard phase == .active, settings.hasConfirmedGoals else { return nil }
        let now = Date()
        let budget = health.budget(for: now, settings: settings)
        if budget.dynamic {
            // Do not replace a measured budget with the temporary loading state.
            guard !health.isLoading && !health.isRequesting else { return nil }
            if case .waiting = health.budgetActivity, health.available,
               health.snapshot.readableTypes(in: health.selected).contains(.energy) { return nil }
        }
        return TargetCapture(date: Calendar.current.startOfDay(for: now),
                             target: DayTarget(base: budget.base.calories, calories: budget.applied.calories,
                                               protein: budget.applied.protein, macros: budget.applied.macroTargets,
                                               dynamic: budget.dynamic, weeklyLoss: budget.base.weeklyLossKg,
                                               manualMacros: budget.base.customMacros, targetWeight: budget.base.targetWeight))
    }

    private var journal: some View {
        let budget = BudgetRefresh(enabled: phase == .active && settings.budgetMode == .dynamic &&
            settings.hasConfirmedGoals && !health.isLoading && !health.isRequesting,
            snapshotTime: health.snapshot.week.now)
        return TabView {
            TodayView().tabItem { Label("今天", systemImage: "fork.knife") }
            WorkoutView().tabItem { Label("训练", systemImage: "dumbbell") }
            TrendsView().tabItem { Label("趋势", systemImage: "chart.xyaxis.line") }
        }
        .environmentObject(settings)
        .environmentObject(health)
        .environment(favorites)
        .onChange(of: capture, initial: true) { _, value in
            if let value { settings.capture(value.target, on: value.date) }
        }
        .task(id: budget) { await health.monitorBudget(enabled: budget.enabled) }
        .task {
            if !didOfferSetup { didOfferSetup = true; showSetup = true }
        }
        .task(id: phase) {
            if phase == .active { await health.becomeActive() }
            else { health.invalidate() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            if phase == .active { Task { await health.refresh() } }
        }
        .sheet(isPresented: $showSetup) {
            GoalSheet(firstLaunch: true).environmentObject(settings).environmentObject(health).environment(favorites)
        }
        .modifier(JournalAppearance(theme: settings.theme))
    }
}
