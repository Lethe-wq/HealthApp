import SwiftUI

extension Double {
    func mealNumber(_ places: Int = 0) -> String {
        formatted(.number.precision(.fractionLength(0...places)))
    }
}

struct PortionEditor: View {
    @Environment(\.journalStyle) private var style
    enum Purpose { case meal, manual, createSaved, editSaved }
    @Environment(\.dismiss) private var dismiss
    @Environment(FavoriteFoods.self) private var favorites
    @State private var food: FoodPortion
    @State private var kilojoules = false
    @State private var saveForLater = true
    @State private var saveFailed = false
    let purpose: Purpose
    let commit: (FoodPortion) -> Void

    init(food: FoodPortion, purpose: Purpose = .meal, commit: @escaping (FoodPortion) -> Void) {
        _food = State(initialValue: food)
        self.purpose = purpose
        self.commit = commit
    }

    private var title: String {
        switch purpose {
        case .meal: "编辑食物"
        case .manual: "手动添加食物"
        case .createSaved: "新建常用食物"
        case .editSaved: "修改常用食物"
        }
    }

    private func finish() {
        food.name = food.name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch purpose {
        case .createSaved, .editSaved:
            let result = purpose == .createSaved ? favorites.savePersonal(food) : favorites.updatePersonal(food)
            guard let result else { saveFailed = true; return }
            commit(result.template)
        case .manual, .meal:
            if purpose == .manual && saveForLater && food.canConfirm && favorites.savePersonal(food) == nil {
                saveFailed = true
                return
            }
            commit(food)
        }
        dismiss()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("食物与份量") {
                    TextField("食物或商品名称", text: Binding(get: { food.name }, set: { name in
                        if name != food.name && food.source != .label { food.resetReference() }
                        food.name = name
                    }))
                    Picker("营养值基准", selection: Binding(get: { food.basis }, set: { food.changeBasis(to: $0) })) {
                        ForEach(PortionBasis.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    quantityField
                    if food.basis == .perServing {
                        HStack {
                            ForEach([0.5, 1, 1.5, 2], id: \.self) { amount in
                                Button("\(amount.mealNumber(1)) 份") { food.setAmount(amount) }
                                    .frame(maxWidth: .infinity)
                                    .tint(food.amount == amount ? style.tint : Color.secondary)
                            }
                        }.buttonStyle(.bordered).font(.subheadline)
                    } else if food.amount > 0 {
                        Button("只吃了一半") { food.setAmount(food.amount / 2) }
                    }
                    if purpose == .manual {
                        Toggle("保存到「我的食物」", isOn: $saveForLater)
                        if saveForLater {
                            Text(food.canConfirm ? "点「完成」后可在常用食物中复用。" : "填齐名称、食用量和四项营养值后才能保存到食物库。未填齐时只加入这餐。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if purpose == .editSaved {
                        Text("保存后会更新常用食物，不影响已记录的餐食。").font(.footnote).foregroundStyle(.secondary)
                    } else if food.canConfirm && purpose == .meal {
                        let saved = favorites.contains(food)
                        Button { favorites.toggle(food) } label: {
                            Label(saved ? "取消收藏" : "收藏到常用食物", systemImage: saved ? "star.fill" : "star")
                        }
                    }
                    if food.hasRange, let low = food.amountLow, let high = food.amountHigh {
                        Text("估计份量 \(low.mealNumber(1))–\(high.mealNumber(1)) \(food.basis.unit) · \(food.uncertainty)")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("使用实测份量，移除估计范围") {
                            food.amountLow = nil
                            food.amountHigh = nil
                            food.uncertainty = ""
                        }
                    }
                }
                Section {
                    Picker("能量单位", selection: $kilojoules) {
                        Text("千卡 kcal").tag(false)
                        Text("千焦 kJ").tag(true)
                    }.pickerStyle(.segmented)
                    numberRow(kilojoules ? "能量（千焦）" : "能量（千卡）", key: \.energyKcal,
                              scale: kilojoules ? NutritionValues.kilojoulesPerKcal : 1)
                    numberRow("蛋白质（克）", key: \.protein)
                    numberRow("碳水化合物（克）", key: \.carbs)
                    numberRow("脂肪（克）", key: \.fat)
                } header: { Text("\(food.basis.rawValue)的营养值") } footer: {
                    if !food.storable { Text("份量或营养值超出可保存范围，请核对数值。").foregroundStyle(.red) }
                    if let issue = food.nutritionIssue { Text(issue).foregroundStyle(.red) }
                    if kilojoules { Text("1 千卡 = 4.184 千焦，汇总时自动换算。") }
                }
                if food.source == .label {
                    Section {
                        if let raw = food.labelText {
                            DisclosureGroup("查看标签识别原文") { Text(raw).font(.footnote).textSelection(.enabled) }
                        }
                        Toggle("已核对标签基准、单位和数值", isOn: $food.basisVerified)
                    } footer: { Text("识别遗漏的项目请根据包装补全。按份标注时，实际份量也请用「份」填写。") }
                }
                Section("来源") {
                    Text(food.source.rawValue)
                    if food.source == .database, let id = food.sourceID,
                       let url = URL(string: "https://fdc.nal.usda.gov/food-details/\(id)/nutrients") {
                        Link("USDA FoodData Central · \(id) ↗", destination: url)
                        Text("SR Legacy · CC0 公共领域数据").font(.footnote).foregroundStyle(.secondary)
                    } else if let id = food.catalogID, let url = FoodCatalog.byID[id]?.url {
                        Link(food.source == .reference ? "查看 FatSecret 中国条目 ↗" : "查看营养数据来源 ↗", destination: url)
                        if food.source == .reference || food.source == .mcdonalds {
                            Text("配方和实际份量可能有差异，请按所购商品核对。").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                if food.canConfirm {
                    Section("实际食用量") {
                        LabeledContent("热量", value: "\((food.total.energyKcal ?? 0).mealNumber()) 千卡")
                        Text("蛋白质 \((food.total.protein ?? 0).mealNumber(1)) 克 · 碳水 \((food.total.carbs ?? 0).mealNumber(1)) 克 · 脂肪 \((food.total.fat ?? 0).mealNumber(1)) 克")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .journalForm().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .alert("未能保存常用食物", isPresented: $saveFailed) {
                Button("好") {}
            } message: { Text("请检查是否已有完全相同的食物，并核对份量和营养值。") }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(purpose == .createSaved ? "收藏并选中" : "完成", action: finish)
                        .disabled(!food.storable || ((purpose == .createSaved || purpose == .editSaved) && !food.canConfirm))
                }
            }
        }
    }

    private var quantityField: some View {
        LabeledContent("实际食用（\(food.basis.unit)）") {
            TextField("数量", value: Binding(get: { food.amount == 0 ? nil : food.amount },
                                          set: { (amount: Double?) in food.setAmount(max(0, amount ?? 0)) }),
                      format: .number.precision(.fractionLength(0...3)))
                .multilineTextAlignment(.trailing).keyboardType(.decimalPad).accessibilityLabel("实际食用量")
        }
    }

    private func numberRow(_ title: String, key: WritableKeyPath<NutritionValues, Double?>, scale: Double = 1) -> some View {
        LabeledContent(title) {
            TextField("待填写", value: Binding(get: { food.values[keyPath: key].map { $0 * scale } },
                                          set: { (new: Double?) in
                food.values[keyPath: key] = new.map { $0 / scale }
                food.resetReference()
            }), format: .number.precision(.fractionLength(0...3)))
            .multilineTextAlignment(.trailing).keyboardType(.decimalPad).accessibilityLabel(title)
        }
    }
}
