import Foundation

enum FoodGroup: String, CaseIterable {
    case mcdonalds = "麦当劳", kfc = "肯德基", everyday = "日常食物", personal = "我的食物"

    var keywords: [String] {
        switch self {
        case .mcdonalds: ["麦当劳", "麦记", "麦麦", "金拱门", "m记", "mcd", "mcdonalds"]
        case .kfc: ["肯德基", "肯德鸡", "肯记", "kfc"]
        case .everyday: ["日常", "食材"]
        case .personal: ["我的"]
        }
    }
}

struct CatalogFood: Identifiable {
    let group: FoodGroup
    let title: String
    let template: FoodPortion
    let url: URL?
    private let keywords: [String]

    var id: String { template.catalogID ?? template.id.uuidString }

    init(_ group: FoodGroup, _ portion: FoodPortion, aliases: String = "", link: String? = nil) {
        self.group = group
        title = portion.name
        var item = portion
        if group == .mcdonalds || group == .kfc {
            item.name = "\(group.rawValue) · \(title)"
        }
        template = item
        url = link.flatMap(URL.init(string:))
        keywords = ([title] + aliases.components(separatedBy: " ")).map(Self.normalized)
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber }
    }

    func matches(_ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace).map { Self.normalized(String($0)) }
        return words.allSatisfy { word in
            if word.isEmpty || keywords.contains(where: { $0.contains(word) }) { return true }
            return group.keywords.contains { brand in
                if brand.contains(word) { return true }
                guard word.hasPrefix(brand) else { return false }
                let remainder = String(word.dropFirst(brand.count))
                return keywords.contains { $0.contains(remainder) }
            }
        }
    }

    func portion(count: Int = 1) -> FoodPortion {
        var item = template
        item.id = UUID()
        item.setAmount(item.amount * Double(count))
        return item
    }
}

// Reference values are snapshots. Persist the actual nutrients in each meal, never recalculate
// saved records from a newer menu. Only USDA entries may be used for the AI's fdcID lookup.
enum FoodCatalog {
    static let all = mcdonalds + kfc + staples + chinese
    static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    private static let staples = FoodLibrary.foods.map { food in
        CatalogFood(.everyday, food.portion(amount: 100), aliases: food.aliases,
                    link: "https://fdc.nal.usda.gov/food-details/\(food.id)/nutrients")
    }

    // McDonald's China publishes kJ, protein, fat and carbohydrate in that order per listed size.
    private static func mc(_ path: String, _ name: String, _ kj: Double, _ protein: Double, _ fat: Double,
                           _ carbs: Double, _ aliases: String = "", size: String = "") -> CatalogFood {
        let values = NutritionValues(energyKcal: kj / NutritionValues.kilojoulesPerKcal, protein: protein, carbs: carbs, fat: fat)
        let item = FoodPortion(name: name, amount: 1, basis: .perServing, values: values,
                               source: .mcdonalds, catalogID: "mc-\(path)\(size)")
        return CatalogFood(.mcdonalds, item, aliases: aliases, link: "https://www.mcdonalds.com.cn/product/\(path)")
    }

    private static let mcdonalds: [CatalogFood] = [
        mc("McChicken", "麦香鸡", 1546, 15, 17, 39, "麦香鸡堡 麦香鸡汉堡 McChicken mxj"),
        reference(.mcdonalds, "酥酥多笋卷", "1份", 342, 14, 36, 15, "笋卷 鸡肉卷 竹笋卷 笋丝卷"),
        mc("Grilled-Chicken-Sandwich", "板烧鸡腿堡", 1638, 23, 17, 35, "板烧堡 板烧鸡腿汉堡"),
        mc("spicy-chicken-filet", "麦辣鸡腿汉堡", 2029, 24, 24, 42, "麦辣鸡腿堡 麦辣堡 辣堡"),
        mc("Big-Mac", "巨无霸", 2146, 27, 26, 42, "BigMac 牛肉堡 汉堡"),
        mc("Filet-O-Fish", "麦香鱼", 1359, 16, 13, 35, "鱼堡 鳕鱼堡 麦香鱼汉堡"),
        mc("Double-Cheeseburger", "双层吉士汉堡", 1796, 27, 22, 31, "双吉 双层芝士汉堡 牛肉堡"),
        mc("Chicken-McNuggets", "麦乐鸡（5 块）", 890, 12, 12, 13, "鸡块 麦乐鸡块"),
        mc("Spicy-McWings", "麦辣鸡翅（2 块）", 937, 13, 15, 9, "辣翅"),
        mc("French-Fries", "薯条（小）", 877, 3, 9, 28, "小薯 小份薯条", size: "-s"),
        mc("French-Fries", "薯条（中）", 1210, 4, 12, 38, "中薯 中份薯条", size: "-m"),
        mc("French-Fries", "薯条（大）", 1587, 6, 16, 50, "大薯 大份薯条", size: "-l"),
        mc("Corn-Cup", "玉米杯（小）", 223, 2, 1, 7, "小玉米杯", size: "-s"),
        mc("Corn-Cup", "玉米杯（大）", 365, 4, 1, 12, "大玉米杯", size: "-l"),
        mc("Taro-Pie", "香芋派", 971, 2, 12, 28, "甜品"),
        mc("pineapple-pie", "菠萝派", 925, 2, 11, 27, "甜品"),
        mc("Coca-Cola", "可口可乐（小杯）", 446, 0, 0, 26, "小可 小杯可乐", size: "-s"),
        mc("Coca-Cola", "可口可乐（中杯）", 616, 0, 0, 36, "中可 中杯可乐", size: "-m"),
        mc("Coca-Cola", "可口可乐（大杯）", 936, 0, 0, 55, "大可 大杯可乐", size: "-l"),
        mc("Coca-Cola-Zero", "无糖可口可乐（中杯）", 0, 0, 0, 1, "零度 无糖可乐 中杯无糖可乐", size: "-m"),
        mc("Sausage-McMuffin-With-Egg", "猪柳蛋麦满分", 1618, 23, 21, 25, "早餐"),
        mc("Hash-Brown", "脆薯饼", 612, 1, 9, 14, "早餐 土豆饼")
    ]

    // FatSecret China entries. Some URLs end in "1份" even when the page specifies 100 g.
    // Keep the displayed basis independent from the URL and never assume a whole item weighs 100 g.
    private static func reference(_ group: FoodGroup, _ name: String, _ path: String, _ kcal: Double,
                                  _ protein: Double, _ carbs: Double, _ fat: Double, _ aliases: String = "",
                                  basis: PortionBasis = .perServing, title: String? = nil) -> CatalogFood {
        let values = NutritionValues(energyKcal: kcal, protein: protein, carbs: carbs, fat: fat)
        let item = FoodPortion(name: title ?? name, amount: basis.denominator, basis: basis, values: values,
                               source: .reference, catalogID: "ref-\(group.rawValue)-\(name)")
        return CatalogFood(group, item, aliases: aliases, link: "https://www.fatsecret.cn/热量营养/\(group.rawValue)/\(name)/\(path)")
    }

    private static let kfc: [CatalogFood] = [
        reference(.kfc, "香辣鸡腿堡", "1个", 513, 23.9, 44.4, 26.3, "辣堡 香辣鸡腿汉堡"),
        reference(.kfc, "新奥尔良烤鸡腿堡", "1个", 405, 25.6, 37.8, 16.3, "奥堡 奥尔良鸡腿堡 汉堡"),
        reference(.kfc, "老北京鸡肉卷", "1份", 257, 11.8, 23.7, 13.7, "老北卷 老北京卷", basis: .per100g),
        reference(.kfc, "吮指原味鸡", "1块", 242, 20.8, 6.3, 14.9, "炸鸡", title: "吮指原味鸡（1 块，87 克）"),
        reference(.kfc, "上校鸡块", "1块", 45, 2.4, 2.4, 2.9, "炸鸡块", title: "上校鸡块（1 块，20 克）"),
        reference(.kfc, "香辣鸡翅", "1个", 106, 6, 4, 7.5, "辣翅", title: "香辣鸡翅（1 块，25 克）"),
        reference(.kfc, "新奥尔良烤翅", "1份", 240, 22.1, 6.8, 13.8, "鸡翅 奥翅", basis: .per100g),
        reference(.kfc, "热辣香骨鸡", "1份", 226, 16.4, 8.5, 14, title: "热辣香骨鸡（87 克）"),
        reference(.kfc, "劲爆鸡米花", "100克", 239, 13.5, 16.5, 13.3, basis: .per100g),
        reference(.kfc, "薯条", "100克", 298, 4.3, 40.5, 15.5, basis: .per100g),
        reference(.kfc, "土豆泥", "1份", 65, 1.4, 12.8, 0.6, "鸡汁土豆泥"),
        reference(.kfc, "蛋挞", "1个", 196, 2.5, 14.5, 14.3, "葡式蛋挞 蛋塔 甜品"),
        reference(.kfc, "甜筒", "1个", 150, 4.5, 27, 4.5, "冰淇淋 甜品"),
        reference(.kfc, "巧克力圣代", "100克", 222, 6.43, 33.79, 6.43, "冰淇淋 甜品", basis: .per100g),
        reference(.kfc, "豆浆", "100毫升", 49, 2.16, 7.44, 1.2, "早餐", basis: .per100mL),
        reference(.kfc, "芝士猪柳蛋帕尼尼", "1份", 443, 18, 23, 31, "早餐", title: "芝士猪柳蛋帕尼尼（158 克）"),
        reference(.kfc, "芝士鸡肉帕尼尼", "100克", 193, 11.1, 26.6, 4.5, "早餐", basis: .per100g)
    ]

    // 中国食物成分表, per 100 g edible portion. These identifiers are unrelated to USDA IDs.
    private static func cn(_ id: Int, _ name: String, _ kj: Double, _ protein: Double, _ carbs: Double,
                           _ fat: Double, _ aliases: String = "") -> CatalogFood {
        let values = NutritionValues(energyKcal: kj / NutritionValues.kilojoulesPerKcal, protein: protein, carbs: carbs, fat: fat)
        let item = FoodPortion(name: name, amount: 100, basis: .per100g, values: values,
                               source: .china, catalogID: "cn-\(id)")
        return CatalogFood(.everyday, item, aliases: aliases, link: "https://nlc.chinanutri.cn/fq/foodinfo/\(id).html")
    }

    private static let chinese = [
        cn(272, "馒头", 947, 7, 47, 1.1, "早餐 主食"),
        cn(1339, "包子（猪肉馅）", 965, 7.3, 28.6, 10, "肉包 猪肉包 早餐"),
        cn(1573, "包子（三鲜馅）", 939, 7.4, 29.1, 8.6, "三鲜包 早餐"),
        cn(277, "油条", 1627, 6.9, 51, 17.6, "早餐"),
        cn(288, "粳米粥", 197, 1.1, 9.9, 0.3, "白粥 大米粥 稀饭 早餐"),
        cn(338, "豆浆（按克）", 65, 1.8, 1.1, 0.7, "早餐"),
        cn(1274, "燕麦片", 1593, 15, 66.9, 6.7, "早餐"),
        cn(958, "酸奶", 301, 2.5, 9.3, 2.7, "酸牛奶"),
        cn(316, "红薯（红心）", 432, 1.1, 24.7, 0.2, "甘薯 地瓜 山芋"),
        cn(292, "鲜玉米（可食部分）", 474, 4, 22.8, 1.2, "玉米粒 玉米棒"),
        cn(788, "瘦猪肉（生）", 600, 20.3, 1.5, 6.2, "猪瘦肉"),
        cn(982, "鸡蛋白", 254, 11.6, 3.1, 0.1, "蛋清")
    ]
}
