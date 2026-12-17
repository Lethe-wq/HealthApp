import SwiftUI

struct FoodPicker: View {
    @Environment(\.journalStyle) private var style
    private enum Filter: String, CaseIterable {
        case all = "全部", favorites = "收藏", personal = "我的", mcdonalds = "麦当劳", kfc = "肯德基", everyday = "日常"

        func includes(_ group: FoodGroup) -> Bool {
            switch self {
            case .all, .favorites: true
            case .personal: group == .personal
            case .mcdonalds: group == .mcdonalds
            case .kfc: group == .kfc
            case .everyday: group == .everyday
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(FavoriteFoods.self) private var favorites
    @State private var filter = Filter.all
    @State private var search = ""
    @State private var selection = FoodSelection()
    @State private var reviewing = false
    @State private var newFood: FoodPortion?
    @State private var editingFood: FoodPortion?
    let add: ([FoodPortion]) -> Void

    private var results: [CatalogFood] {
        if reviewing { return selection.choices.map(\.food) }
        return (favorites.personal + FoodCatalog.all).filter { food in
            filter.includes(food.group) && (filter != .favorites || favorites.contains(food.template))
                && (search.isEmpty || food.matches(search))
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !reviewing {
                    Picker("食物分类", selection: $filter) {
                        ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal).padding(.vertical, 8)
                }
                let matches = results
                List {
                    ForEach([FoodGroup.personal, .mcdonalds, .kfc, .everyday], id: \.self) { group in
                        let foods = matches.filter { $0.group == group }
                        if !foods.isEmpty {
                            Section {
                                ForEach(foods) { food in
                                    foodRow(food)
                                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                            if group == .personal {
                                                Button("修改", systemImage: "pencil") { editingFood = food.template }
                                                    .tint(style.onWhite)
                                            }
                                        }
                                }
                            } header: {
                                Text(group.rawValue).font(.headline).foregroundStyle(.primary)
                            } footer: {
                                if group == .kfc {
                                    Text("肯德基数据来自 FatSecret 中国。按克或毫升标注的食物，请在加入后核对食用量。")
                                } else if group == .personal {
                                    Text("左滑可修改常用食物。加入这餐后再调整，只影响这一次。")
                                }
                            }
                        }
                    }
                }
                .id(reviewing ? "review" : filter.rawValue)
                .listStyle(.plain)
                .scrollDismissesKeyboard(.immediately)
                .overlay {
                    if matches.isEmpty {
                        if filter == .personal && search.isEmpty {
                            ContentUnavailableView("还没有自存食物", systemImage: "fork.knife",
                                description: Text("点「新建」或在手动添加食物时选择保存到「我的食物」。"))
                        } else if filter == .favorites && search.isEmpty {
                            ContentUnavailableView("还没有收藏", systemImage: "star",
                                description: Text("点食物旁的星号收藏。手动添加的食物也可以在编辑时收藏。"))
                        } else {
                            ContentUnavailableView {
                                Label("没有找到食物", systemImage: "magnifyingglass")
                            } description: {
                                Text("换个关键词或切换到「全部」试试。")
                            } actions: {
                                Button("新建常用食物", action: createFood)
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "搜麦香鸡、笋卷、KFC、鸡蛋…")
            .onChange(of: search) { _, _ in reviewing = false }
            .navigationTitle(reviewing ? "已选食物" : "常用食物")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("新建", action: createFood)
                }
            }
            .sheet(item: $newFood) { item in
                PortionEditor(food: item, purpose: .createSaved) { saved in
                    selection.add(CatalogFood(.personal, saved))
                    filter = .personal
                    search = ""
                    reviewing = false
                }
            }
            .sheet(item: $editingFood) { item in
                PortionEditor(food: item, purpose: .editSaved) { saved in
                    selection.refresh(CatalogFood(.personal, saved))
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !selection.choices.isEmpty {
                    HStack {
                        Button { reviewing.toggle() } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 5) {
                                    Text(reviewing ? "继续选择" : "已选 \(selection.choices.count) 种")
                                    Image(systemName: reviewing ? "chevron.down" : "chevron.up").font(.caption)
                                }.font(.subheadline.weight(.semibold))
                                Text("共 \(selection.energy.mealNumber()) 千卡")
                                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button { add(selection.portions()) } label: {
                            Text("加入这餐").font(.headline).padding(.horizontal, 10).padding(.vertical, 5)
                        }.buttonStyle(.borderedProminent).tint(style.onWhite).foregroundStyle(.white)
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .background(.regularMaterial)
                }
            }
        }
    }

    private func createFood() {
        var item = FoodPortion.blank()
        item.basis = .perServing
        item.amount = 1
        item.name = search.trimmingCharacters(in: .whitespacesAndNewlines)
        newFood = item
    }

    private func foodRow(_ food: CatalogFood) -> some View {
        let item = food.template
        let count = selection.count(for: food)
        let starred = favorites.contains(item)
        return HStack(spacing: 4) {
            Button { favorites.toggle(item) } label: {
                Image(systemName: starred ? "star.fill" : "star")
                    .foregroundStyle(starred ? Color.orange : Color.secondary)
                    .frame(width: 36, height: 44)
            }
            .accessibilityLabel((starred ? "取消收藏" : "收藏") + food.title)
            Button { selection.add(food) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(food.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                    Text("\((item.total.energyKcal ?? 0).mealNumber()) 千卡 / \(item.amount.mealNumber(2)) \(item.basis.unit)")
                        .font(.subheadline).monospacedDigit()
                    Text("蛋白质 \((item.total.protein ?? 0).mealNumber(1)) 克 · \(item.source.rawValue)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }.accessibilityHint("添加到已选食物")
            if count > 0 {
                Button {
                    selection.subtract(food)
                    if selection.choices.isEmpty { reviewing = false }
                } label: {
                    Image(systemName: "minus.circle").font(.title3).frame(width: 38, height: 44)
                }.accessibilityLabel("减少\(food.title)")
                Text("\(count)").monospacedDigit().font(.body.bold())
                    .accessibilityLabel("已选 \(count) 份\(food.title)")
            }
            Button { selection.add(food) } label: {
                Image(systemName: "plus.circle.fill").font(.title2).frame(width: 38, height: 44)
            }.accessibilityLabel("增加\(food.title)")
        }
        .buttonStyle(.borderless)
        .listRowInsets(EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 12))
    }
}
