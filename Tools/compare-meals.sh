#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT
xcrun swiftc -module-cache-path "${TMPDIR:-/tmp}/foodjournal-swift-cache" \
    "$project_dir"/App/Core/{AIPrompt,AIWire,AITransport}.swift \
    "$project_dir"/App/Nutrition/{MealEstimate,NutritionCore,FoodCatalog}.swift \
    "$project_dir/Tools/CompareMeals.swift" -o "$build_dir/compare-meals"
"$build_dir/compare-meals" "$@"
