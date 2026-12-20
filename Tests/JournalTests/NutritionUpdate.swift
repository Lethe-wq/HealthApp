import Foundation
import SwiftData

@MainActor func checkNutritionUpdate() throws {
    let suite = "Review-" + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: prefs)
    let foods = FavoriteFoods(defaults: prefs)
    let rice = FoodLibrary.foods[0].portion(amount: 100)
    let egg = FoodLibrary.foods[1].portion(amount: 50)
    let day = Date()
    var label = egg
    label.labelText = "private OCR"
    let template = MealTemplate(name: "早饭", slot: .breakfast, portions: [rice, label])
    precondition(foods.saveTemplate(template))
    let saved = FavoriteFoods(defaults: prefs).templates[0]
    var draft = saved.draft(on: day)
    draft.scale(by: 0.5)
    precondition(draft.portions.map(\.amount) == [50,25] && draft.portions[1].labelText == nil)
    precondition(saved.portions[0].amount == 100 && draft.slot == .breakfast)
    precondition(draft.photo == nil && draft.note.isEmpty && draft.canConfirm)
    precondition(!foods.saveTemplate(MealTemplate(name: " ", slot: .lunch, portions: [rice])))
    let old = try JSONDecoder().decode(FavoriteFoods.Saved.self, from: Data(#"{"catalogIDs":[],"personal":[]}"#.utf8))
    precondition(old.templates == nil)
    var custom = rice
    custom.resetReference()
    custom.values.energyKcal = 120
    precondition(foods.savePersonal(custom) != nil)
    let matched = foods.personalMatch(for: rice)
    precondition(matched?.values.energyKcal == 120 && matched?.id == rice.id)
    var other = rice
    other.basis = .perServing
    precondition(foods.personalMatch(for: other) == nil)
    var changed = rice
    changed.setAmount(125)
    let samples = EstimateSample.compare(estimated: [rice.id:rice], confirmed: [changed,egg], model: "test")
    precondition(samples.count == 1 && samples[0].absolutePercent == 20)
    settings.addSamples(samples)
    precondition(AppSettings(defaults: prefs).samples.count == 1)
    settings.clearSamples()
    precondition(AppSettings(defaults: prefs).samples.isEmpty)
    let data = Data([255,216,255,1])
    let after = Data([255,216,255,2])
    for provider in AIProvider.allCases {
        let model = provider.models[0]
        let request = try AIWire.request(prompt: MealEstimate.prompt(correction: "", paired: true),
                                         image: data, after: after, model: model,
                                         key: provider == .openAI ? "sk-demo" : "demo")
        let body = String(decoding: request.httpBody!, as: UTF8.self)
        precondition(body.components(separatedBy: "base64,").count == 3 && body.contains("餐后"))
        let unescaped = body.replacingOccurrences(of: "\\/", with: "/")
        precondition(unescaped.range(of: data.base64EncodedString())!.lowerBound < unescaped.range(of: after.base64EncodedString())!.lowerBound)
        precondition((try? AIWire.request(prompt: MealEstimate.prompt(correction: ""), image: nil, after: after,
                                          model: model, key: provider == .openAI ? "sk-demo" : "demo")) == nil)
    }
    let calendar = Calendar.current
    func offset(_ delta: Int) -> Date { calendar.date(byAdding: .day, value: delta, to: calendar.startOfDay(for: day))! }
    let week = HealthWeek(now: day)
    let weights = [offset(-7):99.0,offset(-6):73,offset(-1):72,offset(0):71]
    precondition(ReviewMetrics.movingMean(on: offset(0), weights: weights, calendar: calendar) == 72)
    precondition(ReviewMetrics.movingMean(on: offset(-3), weights: [:], calendar: calendar) == nil)
    let first = DayTarget(base: 2000, calories: 2200, protein: 10, macros: nil, dynamic: true, weeklyLoss: 0.4)
    settings.capture(first, on: offset(-1))
    let historyProfile = first.applying(to: PersonalGoals())
    let aiProfile = first.applying(to: PersonalGoals(), baseOnly: true)
    precondition(historyProfile.calories == 2200 && aiProfile.calories == 2000)
    precondition(aiProfile.macroTargets == MacroTargets.estimated(calories: 2000, protein: 10))
    var manual = first
    manual.manualMacros = MacroTargets(carbs: 150, fat: 55)
    precondition(manual.applying(to: PersonalGoals(), baseOnly: true).macroTargets == manual.manualMacros)
    let next = DayTarget(base: 1900, calories: 1900, protein: 20, macros: nil, dynamic: false, weeklyLoss: nil)
    settings.capture(next, on: day)
    let history = AppSettings(defaults: prefs).targets
    precondition(history[MealAdviceContext.localDate(offset(-1))]?.adjustment == 200)
    precondition(history[MealAdviceContext.localDate(offset(-2))] == nil)
    let totals = [offset(-1):MealTotals([rice,egg]),offset(0):MealTotals([rice]),offset(-2):MealTotals([egg])]
    let result = ReviewMetrics(week: week, complete: totals, targets: history)
    precondition(result.proteinDays == 2 && result.metProtein == 0 && result.plannedLoss == nil)
    let all = Dictionary(uniqueKeysWithValues: week.days.map { (MealAdviceContext.localDate($0), first) })
    let weekly = ReviewMetrics(week: week, complete: [offset(0):MealTotals([egg,egg])], targets: all)
    precondition(weekly.metProtein == 1 && abs((weekly.plannedLoss ?? 0) - 0.4) < 0.00001)
    let store = try ModelContainer(for: Schema(versionedSchema: JournalSchemaV2.self),
                                   configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = store.mainContext
    let cache = MealTotalsCache()
    let meal = Meal(date: day, slot: .lunch, confirmed: true, note: "",
                    portions: try JSONEncoder().encode([rice]), photo: nil)
    precondition(cache.totals([meal], calendar: calendar)[offset(0)]?.energy == 130)
    meal.encodedPortions = try JSONEncoder().encode([egg])
    meal.date = offset(-1)
    precondition(cache.totals([meal], calendar: calendar)[offset(-1)]?.energy == 77.5)
    precondition(cache.totals([], calendar: calendar).isEmpty)
    var snapshot = HealthSnapshot(week: week)
    snapshot.energy = [offset(-1): 0, offset(-2): 500, offset(0): 200]
    snapshot.restingEnergy = [offset(-1): 1600, offset(0): 1500]
    let comparison = EnergyComparison(week: week, totals: totals,
                                      marked: Set(totals.keys.map { MealAdviceContext.localDate($0) }), snapshot: snapshot)
    precondition(comparison.days.count == 1 && comparison.days[0].spent == 1600 && comparison.days[0].intake == 207.5)
    let service = MealService(context: context, settings: settings)
    var pictured = MealDraft(day: day)
    pictured.portions = [egg]
    pictured.photo = Data([255,216,255,1,2])
    try service.save(pictured, confirmed: true)
    let savedPhoto = try context.fetch(FetchDescriptor<Meal>())[0]
    precondition(savedPhoto.storedPhotoSize == 5 && savedPhoto.portions == [egg])
    try service.removePhoto(from: savedPhoto)
    let reloaded = try context.fetch(FetchDescriptor<Meal>())[0]
    precondition(reloaded.storedPhotoSize == 0 && reloaded.photo == nil && reloaded.portions == [egg])
    settings.vessels = [Vessel(name: "private cup", milliliters: 250)]
    settings.addSamples(samples)
    let archive = try JournalArchive(context: context, settings: settings, favorites: foods, photos: false)
    let encoded = try archive.encoded()
    let copy = try JournalArchive.read(encoded)
    precondition(copy.bookmarks.templates?.first?.name == "早饭")
    let json = String(decoding: encoded, as: UTF8.self)
    precondition(!json.contains("private OCR") && !json.contains("private cup") && !json.contains("estimateSamples"))
    precondition(!json.contains("dayTargets") && !json.contains("weeklyLoss\""))
    var invalid = copy
    invalid.meals[0].confirmed = false
    invalid.meals[0].portions[0].setAmount(10_000_001)
    do {
        _ = try invalid.encoded()
        preconditionFailure("Unexpected oversized draft in archive")
    } catch MealSaveError.invalidFood(let name) {
        precondition(name.contains(egg.name) && name.contains(MealAdviceContext.localDate(day)))
    }
    foods.removeTemplate(saved.id)
    precondition(foods.templates.isEmpty)
    print("Templates, portion scaling, matching, paired images, local feedback, daily targets and weekly review passed")
}

@MainActor func checkReportHistory() throws {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/New_York")!
    let now = cal.date(from: DateComponents(year: 2026, month: 3, day: 12, hour: 15))!
    let live = ReportPeriod(ending: nil, now: now, calendar: cal)
    let past = ReportPeriod(ending: live.shifted(-1), now: now, calendar: cal)
    precondition(live.week.now == now && live.shifted(1) == live.today)
    precondition(past.key == "2026-03-05" && !past.isCurrent && past.shifted(1) == live.week.today)
    precondition(ReportPeriod.date(for: past.key, calendar: cal) == past.week.today)
    precondition(ReportPeriod.date(for: "2026-02-31", calendar: cal) == nil)
    precondition(past.week.now < live.week.firstDay && live.week.firstDay.timeIntervalSince(past.week.now) < 0.01)
    var snap = HealthSnapshot(week: past.week)
    var meals = [Date: MealTotals](), marks = Set<String>(), targets = [String: DayTarget]()
    var profile = PersonalGoals()
    profile.confirmed = true
    profile.calories = 3456
    profile.protein = 142
    profile.weeklyLossKg = 0.2
    profile.targetWeight = 64
    func key(_ day: Date) -> String { MealAdviceContext.localDate(day, timeZone: cal.timeZone) }
    func review() -> WeekReview {
        WeekReview(period: past, snapshot: snap, local: [], totals: meals, marked: marks, targets: targets, currentProfile: profile)
    }
    for i in 0..<14 {
        let date = cal.date(byAdding: .day, value: -i, to: past.week.today)!
        var totals = MealTotals([])
        totals.energy = 2020
        totals.protein = i == 2 ? 90 : 121
        meals[date] = totals
        if i != 0 { marks.insert(key(date)) }
        if i != 1 { targets[key(date)] = DayTarget(base: 2100, calories: 2200, protein: 120, macros: nil, dynamic: true, weeklyLoss: 0.4) }
        if i != 2 && i != 3 && i != 4 && i != 5 && i != 6 {
            snap.weights.append(WeightReading(id: UUID(), date: date, kilograms: i < 7 ? 72 : 73))
        }
    }
    let early = review()
    precondition(early.profile.targetWeight == nil)
    precondition(early.report.weightChange == nil && early.report.canCompareNutrition)
    precondition(early.metrics.proteinDays == 5 && early.metrics.metProtein == 4 && early.plannedLoss == nil)
    precondition(early.focus(.protein) == past.week.days[4] && early.focus(.calories) == past.week.days[5])
    precondition(early.budgetDeltas == Array(repeating: -180.0, count: 5))
    precondition(early.days[6].difference(.calories) == nil && early.days[5].difference(.protein) == nil)
    snap.weights.append(WeightReading(id: UUID(), date: past.week.days[1], kilograms: 72))
    targets[past.key]?.targetWeight = 68
    let full = review()
    precondition(full.report.weightChange == -1 && full.profile.calories == 2100 && full.profile.targetWeight == 68)
    let advice = WeeklyAdvice(report: full.report, profile: full.profile, health: "PRIVATE", historical: true)
    let text = advice.prompt.input
    precondition(text.contains("2100") && !text.contains("3456") && !text.contains("2200") && !text.contains("PRIVATE") && !text.contains("今天"))
    targets.removeValue(forKey: past.key)
    precondition(!review().profile.confirmed)
    let domain = "Reports-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let settings = AppSettings(defaults: defaults)
    settings.weeklyReviews[past.key] = SavedWeeklyReview(created: now, model: "test", finding: "发现", action: "建议",
                                                       nutrition: full.nutritionContext, base: 2100, protein: 120)
    let again = AppSettings(defaults: defaults)
    precondition(again.weeklyReviews[past.key]?.action == "建议" && again.weeklyReviews[live.key] == nil)
    again.weeklyReviews[past.key] = nil
    precondition(AppSettings(defaults: defaults).weeklyReviews.isEmpty)
    print("历史周报、夏令时、目标隔离、缺测、AI 隐私与跨启动保存通过")
}
