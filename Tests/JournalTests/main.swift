import Foundation
import SwiftData
import SwiftUI

func checkWorkoutCutoff() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10))!
    let snapshot = HealthSnapshot(week: HealthWeek(now: start, calendar: calendar))
    let now = start.addingTimeInterval(1200)
    func session(_ date: Date) -> LocalWorkoutRecord {
        LocalWorkoutRecord(id: UUID(), start: date, duration: 600, title: "训练", healthID: nil)
    }
    let local = [session(start.addingTimeInterval(300)), session(now.addingTimeInterval(60)),
                 session(snapshot.week.firstDay.addingTimeInterval(-60))]
    let window = TrendWindow(snapshot: snapshot, local: local, now: now, calendar: calendar)
    let report = JournalReport(window: window, totals: [:], marked: [])
    precondition(window.workouts.count == 1 && window.workouts.first?.local?.id == local[0].id)
    precondition(window.snapshot.week.now == start)
    precondition(report.current.workouts == 1, "Local workout after the last HealthKit read was omitted")
    precondition(report.prior.workouts == 1)
}

@MainActor func checkChartSelection() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12))!
    let week = HealthWeek(now: now, calendar: calendar)
    let series = HistorySeries(week: week, period: 90, marked: [], isWeight: false) { _ in 200 }
    var changes: [Date?] = []
    let selection = Binding<Date?>(get: { changes.last ?? nil }, set: { changes.append($0) })
        .snapping { series.nearest(to: $0)?.center }
    for point in series.points {
        for hour in [6, 12, 18] {
            selection.wrappedValue = point.day.addingTimeInterval(Double(hour * 3600))
        }
    }
    precondition(changes.compactMap { $0 } == series.points.map(\.center))
    selection.wrappedValue = nil
    selection.wrappedValue = nil
    precondition(changes.count == 91 && selection.wrappedValue == nil)
    let gap = HistorySeries(week: week, period: 7, marked: [], isWeight: true) { day in
        day == week.firstDay || day == week.today ? 70 : nil
    }
    precondition(gap.nearest(to: week.days[1])?.day == week.firstDay)
    precondition(gap.nearest(to: week.days[5])?.day == week.today)
    print("Chart drag across 90 days, daylight saving, missing days and release passed")
}

@MainActor func checkJournal() throws {
    let schema = Schema([Meal.self,GymSession.self,GymPlan.self])
    func store() throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }
    let source = try store(), target = try store()
    let db = source.mainContext, other = target.mainContext
    let suite = "JournalTest-" + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: prefs), foods = FavoriteFoods(defaults: prefs)
    let rice = FoodLibrary.foods[0].portion(amount: 160)
    let egg = FoodLibrary.foods[1].portion(amount: 55)
    let now = Date()
    var draft = MealDraft(day: now)
    draft.photo = Data([0xff,0xd8,0xff])
    try draft.persist(confirmed: false, in: db)
    try draft.discardRecovery(in: db)
    let remaining = try db.fetchCount(FetchDescriptor<Meal>())
    precondition(remaining == 0)
    draft.portions = [rice,egg]
    try draft.persist(confirmed: true, in: db)
    try draft.discardRecovery(in: db)
    let bad = Meal(date: now, slot: .lunch, confirmed: true, note: "",
                   portions: try JSONEncoder().encode([rice,FoodPortion.blank()]), photo: nil)
    precondition(MealLog([bad]).confirmed.isEmpty && MealTotals.byDay([bad]).isEmpty)
    let mismatch = #"{"items":[{"name":"水煮鸡蛋","grams":80,"lowGrams":70,"highGrams":90,"fdcID":168878,"uncertainty":"大小"}]}"#
    precondition((try? MealEstimate.decode(mismatch)) == nil)
    let resize = #"{"items":[],"resize":[{"index":1,"amount":80}]}"#
    let revised = try MealEstimate.revised(resize, existing: [rice,egg])
    precondition(revised.count == 2 && revised[0].amount == 80 && revised[0].id == rice.id && revised[1] == egg)
    let remove = try MealEstimate.revised(#"{"items":[],"remove":[2]}"#, existing: [rice,egg])
    precondition(remove == [rice])
    let replace = mismatch.replacingOccurrences(of: "168878", with: "173424").replacingOccurrences(of: "{\"name\"", with:"{\"replaceIndex\":1,\"name\"")
    let swapped = try MealEstimate.revised(replace, existing: [rice])
    precondition(swapped[0].id == rice.id && swapped[0].amount == 80 && swapped[0].name == egg.name)
    precondition((try? MealEstimate.revised(#"{"items":[],"remove":[1,1]}"#, existing:[rice,egg])) == nil)
    let raw = #"{"items":[{"name":"豆浆","grams":200,"lowGrams":160,"highGrams":250,"kcal100g":40,"protein100g":3,"carb100g":4,"fat100g":1,"uncertainty":"杯子大小"}]}"#
    let added = try MealEstimate.revised(raw, existing: revised)
    precondition(added.count == 3 && added[0] == revised[0] && added[1] == egg)
    precondition((try? MealEstimate.revised(raw, existing: added)) == nil)
    precondition(MealEstimate.prompt(correction: "一碗饭", hasPhoto: false).contains("按文字描述"))

    let week = HealthWeek(now: now)
    var snapshot = HealthSnapshot(week: week)
    var marks: Set<String> = []
    var totals: [Date: MealTotals] = [:]
    for i in 0..<14 {
        let day = week.calendar.date(byAdding: .day, value: -i, to: week.today)!
        if i % 7 < 5 {
            totals[day] = MealTotals([rice])
            marks.insert(MealAdviceContext.localDate(day))
        } else { totals[day] = MealTotals([egg]) }
        if i % 7 < 3 { snapshot.weights.append(WeightReading(id: UUID(), date: day, kilograms: i < 7 ? 70 : 71)) }
    }
    var profile = PersonalGoals()
    profile.age = "29"; profile.height = "170"; profile.targetWeight = 65
    precondition(profile.macroTargets == nil)
    profile.confirmed = true; profile.calories = 1800; profile.protein = 98
    let legacy = try JSONEncoder().encode(profile)
    precondition(!String(decoding: legacy, as: UTF8.self).contains("customMacros"))
    var old = try JSONDecoder().decode(PersonalGoals.self, from: legacy)
    precondition(old.macroTargets == MacroTargets(carbs: 239.5, fat: 50))
    old.calories = 2160
    precondition(old.macroTargets == MacroTargets(carbs: 307, fat: 60))
    profile.customMacros = MacroTargets(carbs: 200, fat: 68)
    profile.calories = 1810
    precondition(profile.macroTargets == profile.customMacros)
    let series = HistorySeries(week: week, period: 7, marked: marks, isWeight: false) { totals[$0]?.energy }
    precondition(series.points.count == 7 && series.includedCount == 5 && series.mean == 208)
    precondition(series.nearest(to: week.today.addingTimeInterval(36000))?.day == week.today)
    let weightSeries = HistorySeries(week: week, period: 30, marked: [], isWeight: true) { snapshot.dailyWeights[$0] }
    precondition(weightSeries.includedCount == 6 && weightSeries.mean == 70.5)
    let empty = HistorySeries(week: week, period: 90, marked: marks, isWeight: false) { _ in nil }
    precondition(empty.mean == nil && empty.nearest(to: now) == nil)
    var reads = 0
    let full = HistorySeries(week: week, period: 90, marked: [], isWeight: false) { _ in
        reads += 1
        return 200
    }
    precondition(full.points.count == 90 && full.mean == nil)
    for point in full.points {
        for offset in [-3600.0, 0, 3600] {
            precondition(full.nearest(to: point.center.addingTimeInterval(offset))?.day == point.day)
        }
    }
    precondition(reads == 90)
    let window = TrendWindow(snapshot: snapshot, local: [], now: now)
    let report = JournalReport(window: window, totals: totals, marked: marks)
    precondition(report.current.complete.count == 5 && report.prior.logged.count == 7)
    precondition(report.current.calories == 208 && report.current.weight == 70 && report.prior.weight == 71)
    precondition(report.reassessment(profile: profile) != nil && !report.current.nutritionSummary.contains("体重"))
    let sparse = JournalReport(window: window, totals: totals, marked: [])
    precondition(sparse.current.calories == nil && sparse.reassessment(profile: profile) == nil)
    try settings.save(profile)
    precondition(AppSettings(defaults: prefs).profile.macroTargets == profile.customMacros)
    settings.mark(now, complete: true)
    foods.toggle(rice)
    let plan = GymPlan(.starter)
    db.insert(plan)
    let session = GymSession(title: "测试", day: plan.program.days[0], now: now)
    db.insert(session)
    _ = session.record(session.blocks[0].id, now: now)
    session.pause(at: now.addingTimeInterval(10))
    try db.save()
    settings.remember([PortionCorrection(name: "LOCAL_CORRECTION", basis: .per100g, amount: 90)])
    settings.select(.openAI)
    let archive = try JournalArchive(context: db, settings: settings, favorites: foods, photos: true)
    let textOnly = try JournalArchive(context: db, settings: settings, favorites: foods, photos: false)
    precondition(textOnly.meals.first?.photo == nil && archive.meals.first?.photo == draft.photo)
    let csv = String(decoding: archive.csv(), as: UTF8.self)
    precondition(csv.contains(rice.name) && csv.contains(egg.name))
    let encoded = try archive.encoded()
    precondition(!String(decoding: encoded, as: UTF8.self).contains("shareHealthSummary"))
    precondition(!String(decoding: encoded, as: UTF8.self).contains("LOCAL_CORRECTION"))
    let imported = try JournalArchive.read(encoded)
    var invalidObject = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
    var invalidProfile = invalidObject["profile"] as! [String: Any]
    invalidProfile["customMacros"] = ["carbs": -20, "fat": 60]
    invalidObject["profile"] = invalidProfile
    let invalid = try JSONSerialization.data(withJSONObject: invalidObject)
    precondition((try? JournalArchive.read(invalid)) == nil)
    var duplicate = archive
    duplicate.meals.append(archive.meals[0])
    precondition((try? duplicate.validate()) == nil)
    precondition((try? JournalArchive.read(Data(#"{"version":99}"#.utf8))) == nil)
    prefs.removePersistentDomain(forName: suite)
    let restored = AppSettings(defaults:prefs), saved = FavoriteFoods(defaults:prefs)
    let count = try imported.restore(into: other, settings: restored, favorites: saved, restoreProfile: true)
    let again = try imported.restore(into: other, settings: restored, favorites: saved, restoreProfile: false)
    precondition(count == 3 && again == 0 && restored.profile.targetWeight == 65)
    precondition(restored.provider == .openAI && restored.corrections.isEmpty)
    precondition(restored.profile.macroTargets == profile.customMacros)
    precondition(saved.contains(rice) && restored.completeDays == settings.completeDays)
    let recovered = try other.fetch(FetchDescriptor<GymSession>())[0]
    precondition(recovered.blocks == session.blocks && recovered.pausedRest == session.pausedRest)
    print("AI correction, recovery cleanup, weekly review, backup round trip and duplicate import passed")
}

try await MainActor.run {
    checkWorkoutCutoff()
    try checkGuidance()
    checkChartSelection()
    try checkJournal()
}
