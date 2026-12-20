import Foundation

enum PortionBasis: String, CaseIterable, Codable {
    case per100g = "每 100 克", per100mL = "每 100 毫升", perServing = "每份"
    var unit: String {
        switch self { case .per100g: "克"; case .per100mL: "毫升"; case .perServing: "份" }
    }
    var denominator: Double { self == .perServing ? 1 : 100 }
}

struct NutritionValues: Codable, Equatable {
    static let kilojoulesPerKcal = 4.184
    var energyKcal: Double?
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var basis: PortionBasis?
    var complete: Bool {
        [energyKcal, protein, carbs, fat].allSatisfy { value in
            guard let value else { return false }
            return value.isFinite && value >= 0
        }
    }

    func scaled(by factor: Double) -> NutritionValues {
        NutritionValues(energyKcal: energyKcal.map { $0 * factor }, protein: protein.map { $0 * factor },
                        carbs: carbs.map { $0 * factor }, fat: fat.map { $0 * factor })
    }
}

enum FoodSource: String, Codable {
    case database = "USDA 食材库", label = "包装标签", ai = "AI 估算", manual = "手动填写"
    case mcdonalds = "麦当劳中国", reference = "第三方参考", china = "中国食物成分表"
}

struct FoodPortion: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var amount: Double
    var basis: PortionBasis
    var values: NutritionValues
    var source: FoodSource
    var sourceID: Int?
    // Optional so meals saved before the menu was added still decode.
    var catalogID: String?
    var amountLow: Double?
    var amountHigh: Double?
    var uncertainty = ""
    var basisVerified = true
    var labelText: String?
    var total: NutritionValues { values.scaled(by: amount / basis.denominator) }
    // Drafts may omit values, but every stored number must round-trip through a backup.
    var storable: Bool {
        [amount, amountLow, amountHigh, values.energyKcal, values.protein, values.carbs, values.fat]
            .compactMap { $0 }.allSatisfy { (0...10_000_000).contains($0) }
    }
    var canConfirm: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && amount.isFinite && amount > 0 &&
        storable && basisVerified && values.complete && total.complete && nutritionIssue == nil
    }
    var nutritionIssue: String? {
        guard values.complete else { return nil }
        if basis == .per100g {
            let sum = (values.protein ?? 0) + (values.carbs ?? 0) + (values.fat ?? 0)
            if sum > 101 || (values.energyKcal ?? 0) > 1000 {
                return "每 100 克的营养值异常，请核对单位与份量。"
            }
        }
        return nil
    }
    var energyInterval: ClosedRange<Double> {
        let density = (values.energyKcal ?? 0) / basis.denominator
        return min(amountLow ?? amount, amount) * density ... max(amountHigh ?? amount, amount) * density
    }
    var hasRange: Bool { amountLow != nil && amountHigh != nil }

    mutating func resetReference() {
        sourceID = nil
        catalogID = nil
        if source == .label { basisVerified = false }
        else { source = .manual }
    }

    mutating func changeBasis(to newBasis: PortionBasis) {
        guard basis != newBasis else { return }
        basis = newBasis
        values = NutritionValues()
        amount = 0
        amountLow = nil
        amountHigh = nil
        uncertainty = ""
        resetReference()
    }

    mutating func setAmount(_ newAmount: Double) {
        if amount > 0, newAmount > 0 {
            let factor = newAmount / amount
            amountLow = amountLow.map { $0 * factor }
            amountHigh = amountHigh.map { $0 * factor }
        } else {
            amountLow = nil
            amountHigh = nil
        }
        amount = newAmount
    }

    static func blank(source: FoodSource = .manual) -> FoodPortion {
        FoodPortion(name: "", amount: 100, basis: .per100g, values: NutritionValues(), source: source)
    }
}

struct StapleFood: Identifiable {
    let id: Int
    let name: String
    let values: NutritionValues
    let aliases: String
    init(_ id: Int, _ name: String, _ kcal: Double, _ protein: Double, _ carbs: Double, _ fat: Double, _ aliases: String = "") {
        self.id = id
        self.name = name
        self.aliases = aliases
        self.values = NutritionValues(energyKcal: kcal, protein: protein, carbs: carbs, fat: fat)
    }
    func portion(amount: Double) -> FoodPortion {
        FoodPortion(name: name, amount: amount, basis: .per100g, values: values, source: .database,
                    sourceID: id, catalogID: "usda-\(id)")
    }
}

enum FoodLibrary {
    // USDA FoodData Central, SR Legacy, abridged API values per 100 g, CC0.
    // Numeric IDs link each preparation to its original FoodData Central record.
    static let foods = [
        StapleFood(168878, "长粒白米饭（熟）", 130, 2.69, 28.2, 0.28, "大米饭 主食"),
        StapleFood(173424, "水煮全蛋", 155, 12.6, 1.12, 10.6, "鸡蛋 水煮蛋 水煮鸡蛋"),
        StapleFood(172475, "北豆腐（生，石膏点制）", 144, 17.3, 2.78, 8.72),
        StapleFood(171265, "全脂牛奶（3.25% 乳脂，按克）", 61, 3.15, 4.8, 3.25),
        StapleFood(171477, "去皮鸡胸肉（烤熟）", 165, 31.02, 0, 3.57),
        StapleFood(171077, "去皮鸡胸肉（生）", 120, 22.5, 0, 2.62),
        StapleFood(170379, "西兰花（生）", 34, 2.82, 6.64, 0.37),
        StapleFood(170393, "胡萝卜（生）", 41, 0.93, 9.58, 0.24),
        StapleFood(173944, "香蕉（去皮）", 89, 1.09, 22.8, 0.33),
        StapleFood(171688, "带皮苹果（生）", 52, 0.26, 13.8, 0.17)
    ]
}

enum LabelParser {
    static func parse(_ raw: String) -> NutritionValues {
        let text = raw.folding(options: [.widthInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "，", with: ".")
        var values = NutritionValues()
        let bases: [(String, PortionBasis)] = [
            (#"(?:每|per\s*)?100\s*(?:毫升|ml)"#, .per100mL),
            (#"(?:每|per\s*)?100\s*(?:克|g\b)"#, .per100g),
            (#"每\s*(?:一)?份|per\s*serving|amount\s+per\s+serving"#, .perServing)
        ]
        let matches = bases.filter { text.range(of: $0.0, options: .regularExpression) != nil }
        // Multiple nutrition columns need human selection.
        if matches.count == 1 { values.basis = matches[0].1 }
        if matches.count > 1 { return values }
        for row in text.components(separatedBy: .newlines) {
            if row.contains("能量") || row.contains("热量") || row.contains("energy") || row.contains("calories") {
                if let kcal = number(in: row, unit: "kcal|千卡|大卡|千卡路里") {
                    values.energyKcal = kcal
                } else if let kj = number(in: row, unit: "kj|千焦(?:耳)?") {
                    values.energyKcal = kj / NutritionValues.kilojoulesPerKcal
                } else if row.contains("calories"), !row.contains("%") {
                    values.energyKcal = number(in: row, unit: "$")
                }
            } else if row.contains("蛋白质") || row.contains("protein") {
                values.protein = number(in: row, unit: "克|g\\b")
            } else if row.contains("碳水化合物") || row.contains("carbohydrate") {
                values.carbs = number(in: row, unit: "克|g\\b")
            } else if (row.contains("脂肪") || row.contains("fat")) &&
                      !["饱和", "反式", "saturated", "trans"].contains(where: row.contains) {
                values.fat = number(in: row, unit: "克|g\\b")
            }
        }
        return values
    }

    private static func number(in text: String, unit: String) -> Double? {
        let pattern = #"(?<![\d.<≤-])(\d+(?:[.,]\d+)?)\s*(?:"# + unit + ")"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return Double(text[range].replacingOccurrences(of: ",", with: "."))
    }
}

enum MealAdviceContext {
    static func localDate(_ day: Date, timeZone: TimeZone = .current) -> String {
        day.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
    }

    static func healthSummary(for day: Date, now: Date = Date(), calendar: Calendar = .current,
                              summary: @autoclosure () -> String?) -> String? {
        guard calendar.isDate(day, inSameDayAs: now) else { return nil }
        return summary()
    }
}
