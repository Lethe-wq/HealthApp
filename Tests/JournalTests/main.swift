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
    print("Local workout cutoff and prior week passed without refreshing HealthKit")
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

@MainActor func checkMealChanges() throws {
    let container = try ModelContainer(for: Meal.self, CompleteDay.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let db = container.mainContext
    let suite = "MealChanges-" + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: prefs)
    let service = MealService(context: db, settings: settings)
    func marks() throws -> Set<String> {
        try Set(ModelContext(container).fetch(FetchDescriptor<CompleteDay>()).map(\.key))
    }
    let today = Calendar.current.startOfDay(for: Date())
    let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
    var draft = MealDraft(day: today)
    draft.portions = [FoodLibrary.foods[0].portion(amount: 120)]
    try service.save(draft, confirmed: true)
    let first = try db.fetch(FetchDescriptor<Meal>())[0]
    var second = MealDraft(meal: first, copyTo: yesterday)
    second.note = "昨天"
    try service.save(second, confirmed: true)
    try service.mark(today, complete: true)
    try service.mark(yesterday, complete: true)
    var moved = MealDraft(meal: first)
    moved.date = yesterday
    let correction = PortionCorrection(name: "大米", basis: .per100g, amount: 120)
    var invalid = moved
    invalid.portions = []
    do {
        try service.save(invalid, confirmed: true, corrections: [correction])
        preconditionFailure("Incomplete meal was saved")
    } catch MealSaveError.incomplete {}
    let before = try marks()
    precondition(before.count == 2 && settings.corrections.isEmpty && first.date != yesterday)
    try service.save(moved, confirmed: true, corrections: [correction])
    let after = try marks()
    precondition(after.isEmpty, "A moved meal left stale complete-day marks")
    precondition(settings.corrections == [correction])
    try service.mark(yesterday, complete: true)
    let recovery = MealDraft(day: yesterday)
    try service.save(recovery, confirmed: false, corrections: [.init(name: "草稿", basis: .per100g, amount: 50)])
    try service.discardRecovery(recovery)
    let afterDraft = try marks()
    precondition(afterDraft == [MealAdviceContext.localDate(yesterday)] && settings.corrections == [correction])
    try service.delete(first)
    let afterDelete = try marks()
    precondition(afterDelete.isEmpty)
    try service.mark(yesterday, complete: true)
    let remaining = try db.fetch(FetchDescriptor<Meal>())[0]
    try service.save(MealDraft(meal: remaining), confirmed: true)
    let afterEdit = try marks()
    precondition(afterEdit == [MealAdviceContext.localDate(yesterday)], "No-op edit cleared the complete day")
    var metadata = MealDraft(meal: remaining)
    metadata.note = "private"
    metadata.photo = Data([255,216,255])
    try service.save(metadata, confirmed: true)
    let afterNote = try marks()
    precondition(afterNote == afterEdit, "Photo / note cleared the complete day")
    let reader = ModelContext(container)
    let updated = try reader.fetch(FetchDescriptor<Meal>())[0]
    let copied = MealDraft(meal: updated, copyTo: today)
    precondition(copied.photo == nil && copied.note.isEmpty && copied.portions.count == 1)
    var changed = MealDraft(meal: updated)
    changed.portions[0].setAmount(200)
    try service.save(changed, confirmed: true)
    let afterPortion = try marks()
    precondition(afterPortion.isEmpty)
    var outlier = MealDraft(day: today)
    outlier.portions = [FoodLibrary.foods[0].portion(amount: 10_000_001)]
    precondition((try? service.save(outlier, confirmed: false)) == nil)
    precondition((try? service.save(outlier, confirmed: true)) == nil)
    print("Meal edits, cross-day moves, recovery, corrections and deletion passed")
}

@MainActor func checkJournal() throws {
    let schema = Schema(versionedSchema: JournalSchemaV2.self)
    func store() throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }
    let source = try store(), target = try store()
    let db = source.mainContext, other = target.mainContext
    let suite = "JournalTest-" + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: prefs), foods = FavoriteFoods(defaults: prefs)
    let service = MealService(context: db, settings: settings)
    let rice = FoodLibrary.foods[0].portion(amount: 160)
    let egg = FoodLibrary.foods[1].portion(amount: 55)
    let now = Date()
    var draft = MealDraft(day: now)
    draft.photo = Data([0xff,0xd8,0xff])
    try service.save(draft, confirmed: false)
    try service.discardRecovery(draft)
    let remaining = try db.fetchCount(FetchDescriptor<Meal>())
    precondition(remaining == 0)
    draft.portions = [rice,egg]
    try service.save(draft, confirmed: true)
    try service.discardRecovery(draft)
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
    precondition(MealEstimate.prompt(correction: "一碗饭", hasPhoto: false).instructions.contains("按文字描述"))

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
    let fullReview = WeeklyAdvice(report: report, profile: profile, health: "SHARED")
    precondition(fullReview.prompt.input.contains("208") && fullReview.prompt.input.contains("SHARED"))
    precondition(!fullReview.prompt.input.contains("体重") && fullReview.comparison.contains("持平"))
    let partialMarks = marks.subtracting([MealAdviceContext.localDate(now)])
    let partial = JournalReport(window: window, totals: totals, marked: partialMarks)
    let brief = WeeklyAdvice(report: partial, profile: profile, health: "NO_ACCESS")
    precondition(brief.prompt.input.contains("4/7") && !brief.prompt.input.contains("208"))
    precondition(!brief.prompt.input.contains("千卡") && !brief.prompt.input.contains("NO_ACCESS") && brief.comparison.contains("不比较"))
    let noDays = WeeklyAdvice(report: sparse, profile: profile, health: nil)
    precondition(noDays.prompt.input.contains("0/7") && !noDays.prompt.input.contains("千卡"))
    profile.weeklyLossKg = 0.4
    profile.customDeficitLimits = .init(dailyKcal: 770, percent: 32)
    try settings.save(profile)
    precondition(AppSettings(defaults: prefs).profile.customDeficitLimits == profile.customDeficitLimits)
    var badCaps = profile
    badCaps.customDeficitLimits = .init(dailyKcal: 0, percent: nil)
    precondition((try? settings.save(badCaps)) == nil && settings.profile.customDeficitLimits == profile.customDeficitLimits)
    precondition(AppSettings(defaults: prefs).profile.macroTargets == profile.customMacros)
    try service.mark(now, complete: true)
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
    invalidProfile.removeValue(forKey: "customDeficitLimits")
    invalidObject["profile"] = invalidProfile
    let oldBackup = try JournalArchive.read(JSONSerialization.data(withJSONObject: invalidObject))
    precondition(oldBackup.profile.weeklyLossKg == 0.4 && oldBackup.profile.customDeficitLimits == nil)
    invalidProfile["customDeficitLimits"] = ["dailyKcal": 770, "percent": 0]
    invalidObject["profile"] = invalidProfile
    let invalidLimits = try JSONSerialization.data(withJSONObject: invalidObject)
    precondition((try? JournalArchive.read(invalidLimits)) == nil)
    invalidProfile["customDeficitLimits"] = ["dailyKcal": 770]
    invalidObject["profile"] = invalidProfile
    let dailyOnly = try JournalArchive.read(JSONSerialization.data(withJSONObject: invalidObject))
    precondition(dailyOnly.profile.customDeficitLimits == DeficitLimits(dailyKcal: 770, percent: nil))
    invalidProfile.removeValue(forKey: "weeklyLossKg")
    invalidObject["profile"] = invalidProfile
    let missingRate = try JSONSerialization.data(withJSONObject: invalidObject)
    precondition((try? JournalArchive.read(missingRate)) == nil)
    invalidProfile.removeValue(forKey: "customDeficitLimits")
    invalidProfile["weeklyLossKg"] = -1
    invalidObject["profile"] = invalidProfile
    let invalidRate = try JSONSerialization.data(withJSONObject: invalidObject)
    precondition((try? JournalArchive.read(invalidRate)) == nil)
    invalidProfile["weeklyLossKg"] = 0.4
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
    precondition(restored.profile.weeklyLossKg == 0.4)
    precondition(restored.profile.customDeficitLimits == profile.customDeficitLimits)
    precondition(restored.profile.macroTargets == profile.customMacros)
    let importedKeys = try other.fetch(FetchDescriptor<CompleteDay>()).map(\.key)
    precondition(saved.contains(rice) && importedKeys == [MealAdviceContext.localDate(now)])
    var conflict = archive
    conflict.meals[0].id = UUID()
    let additions = try conflict.restore(into: other, settings: restored, favorites: saved, restoreProfile: false)
    let marksRemaining = try other.fetchCount(FetchDescriptor<CompleteDay>())
    precondition(additions == 1 && marksRemaining == 0, "A merge into an occupied day must reset its mark")
    let recovered = try other.fetch(FetchDescriptor<GymSession>())[0]
    precondition(recovered.blocks == session.blocks && recovered.pausedRest == session.pausedRest)
    print("AI correction, recovery cleanup, weekly review, backup round trip and duplicate import passed")
}

try await MainActor.run {
    try checkPayloadVersions()
    try checkStoreMigration()
    try checkMealChanges()
    try checkNutritionUpdate()
    try checkReportHistory()
    checkWorkoutCutoff()
    try checkGuidance()
    try checkAdvice()
    try checkAdaptiveGoals()
    try checkGoalSaving()
    try checkDailyBudget()
    checkChartSelection()
    try checkJournal()
}
