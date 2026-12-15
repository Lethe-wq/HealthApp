import Foundation
import SwiftData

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
    let report = JournalReport(week: week, totals: totals, marked: marks, snapshot: snapshot, local: [])
    precondition(report.current.complete.count == 5 && report.prior.logged.count == 7)
    precondition(report.current.calories == 208 && report.current.weight == 70 && report.prior.weight == 71)
    precondition(report.reassessment(profile: profile) != nil && !report.current.nutritionSummary.contains("体重"))
    let sparse = JournalReport(week: week, totals: totals, marked: [], snapshot: snapshot, local: [])
    precondition(sparse.current.calories == nil && sparse.reassessment(profile: profile) == nil)
    try settings.save(profile)
    settings.mark(now, complete: true)
    foods.toggle(rice)
    let plan = GymPlan(.starter)
    db.insert(plan)
    let session = GymSession(title: "测试", day: plan.program.days[0], now: now)
    db.insert(session)
    _ = session.record(session.blocks[0].id, now: now)
    session.pause(at: now.addingTimeInterval(10))
    try db.save()
    let archive = try JournalArchive(context: db, settings: settings, favorites: foods, photos: true)
    let textOnly = try JournalArchive(context: db, settings: settings, favorites: foods, photos: false)
    precondition(textOnly.meals.first?.photo == nil && archive.meals.first?.photo == draft.photo)
    let csv = String(decoding: archive.csv(), as: UTF8.self)
    precondition(csv.contains(rice.name) && csv.contains(egg.name))
    let encoded = try archive.encoded()
    precondition(!String(decoding: encoded, as: UTF8.self).contains("shareHealthSummary"))
    let imported = try JournalArchive.read(encoded)
    var duplicate = archive
    duplicate.meals.append(archive.meals[0])
    precondition((try? duplicate.validate()) == nil)
    precondition((try? JournalArchive.read(Data(#"{"version":99}"#.utf8))) == nil)
    prefs.removePersistentDomain(forName: suite)
    let restored = AppSettings(defaults:prefs), saved = FavoriteFoods(defaults:prefs)
    let count = try imported.restore(into: other, settings: restored, favorites: saved, restoreProfile: true)
    let again = try imported.restore(into: other, settings: restored, favorites: saved, restoreProfile: false)
    precondition(count == 3 && again == 0 && restored.profile.targetWeight == 65)
    precondition(saved.contains(rice) && restored.completeDays == settings.completeDays)
    let recovered = try other.fetch(FetchDescriptor<GymSession>())[0]
    precondition(recovered.blocks == session.blocks && recovered.pausedRest == session.pausedRest)
    print("AI correction, recovery cleanup, weekly review, backup round trip and duplicate import passed")
}

try await MainActor.run { try checkJournal() }
