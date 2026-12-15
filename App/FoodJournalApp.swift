import SwiftUI
import SwiftData

@main
struct FoodJournalApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var health = HealthStore()
    @State private var favorites = FavoriteFoods()
    @Environment(\.scenePhase) private var phase
    @AppStorage("didOfferSetup") private var didOfferSetup = false
    @State private var showSetup = false
    var body: some Scene {
        WindowGroup {
            TabView {
                TodayView().tabItem { Label("今天", systemImage: "fork.knife") }
                WorkoutView().tabItem { Label("训练", systemImage: "dumbbell") }
                TrendsView().tabItem { Label("趋势", systemImage: "chart.xyaxis.line") }
            }
            .tint(Color(red: 0.12, green: 0.43, blue: 0.32))
            .environmentObject(settings)
            .environmentObject(health)
            .environment(favorites)
            .task {
                if !didOfferSetup { didOfferSetup = true; showSetup = true }
            }
            .task(id: phase) {
                if phase == .active { await health.becomeActive() }
                else { health.invalidate() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                if phase == .active { Task { await health.refresh() } }
            }
            .sheet(isPresented: $showSetup) {
                AppSettingsView().environmentObject(settings).environment(favorites)
            }
        }
        .modelContainer(for: [Meal.self, GymPlan.self, GymSession.self])
    }
}
