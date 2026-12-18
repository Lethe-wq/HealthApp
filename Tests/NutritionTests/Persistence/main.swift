import Foundation
import SwiftData

@MainActor func testMealJournal() throws {
    let schema = Schema([Meal.self, CompleteDay.self])
    let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = ModelContext(container)
    let suite = "MealTests-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let service = MealService(context: context, settings: AppSettings(defaults: defaults))
    let today = Date()
    let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
    func fetch() throws -> [Meal] { try context.fetch(FetchDescriptor<Meal>()) }
    var draft = MealDraft(day: today)
    draft.slot = .lunch
    draft.portions = [FoodLibrary.foods[0].portion(amount: 150)]
    try service.save(draft, confirmed: false)
    try service.save(draft, confirmed: false)
    var meals = try fetch()
    precondition(meals.count == 1 && MealTotals.on(today, meals: meals).energy == 0)
    var edit = MealDraft(meal: meals[0])
    edit.note = "米饭吃了一半"
    edit.portions[0].setAmount(75)
    try service.save(edit, confirmed: true)
    meals = try fetch()
    precondition(meals.count == 1 && MealTotals.on(today, meals: meals).energy == 97.5)
    var duplicate = MealDraft(meal: meals[0], copyTo: yesterday)
    duplicate.portions[0].setAmount(200)
    try service.save(duplicate, confirmed: true)
    meals = try fetch()
    precondition(meals.count == 2 && MealTotals.on(today, meals: meals).energy == 97.5)
    precondition(MealTotals.on(yesterday, meals: meals).energy == 260)
    let original = meals.first { Calendar.current.isDate($0.date, inSameDayAs: today) }!
    precondition(original.note == "米饭吃了一半")
    var invalid = MealDraft(meal: original)
    invalid.portions[0].values.fat = nil
    do {
        try service.save(invalid, confirmed: true)
        preconditionFailure("Incomplete record was confirmed")
    } catch MealSaveError.incomplete {}
    try service.delete(original)
    meals = try fetch()
    precondition(meals.count == 1 && MealTotals.on(today, meals: meals).energy == 0)
    print("Meal persistence, confirmation, copy, history, edit and deletion checks passed")
}
try await MainActor.run { try testMealJournal() }

@MainActor func testCatalog() throws {
    let all = FoodCatalog.all
    precondition(Set(all.map(\.id)).count == all.count)
    precondition(all.allSatisfy {
        $0.template.canConfirm && $0.url?.scheme == "https" && $0.template.catalogID == $0.id
    })
    precondition(all.filter { $0.template.sourceID != nil }.count == FoodLibrary.foods.count)
    precondition(all.filter { $0.group == .kfc }.allSatisfy { $0.template.source == .reference })
    func match(_ query: String) -> CatalogFood {
        let matches = all.filter { $0.matches(query) }
        precondition(matches.count == 1, "\(query) got \(matches.map(\.title))")
        return matches[0]
    }
    let burger = match("麦当劳麦香鸡")
    let wrap = match(" 笋卷 ")
    let zinger = match("ＫＦＣ   香辣鸡腿堡")
    precondition(match("m记 McChicken").id == burger.id)
    precondition(match("肯德基老北卷").template.basis == .per100g)
    precondition(match("KfC豆浆").template.basis == .per100mL)
    precondition(match("水煮鸡蛋").template.sourceID == 173424)
    precondition(match("麦当劳 中薯").id != match("麦当劳大薯").id)
    precondition(!all.contains { $0.matches("肯德基 麦香鸡") })
    precondition(burger.template.basis == .perServing && burger.template.values.energyKcal == 1546 / 4.184)
    precondition(wrap.template.values.energyKcal == 342 && wrap.template.source == .reference)
    precondition(zinger.template.values.protein == 23.9 && zinger.template.values.carbs == 44.4)
    var basket = FoodSelection()
    basket.add(burger)
    basket.add(wrap)
    basket.add(zinger)
    basket.add(burger)
    basket.subtract(zinger)
    precondition(basket.count(for: burger) == 2 && basket.count(for: zinger) == 0)
    let order = basket.portions()
    precondition(order.count == 2 && order[0].amount == 2 && order[1].amount == 1)
    precondition(basket.energy == MealTotals(order).energy && order[0].id != basket.portions()[0].id)
    var half = order[1]
    half.setAmount(0.5)
    precondition(half.total.energyKcal == 171 && half.total.fat == 7.5)
    precondition(half.catalogID == wrap.id)
    half.resetReference()
    precondition(half.source == .manual && half.sourceID == nil && half.catalogID == nil)

    let suite = "FoodJournalTests-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let favorites = FavoriteFoods(defaults: defaults)
    favorites.toggle(burger.template)
    favorites.toggle(.blank())
    var label = FoodPortion(name: "日常牛奶", amount: 250, basis: .per100mL,
        values: NutritionValues(energyKcal: 60, protein: 3, carbs: 4, fat: 3), source: .label)
    label.labelText = "只存营养值，不存原文"
    label.basisVerified = false
    favorites.toggle(label)
    precondition(favorites.personal.isEmpty)
    label.basisVerified = true
    favorites.toggle(label)
    let reloaded = FavoriteFoods(defaults: defaults)
    precondition(reloaded.contains(burger.portion()) && reloaded.personal.count == 1)
    let saved = reloaded.personal[0].portion()
    precondition(saved.id != label.id && saved.labelText == nil && saved.total.energyKcal == 150)
    reloaded.toggle(saved)
    reloaded.toggle(burger.template)
    precondition(!reloaded.contains(burger.template) && reloaded.personal.isEmpty)
    let first = reloaded.savePersonal(saved)
    let again = reloaded.savePersonal(saved)
    precondition(first != nil && again?.id == first?.id && reloaded.personal.count == 1)
    var small = saved
    small.setAmount(125)
    let second = reloaded.savePersonal(small)
    precondition(second?.id != first?.id && second?.template.total.energyKcal == 75)
    precondition(reloaded.savePersonal(.blank()) == nil && reloaded.personal.count == 2)
    var custom = FoodPortion(name: "手作卷", amount: 1, basis: .perServing,
                             values: NutritionValues(energyKcal: 320, protein: 18, carbs: 30, fat: 14), source: .manual)
    let reusable = reloaded.savePersonal(custom)!
    custom = reusable.portion()
    custom.setAmount(0.5)
    precondition(custom.total.energyKcal == 160 && reloaded.personal.first?.template.amount == 1)
    var basketWithMine = FoodSelection()
    basketWithMine.add(reusable)
    var revised = reusable.template
    revised.values.energyKcal = 340
    let replacement = reloaded.updatePersonal(revised)!
    basketWithMine.refresh(replacement)
    precondition(replacement.id == reusable.id && basketWithMine.energy == 340)
    precondition(FavoriteFoods(defaults: defaults).personal.first?.template.values.energyKcal == 340)
    precondition(custom.total.energyKcal == 160 && reloaded.personal.count == 3)
    precondition(reloaded.updatePersonal(custom) == nil)

    let oldJSON = #"[{"id":"9348F170-FEC6-4100-8E31-EAE299394062","name":"大米","amount":150,"basis":"每 100 克","values":{"energyKcal":130,"protein":2.69,"carbs":28.2,"fat":0.28},"source":"USDA 食材库","sourceID":168878,"uncertainty":"","basisVerified":true}]"#
    let legacy = try JSONDecoder().decode([FoodPortion].self, from: Data(oldJSON.utf8))
    precondition(legacy[0].catalogID == nil && legacy[0].total.energyKcal == 195)
    let container = try ModelContainer(for: Meal.self, CompleteDay.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = ModelContext(container)
    let service = MealService(context: context, settings: AppSettings(defaults: defaults))
    let start = Calendar.current.startOfDay(for: .now)
    let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: start)!
    var draft = MealDraft(day: start, start: .library)
    draft.date = start
    draft.slot = .lunch
    let initial = draft
    precondition(!draft.hasChanges(from: initial))
    draft.addFoods(order)
    precondition(draft.hasChanges(from: initial))
    draft.addFoods([burger.portion()])
    precondition(draft.portions.count == 2 && draft.portions[0].amount == 3)
    draft.portions[1].setAmount(0.5)
    try service.save(draft, confirmed: true)
    var future = MealDraft(day: tomorrow)
    future.date = tomorrow
    future.portions = [zinger.portion()]
    try service.save(future, confirmed: true)
    let log = MealLog(try context.fetch(Meal.records(from: start, until: tomorrow)))
    precondition(log.confirmed.count == 1 && log.missing == ["早餐", "晚餐"])
    let afternoon = Calendar.current.date(bySettingHour: 15, minute: 30, second: 0, of: start)!
    precondition(log.overdue(on: start, now: afternoon) == ["早餐"])
    precondition(log.overdue(on: start, now: tomorrow) == log.missing)
    precondition(log.overdue(on: tomorrow, now: afternoon).isEmpty)
    precondition(abs(log.totals.energy - (1546 * 3 / 4.184 + 171)) < 0.0001)
    precondition(log.totals.protein == 52 && log.totals.carbs == 135 && log.totals.fat == 58.5)
    precondition(log.entries[0].portions[1].catalogID == wrap.id)
    var otherMeal = MealDraft(day: start)
    otherMeal.portions = [wrap.portion()]
    try service.save(otherMeal, confirmed: true)
    var zero = MealDraft(day: Calendar.current.date(byAdding: .day, value: -2, to: start)!)
    zero.portions = [match("零度").portion()]
    try service.save(zero, confirmed: true)
    var pending = MealDraft(day: Calendar.current.date(byAdding: .day, value: -1, to: start)!)
    pending.portions = order
    try service.save(pending, confirmed: false)
    let week = try context.fetch(Meal.records(from: Calendar.current.date(byAdding: .day, value: -6, to: start)!,
                                              until: tomorrow))
    let days = MealTotals.byDay(week)
    precondition(days.count == 2 && days[start]?.energy == log.totals.energy + 342)
    precondition(days[Calendar.current.startOfDay(for: zero.date)]?.energy == 0)
    precondition(days[Calendar.current.startOfDay(for: pending.date)] == nil)
    let damaged = log.entries[0].meal
    damaged.encodedPortions = Data("broken".utf8)
    precondition(MealLog([damaged]).confirmed.isEmpty)
    do {
        try service.save(MealDraft(meal: damaged), confirmed: false)
        preconditionFailure("Unreadable meal overwritten")
    } catch MealSaveError.unreadable {}
    print("\(all.count) catalog entries, aliases, servings, bookmarks, old records and day boundaries passed")
}
try await MainActor.run { try testCatalog() }

@MainActor func testThemeSelection() throws {
    let suite = "ThemeTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults)
    precondition(settings.theme == .pine)
    var profile = PersonalGoals()
    profile.preferences = "清淡"
    try settings.save(profile)
    settings.selectBudget(.dynamic)
    let model = settings.model
    for theme in JournalTheme.allCases {
        settings.theme = theme
        let reopened = AppSettings(defaults: defaults)
        precondition(reopened.theme == theme, "Theme did not survive relaunch: \(theme)")
        precondition(reopened.profile == profile && reopened.budgetMode == .dynamic && reopened.model == model)
    }
    defaults.set("unknown", forKey: "journalTheme")
    precondition(AppSettings(defaults: defaults).theme == .pine)
    print("Theme switching, relaunch, fallback and independent settings passed")
}
try await MainActor.run { try testThemeSelection() }

// Relative luminance in sRGB. Check the lighter end of each gradient as well as its base.
func checkThemeContrast() {
    func luminance(_ rgb: UInt32) -> Double {
        func linear(_ shift: Int) -> Double {
            let c = Double(rgb >> shift & 255) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }
    func check(_ fg: UInt32, _ bg: UInt32, _ theme: JournalTheme) {
        let a = luminance(fg), b = luminance(bg)
        let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
        precondition(ratio >= 4.5, "\(theme) \(String(fg, radix: 16)) on \(String(bg, radix: 16)): \(ratio)")
    }
    for theme in JournalTheme.allCases {
        let p = theme.palette
        for background in [p.start, p.end] {
            for text in [0xFFFFFF, p.highlight, p.detail, JournalTheme.apricot] {
                check(text, background, theme)
            }
        }
        for text in [p.tint, p.ink, p.comparison] {
            check(text, p.paper, theme)
            check(text, 0xFFFFFF, theme)
        }
        for text in [p.nightTint, p.nightComparison] {
            check(text, p.nightPaper, theme)
            check(text, 0x2C2C2E, theme)
        }
    }
    print("Theme card, light and dark palette contrast passed")
}
checkThemeContrast()
