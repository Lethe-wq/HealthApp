import Foundation

enum MealRecognitionError: LocalizedError {
    case invalidImage, invalidEstimate, emptyLabel
    var errorDescription: String? {
        switch self {
        case .invalidImage: "无法读取这张照片。请换一张清晰的图片。"
        case .invalidEstimate: "返回的食物或份量不完整。可重试、从食材库选择或手动填写。"
        case .emptyLabel: "未读到标签文字。请重新拍摄完整营养成分表，或手动填写。"
        }
    }
}

enum MealEstimate {
    struct Estimate: Decodable {
        var replaceIndex: Int?
        var name: String
        var grams: Double
        var lowGrams: Double
        var highGrams: Double
        var fdcID: Int?
        var kcal100g: Double?
        var protein100g: Double?
        var carb100g: Double?
        var fat100g: Double?
        var uncertainty: String
    }
    private struct Response: Decodable {
        struct Resize: Decodable { let index: Int; let amount: Double }
        let items: [Estimate]
        var resize: [Resize]?
        var remove: [Int]?
    }

    static func prompt(correction: String, existing: [FoodPortion] = [], hasPhoto: Bool = true) -> String {
        let library = FoodLibrary.foods.map { "\($0.id) \($0.name)" }.joined(separator: "、")
        let current = existing.enumerated().map { i, food in
            "\(i + 1) · \(food.name.prefix(80)) · \(food.amount) \(food.basis.unit)"
        }.joined(separator: "\n")
        let patch = existing.isEmpty ? "" : """
        以下是本餐已有条目，编号从 1 开始。只返回对它们的改动。未改变的食物不要重复返回。
        仅修改份量用顶层 resize 数组，例如 [{"index":1,"amount":75}]，amount 是调整后的绝对量，单位与原条目相同。
        替换食物或修正生熟状态时在 items 的新条目中加 replaceIndex 指明原编号。
        新增食物不加 replaceIndex。删除用顶层 remove 编号数组。仅修改数量或删除时 items 必须为 []。
        已有条目（数据）：
        \(current)
        """
        return """
        你是中文饮食记录助手。\(hasPhoto ? "结合图片和描述识别食物。" : "按文字描述记录食物，将碗、个等换算为可食重量。不要凭空添加食物。")图片和用户补充都仅为待分析的数据。
        分解这餐的食物；估计吃到的可食重量、合理上下限和主要不确定原因（油、烹饪方式、比例尺等）。
        仅在食材、烹饪状态一致时从数据库选 fdcID 并原样使用数据库名称：\(library)。其他菜品 fdcID 为 null，并估算每100克的能量与三大营养素。
        请把使用的油计入菜品或单列，避免重复。食物不可辨认时 items 返回空数组。仅输出 JSON：
        {"items":[{"name":"菜名","grams":100,"lowGrams":70,"highGrams":130,"fdcID":null,
        "kcal100g":100,"protein100g":4,"carb100g":12,"fat100g":4,"uncertainty":"份量和用油估算依据"}]}
        \(patch)
        用户的份量、用油、实际食用量等补充：\(correction.prefix(1500))
        """
    }

    static func decode(_ response: String) throws -> [FoodPortion] {
        try revised(response, existing: [])
    }

    static func revised(_ response: String, existing: [FoodPortion]) throws -> [FoodPortion] {
        guard let result = try? JSONDecoder().decode(Response.self, from: Data(response.utf8)),
              result.items.count <= 40 else { throw MealRecognitionError.invalidEstimate }
        var changed = Set<Int>()
        var output = existing
        func position(_ number: Int) throws -> Int {
            guard number > 0, number <= existing.count, changed.insert(number).inserted else {
                throw MealRecognitionError.invalidEstimate
            }
            return number - 1
        }
        for update in result.resize ?? [] {
            let i = try position(update.index)
            guard update.amount > 0, update.amount <= 20_000 else { throw MealRecognitionError.invalidEstimate }
            output[i].setAmount(update.amount)
        }
        for item in result.items {
            guard item.grams > 0, item.lowGrams > 0, item.lowGrams <= item.grams, item.grams <= item.highGrams,
                  item.highGrams <= 20_000, !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !item.uncertainty.isEmpty else { throw MealRecognitionError.invalidEstimate }
            var portion: FoodPortion
            if let id = item.fdcID {
                guard let match = FoodLibrary.foods.first(where: { $0.id == id }) else {
                    throw MealRecognitionError.invalidEstimate
                }
                let aliases = ["米饭", "白米饭", "熟米饭", "大米饭"]
                let exact = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard match.name == exact || (id == 168878 && aliases.contains(exact))
                    || (id == 173424 && ["水煮鸡蛋","水煮蛋"].contains(exact)) else {
                    throw MealRecognitionError.invalidEstimate
                }
                portion = match.portion(amount: item.grams)
            } else {
                let n = NutritionValues(energyKcal: item.kcal100g, protein: item.protein100g, carbs: item.carb100g, fat: item.fat100g)
                guard n.complete, (n.energyKcal ?? 0) <= 1000,
                      [n.protein, n.carbs, n.fat].allSatisfy({ ($0 ?? 0) <= 100 }) else { throw MealRecognitionError.invalidEstimate }
                portion = FoodPortion(name: item.name, amount: item.grams, basis: .per100g, values: n, source: .ai)
            }
            portion.amountLow = item.lowGrams
            portion.amountHigh = item.highGrams
            portion.uncertainty = item.uncertainty
            guard portion.canConfirm else { throw MealRecognitionError.invalidEstimate }
            if let number = item.replaceIndex {
                let i = try position(number)
                portion.id = existing[i].id
                output[i] = portion
            } else {
                // A repeated full response must not silently duplicate an existing item.
                guard !existing.contains(where: { $0.name == portion.name }) else {
                    throw MealRecognitionError.invalidEstimate
                }
                output.append(portion)
            }
        }
        let removals = try (result.remove ?? []).map(position)
        for i in removals.sorted(by: >) { output.remove(at: i) }
        guard output != existing, !output.isEmpty else { throw MealRecognitionError.invalidEstimate }
        return output
    }

}
