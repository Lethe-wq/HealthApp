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
run core App/Core/{Goals,AIWire}.swift Tests/CoreTests/main.swift
run nutrition App/Nutrition/{NutritionCore,MealEstimate}.swift Tests/NutritionTests/main.swift
run persistence App/Nutrition/{NutritionCore,FoodCatalog,FavoriteFoods,Meal}.swift Tests/NutritionTests/Persistence/main.swift
run label-vision App/Nutrition/{NutritionCore,MealEstimate,FoodLabelReader}.swift Tests/NutritionTests/Vision/main.swift
run training App/Workout/{GymCore,GymModels}.swift Tests/WorkoutTests/main.swift
run health App/Health/HealthMetrics.swift Tests/HealthTests/main.swift
run journal App/Core/{AppSettings,Goals,AIWire}.swift App/Health/{HealthMetrics,JournalReport,ChartSelection}.swift \
    App/Nutrition/{NutritionCore,FoodCatalog,FavoriteFoods,Meal,MealEstimate,PortionMemory,NextMeal}.swift \
    App/Workout/{GymCore,GymModels}.swift App/Backup/JournalArchive.swift Tests/JournalTests/{MealGuidance,main}.swift
