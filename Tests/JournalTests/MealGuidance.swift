import Foundation

@MainActor func checkGuidance() throws {
    let suite = "Guidance-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("glm-5.3-flash", forKey: "visionModel")
    defaults.set("gpt-5.4", forKey: "lastModel." + AIProvider.openAI.account)
    let settings = AppSettings(defaults: defaults)
    precondition(settings.provider == .zhipu)
    settings.select(.openAI)
    precondition(settings.model == "gpt-6.2-sol")
    settings.model = "gpt-5.4"
    settings.select(.zhipu)
    precondition(settings.model == "glm-5.3-flash")
    settings.select(.openAI)
    precondition(AppSettings(defaults: defaults).model == "gpt-5.4")
    for oldModel in ["gpt-5.4-mini", "gpt-5.4"] {
        defaults.removePersistentDomain(forName: suite)
        defaults.set(oldModel, forKey: "visionModel")
        defaults.set(oldModel, forKey: "lastModel." + AIProvider.openAI.account)
        let upgraded = AppSettings(defaults: defaults)
        precondition(upgraded.model == "gpt-6.2-sol")
        precondition(AppSettings(defaults: defaults).model == "gpt-6.2-sol")
        upgraded.model = oldModel
        precondition(AppSettings(defaults: defaults).model == oldModel)
    }

    var rice = FoodLibrary.foods[0].portion(amount: 200)
    let manual = rice
    rice.amountLow = 120; rice.amountHigh = 240
    var egg = FoodLibrary.foods[1].portion(amount: 50)
    egg.amountLow = 45; egg.amountHigh = 55
    precondition(PortionCorrection.reviewFirst([manual]) == nil)
    precondition(PortionCorrection.reviewFirst([egg, rice])?.id == rice.id)
    let original = [rice.id: rice]
    let edited = try MealEstimate.revised(#"{"items":[],"resize":[{"index":1,"amount":150}]}"#, existing: [rice])
    precondition(PortionCorrection.changes(from: [manual.id: manual], to: edited).isEmpty)
    precondition(PortionCorrection.changes(from: original, to: [rice]).isEmpty)
    precondition(PortionCorrection.changes(from: original, to: []).isEmpty)
    precondition(PortionCorrection.changes(from: original, to: edited + [rice]).isEmpty)
    let corrections = PortionCorrection.changes(from: original, to: edited)
    precondition(corrections.count == 1 && corrections.first?.amount == 150)
    settings.remember(corrections)
    let stored = AppSettings(defaults: defaults).corrections
    precondition(stored == corrections && stored[0].matches(rice) && !stored[0].matches(edited[0]))
    var changed = rice
    changed.basis = .per100mL
    precondition(!stored[0].matches(changed))
    changed = rice
    changed.name += "（生）"
    precondition(!stored[0].matches(changed))
    changed = rice
    changed.setAmount(180)
    settings.remember(PortionCorrection.changes(from: original, to: [changed]))
    precondition(settings.corrections.count == 1 && settings.corrections[0].amount == 180)
    settings.forget([stored[0].id])
    precondition(AppSettings(defaults: defaults).corrections.isEmpty)

    let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    precondition(NextMeal.upcoming(at: noon, logged: []) == .lunch)
    precondition(NextMeal.upcoming(at: noon, logged: [.lunch]) == .dinner)
    var profile = PersonalGoals()
    let totals = MealTotals(edited)
    for slot in MealSlot.allCases {
        let plan = NextMeal(totals: totals, profile: profile, slot: slot, selected: [])
        precondition(plan.local?.draft(slot: slot).canConfirm == true)
    }
    profile.confirmed = true; profile.calories = 1800; profile.protein = 98
    profile.customMacros = MacroTargets(carbs: 200, fat: 65)
    profile.age = "PRIVATE_METADATA"
    profile.allergies = "牛奶"
    let restricted = NextMeal(totals: totals, profile: profile, slot: .lunch, selected: [])
    precondition(restricted.options.isEmpty && restricted.local == nil && (try? restricted.prompt) == nil)
    let plan = NextMeal(totals: totals, profile: profile, slot: .dinner, selected: ["usda-168878","usda-171477","usda-170379","other"])
    let prompt = try plan.prompt
    precondition(prompt.contains("1605") && prompt.contains("牛奶") && !prompt.contains("PRIVATE_METADATA"))
    precondition(!prompt.contains("usda-171265") && !prompt.contains("麦当劳") && !prompt.contains("other"))
    precondition(plan.local != nil)
    let valid = #"{"items":[{"id":"usda-168878","grams":150,"kcal":99999},{"id":"usda-171477","grams":100}]}"#
    let suggestion = try plan.decode(valid)
    precondition(suggestion.totals.energy == 360 && suggestion.portions.count == 2)
    let draft = suggestion.draft(slot: .dinner)
    precondition(draft.canConfirm && draft.original == nil && draft.slot == .dinner && draft.photo == nil)
    for invalid in [#"{"items":[]}"#, #"{"items":[{"id":"usda-171265","grams":100}]}"#,
                    #"{"items":[{"id":"usda-168878","grams":-1}]}"#, #"{"items":[{"id":"usda-168878","grams":999}]}"#,
                    #"{"items":[{"id":"usda-168878","grams":50},{"id":"usda-168878","grams":50}]}"#,
                    #"{"items":[{"id":"unlisted","grams":100}]}"#] {
        precondition((try? plan.decode(invalid)) == nil)
    }
    print("Provider preferences, local portion corrections, ingredient restrictions, local totals and editable suggestions passed")
}
