#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
run() {
    local name="$1"
    shift
    xcrun swiftc -module-cache-path "${TMPDIR:-/tmp}/foodjournal-swift-cache" "$@" -o "$work/$name"
    "$work/$name"
}
run core App/Core/{Goals,AIPrompt,AIWire}.swift Tests/CoreTests/main.swift
run nutrition App/Core/AIPrompt.swift App/Nutrition/{NutritionCore,FoodCatalog,MealEstimate}.swift Tests/NutritionTests/main.swift
run persistence App/Core/{StoredList,AppSettings,JournalTheme,Goals,AIPrompt,AIWire}.swift \
    App/Nutrition/{NutritionCore,FoodCatalog,FavoriteFoods,JournalPreferences,Meal,MealService,PortionMemory}.swift \
    Tests/NutritionTests/Persistence/main.swift
run label-vision App/Core/AIPrompt.swift App/Nutrition/{NutritionCore,FoodCatalog,MealEstimate,FoodLabelReader}.swift Tests/NutritionTests/Vision/main.swift
run training App/Core/StoredList.swift App/Workout/{GymCore,GymModels}.swift Tests/WorkoutTests/main.swift
run health App/Health/HealthMetrics.swift Tests/HealthTests/main.swift
run journal App/Core/{StoredList,AppSettings,JournalTheme,Goals,GoalDraft,AIPrompt,AIWire,JournalStore}.swift App/Health/{HealthMetrics,JournalReport,ChartSelection,DailyBudget}.swift \
    App/Nutrition/{NutritionCore,FoodCatalog,FavoriteFoods,JournalPreferences,Meal,MealService,MealEstimate,PortionMemory,NextMeal,NutritionAdvice}.swift \
    App/Workout/{GymCore,GymModels}.swift App/Backup/JournalArchive.swift Tests/JournalTests/{AdaptiveGoals,DailyBudgetChecks,MealGuidance,Migration,NutritionUpdate,main}.swift
