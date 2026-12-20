import AVFoundation
import PhotosUI
import SwiftData
import SwiftUI

private enum PhotoPurpose: String, Identifiable { case meal, after, label; var id: Self { self } }

struct MealEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.journalStyle) private var style
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var writing: Bool
    @Environment(FavoriteFoods.self) private var favorites
    @State private var singleServing: [FoodPortion]?
    @State private var afterPhoto: Data?
    @State private var showVessels = false
    @State private var matched: Set<UUID> = []
    @State private var comparison: [UUID: FoodPortion] = [:]
    @State private var sampleModel = ""
    @State private var collectSamples = false
    @State private var openedEntry = false
    @State private var showAI = false
    @State private var instruction = ""
    @State private var draft: MealDraft
    private let initial: MealDraft
    @State private var confirmDiscard = false
    @State private var hasRecovery = false
    @State private var editing: FoodPortion?
    @State private var showLibrary = false
    @State private var camera = false
    @State private var purpose: PhotoPurpose = .meal
    @State private var offeredCamera = false
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var picker = false
    @State private var working = false
    @State private var pendingTask: Task<Void, Never>?
    @State private var message: String?
    @State private var estimates: [FoodPortion] = []
    @State private var recognitionResponse: AIResponse?
    @State private var showEstimates = false
    @State private var origins: [UUID: FoodPortion]
    @State private var rememberChanges = true
    @State private var accepted: Set<UUID> = []
    let didSave: (Date) -> Void

    init(draft: MealDraft, didSave: @escaping (Date) -> Void) {
        _draft = State(initialValue: draft)
        initial = draft
        _origins = State(initialValue: Dictionary(draft.portions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }))
        self.didSave = didSave
    }

    var body: some View {
        if draft.start == .library {
            FoodPicker { items in
                draft.addFoods(items)
                draft.start = .manual
            }
        } else {
            editor
        }
    }

    private var editor: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("用餐时间", selection: $draft.date, displayedComponents: [.date, .hourAndMinute])
                    Picker("餐别", selection: $draft.slot) {
                        ForEach(MealSlot.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                }
                if showsPhotoFirst { photoSection }
                Section {
                    if !draft.portions.isEmpty {
                        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                        layout {
                            Text("整餐份量").font(.subheadline.weight(.medium))
                            ForEach([0.5, 1, 2], id: \.self) { amount in
                                Button { setServings(amount) } label: {
                                    Text(amount == 0.5 ? "半份" : amount == 1 ? "一份" : "两份")
                                        .frame(maxWidth: .infinity)
                                }.buttonStyle(.bordered).font(.subheadline)
                                    .tint(servings == amount ? style.tint : .secondary)
                            }
                        }
                    }
                    ForEach(draft.portions) { item in
                        Button { editing = item } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.name.isEmpty ? "待命名食物" : item.name).foregroundStyle(Color.primary)
                                    Text("\(item.amount.mealNumber(3)) \(item.basis.unit) · \(item.source.rawValue)")
                                        .font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
                                    if !item.uncertainty.isEmpty { Text(item.uncertainty).font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel)) }
                                }
                                Spacer()
                                if item.canConfirm {
                                    Text("\((item.total.energyKcal ?? 0).mealNumber()) 千卡").font(.footnote)
                                } else { Text("待补全").font(.footnote).foregroundStyle(.orange) }
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                            }
                        }.swipeActions { Button("删除", role: .destructive) { singleServing = nil; draft.portions.removeAll { $0.id == item.id } } }
                    }.onDelete { singleServing = nil; draft.portions.remove(atOffsets: $0) }
                    Button { showLibrary = true } label: { Label("从常用食物添加", systemImage: "fork.knife.circle") }
                    photoMenu("扫描包装营养标签", icon: "text.viewfinder", mode: .label)
                    Button { editing = .blank() } label: { Label("手动添加食物", systemImage: "square.and.pencil") }
                } header: { Text("餐中食物") } footer: { Text("点击食物可调整份量，左滑可删除。标签照片仅在本机识别。") }
                if !showsPhotoFirst {
                    Section {
                        Button { showAI.toggle() } label: {
                            HStack {
                                Label(draft.portions.isEmpty ? "AI 记餐与备注" : "AI 修正与备注", systemImage: "sparkles")
                                Spacer()
                                if draft.photo != nil { Image(systemName: "photo") }
                                if !draft.note.isEmpty { Image(systemName: "note.text") }
                                Image(systemName: showAI ? "chevron.up" : "chevron.down").font(.caption)
                            }
                        }
                    }
                    if showAI { photoSection }
                }
                if !comparison.isEmpty {
                    Section {
                        Toggle("保存本次 AI 份量对照", isOn: $collectSamples)
                    } footer: {
                        Text("确认后在本机对比最近一次应用的 AI 估算与最终份量。可在设置中查看和清除。")
                    }
                }
                if !corrections.isEmpty {
                    Section {
                        Toggle("确认后在本机记住份量修正", isOn: $rememberChanges)
                        if rememberChanges {
                            ForEach(corrections) { change in
                                LabeledContent(change.name, value: "\(change.amount.mealNumber(2)) \(change.basis.unit)")
                            }
                        }
                    } footer: {
                        Text("只在确认餐食后记住。下次 AI 识别同名食物时供你选用，可在设置中删除。")
                    }
                }
                Section {
                    Button(draft.original?.confirmed == true ? "改为草稿" : "保存草稿") { save(confirmed: false) }
                        .disabled(!canSaveDraft)
                } footer: { Text("草稿会将未应用的文字保存在本机备注中。确认后才会计入当日汇总。") }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { confirmationBar }
            .disabled(working)
            .overlay {
                if working {
                    VStack(spacing: 12) {
                        ProgressView("正在处理…")
                        Button("取消处理") { pendingTask?.cancel() }
                    }.padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .journalForm().navigationTitle(draft.original == nil ? "记录一餐" : "编辑餐食").navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if hasEdits { confirmDiscard = true }
                        else { dismiss() }
                    }.disabled(working)
                }
            }
            .interactiveDismissDisabled(working || hasEdits)
            .confirmationDialog("这餐还有未保存的更改", isPresented: $confirmDiscard, titleVisibility: .visible) {
                if canSaveDraft && draft.original?.confirmed != true {
                    Button("保存草稿") { save(confirmed: false) }
                }
                Button("放弃更改", role: .destructive) {
                    do { try meals.discardRecovery(draft); dismiss() }
                    catch { message = "删除临时草稿失败，请重试。" }
                }
                Button("继续编辑", role: .cancel) {}
            }
            .sheet(item: $editing) { item in
                let isManual = item.source == .manual && !draft.portions.contains { $0.id == item.id }
                PortionEditor(food: item, purpose: isManual ? .manual : .meal) { saved in
                    singleServing = nil
                    if let i = draft.portions.firstIndex(where: { $0.id == saved.id }) { draft.portions[i] = saved }
                    else { draft.portions.append(saved) }
                }
            }
            .sheet(isPresented: $showLibrary) {
                FoodPicker { items in
                    singleServing = nil
                    draft.addFoods(items)
                    showLibrary = false
                }
            }
            .sheet(isPresented: $showVessels) {
                NavigationStack {
                    VesselList { vessel in
                        instruction += (instruction.isEmpty ? "" : "\n") + vessel.description
                        showVessels = false
                    }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showVessels = false } } }
                }
            }
            .sheet(isPresented: $showEstimates) { estimatesSheet }
            .task {
                if !openedEntry {
                    openedEntry = true
                    if initial.start == .manual && initial.original == nil && !initial.hasContent {
                        editing = .blank()
                    } else if initial.start == .text {
                        writing = true
                    }
                }
                guard draft.start == .photo || draft.start == .label, !offeredCamera else { return }
                offeredCamera = true
                purpose = draft.start == .label ? .label : .meal
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    await openCamera(mode: purpose)
                } else { picker = true }
            }
            .photosPicker(isPresented: $picker, selection: $pickedPhoto, matching: .images)
            .onChange(of: pickedPhoto) { _, item in
                guard let item else { return }
                run {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw MealRecognitionError.invalidImage }
                    try await handle(data)
                }
                pickedPhoto = nil
            }
            .fullScreenCover(isPresented: $camera) {
                MealCamera { image in
                    camera = false
                    guard let image else { return }
                    run {
                        guard let data = image.jpegData(compressionQuality: 0.92) else { throw MealRecognitionError.invalidImage }
                        try await handle(data)
                    }
                }.ignoresSafeArea()
            }
            .alert("餐食记录", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") { message = nil }
            } message: { Text(message ?? "") }
        }
    }

    private var servings: Double {
        guard let initial = singleServing?.first?.amount, initial > 0, let item = draft.portions.first else { return 1 }
        return item.amount / initial
    }

    private func setServings(_ factor: Double) {
        if singleServing == nil { singleServing = draft.portions }
        draft.portions = singleServing ?? draft.portions
        draft.scale(by: factor)
    }

    private var meals: MealService { MealService(context: context, settings: settings) }

    private var canSaveDraft: Bool {
        draft.hasContent || !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var hasEdits: Bool { hasRecovery || afterPhoto != nil || draft.hasChanges(from: initial) || !instruction.isEmpty }
    private var showsPhotoFirst: Bool { draft.start == .photo || draft.start == .text }

    private var confirmationBar: some View {
        let totals = MealTotals(draft.portions)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(draft.canConfirm ? "合计" : "已补全") \(totals.energy.mealNumber()) 千卡")
                    .font(.headline).monospacedDigit()
                if totals.hasRange {
                    Text("估算 \(totals.low.mealNumber())–\(totals.high.mealNumber()) 千卡").font(.caption)
                }
                if draft.canConfirm {
                    Text("蛋白质 \(totals.protein.mealNumber(1)) · 碳水 \(totals.carbs.mealNumber(1)) · 脂肪 \(totals.fat.mealNumber(1)) 克")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(draft.portions.isEmpty ? "先添加食物" : "请补齐待核对的食物信息").font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { save(confirmed: true) } label: {
                Text("确认记餐").font(.headline)
                    .padding(.horizontal, 18).frame(minHeight: 48)
                    .foregroundStyle(draft.canConfirm ? Color.white : Color(uiColor: .secondaryLabel))
                    .background(draft.canConfirm ? style.onWhite : Color(uiColor: .systemFill), in: Capsule())
            }.buttonStyle(.plain).disabled(!draft.canConfirm)
        }.padding(.horizontal, 18).padding(.vertical, 10).background(.regularMaterial)
    }

    private var photoSection: some View {
        Section {
            if let data = draft.photo, let image = UIImage(data: data) {
                HStack {
                    VStack {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 180)
                        if afterPhoto != nil { Text("餐前").font(.caption) }
                    }
                    if let afterPhoto, let after = UIImage(data: afterPhoto) {
                        VStack {
                            Image(uiImage: after).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 180)
                            Text("餐后 · 仅本次").font(.caption)
                        }
                    }
                }
                photoMenu(afterPhoto == nil ? "添加餐后照片" : "更换餐后照片", icon: "photo.on.rectangle", mode: .after)
                if afterPhoto != nil {
                    Button("移除餐后照片", role: .destructive) { afterPhoto = nil; recognitionResponse = nil }
                    Text("识别时发送两张照片。餐后照片仅本次使用，退出后不保留。").font(.caption).foregroundStyle(.secondary)
                }
            }
            TextField(draft.start == .text && draft.portions.isEmpty ? "例如：一碗米饭、150 克鸡胸肉" : "补充菜名、用油、吃了多少，或纠正识别结果", text: $instruction, axis: .vertical)
                .lineLimit(2...6).focused($writing)
            Button("餐具参考", systemImage: "cup.and.saucer") {
                writing = false
                showVessels = true
            }
            let ready = (draft.photo != nil && draft.portions.isEmpty) ||
                !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            Button { writing = false; analyze() } label: {
                Label(draft.portions.isEmpty ? (draft.photo == nil ? "用文字记餐" : "识别餐照") : "用 AI 修正这餐", systemImage: "sparkles")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(ready ? Color.white : Color(uiColor: .secondaryLabel))
                    .background(ready ? style.onWhite : Color(uiColor: .secondarySystemFill), in: Capsule())
            }.buttonStyle(.plain).disabled(!ready)
            if let recognitionResponse { AIResponseButton(response: recognitionResponse) }
            if draft.photo != nil {
                Button("移除餐照", role: .destructive) { draft.photo = nil; afterPhoto = nil; recognitionResponse = nil }
            }
            photoMenu(draft.photo == nil ? "添加餐照" : "更换餐照", icon: "camera", mode: .meal)
            TextField("本机备注（不发送）", text: $draft.note, axis: .vertical)
            if !draft.note.isEmpty && instruction.isEmpty {
                Button("复制备注到 AI 输入框") { instruction = draft.note }
            }
        } header: { Text("AI 记餐") } footer: {
            Text("例如“两碗米饭、150 克鸡胸肉”。已有食物时请说明要改哪项，例如“米饭只吃一半”。发送给\(settings.provider.rawValue)的内容包括文字、已选餐照和当前餐的食物名称及份量。")
        }
    }

    private var corrections: [PortionCorrection] {
        PortionCorrection.changes(from: origins, to: draft.portions).filter { !settings.corrections.contains($0) }
    }

    private func suggestion(for item: FoodPortion) -> PortionCorrection? {
        guard !draft.portions.contains(where: { $0.id == item.id }) else { return nil }
        return settings.corrections.first { $0.matches(item) }
    }

    private func reviewed(_ item: FoodPortion) -> FoodPortion {
        var copy = matched.contains(item.id) ? favorites.personalMatch(for: item) ?? item : item
        if accepted.contains(item.id), let correction = suggestion(for: item) {
            copy.setAmount(correction.amount)
        }
        return copy
    }

    private func applyEstimates() {
        for item in estimates {
            if let original = origins[item.id], original.name == item.name, original.basis == item.basis { continue }
            origins[item.id] = item
        }
        comparison = Dictionary(estimates.filter { estimate in
            !draft.portions.contains(where: { $0 == estimate })
        }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        sampleModel = settings.model
        singleServing = nil
        draft.portions = estimates.map(reviewed)
        instruction = ""
        showEstimates = false
    }

    private var estimatesSheet: some View {
        NavigationStack {
            List {
                if let focus = PortionCorrection.reviewFirst(estimates.map(reviewed)) {
                    Section {
                        Label("优先核对 · \(focus.name)", systemImage: "scope").font(.headline)
                        let range = focus.energyInterval
                        Text("这项的份量对估算影响最大，热量约 \(range.lowerBound.mealNumber())–\(range.upperBound.mealNumber()) 千卡。应用后点开食物，可按实际吃下的份量调整。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Section("更新后的整餐") {
                    ForEach(estimates) { estimate in
                        let item = reviewed(estimate)
                        let previous = draft.portions.first { $0.id == item.id }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(previous == nil ? "新增" : previous == item ? "保留" : "修改").font(.caption.bold()).foregroundStyle(.secondary)
                            if let previous, previous != item {
                                Text("\(previous.name) · \(previous.amount.mealNumber(2)) \(previous.basis.unit)").strikethrough().foregroundStyle(.secondary)
                            }
                            Text("\(item.name) · \(item.amount.mealNumber(2)) \(item.basis.unit)").font(.headline)
                            if previous != estimate, let personal = favorites.personalMatch(for: estimate) {
                                let selected = matched.contains(item.id)
                                Text("我的食物 · \(personal.basis.rawValue) \((personal.values.energyKcal ?? 0).mealNumber()) 千卡")
                                    .font(.caption).foregroundStyle(.secondary)
                                Button(selected ? "恢复识别营养值" : "使用我的营养值", systemImage: "star") {
                                    if selected { matched.remove(item.id) } else { matched.insert(item.id) }
                                }.buttonStyle(.borderless).font(.subheadline)
                            }
                            if let change = suggestion(for: estimate) {
                                let selected = accepted.contains(estimate.id)
                                Text("本次 AI 估算 \(estimate.amount.mealNumber(2)) \(estimate.basis.unit) · 上次修正 \(change.amount.mealNumber(2)) \(change.basis.unit)")
                                    .font(.caption).foregroundStyle(.secondary)
                                Button(selected ? "恢复本次估算" : "采用上次份量", systemImage: selected ? "arrow.uturn.backward" : "clock.arrow.circlepath") {
                                    if selected { accepted.remove(estimate.id) } else { accepted.insert(estimate.id) }
                                }.buttonStyle(.borderless).font(.subheadline)
                            }
                            if let energy = item.total.energyKcal {
                                Text("\(energy.mealNumber()) 千卡 · \(item.source.rawValue)").font(.subheadline)
                            }
                            if let low = item.amountLow, let high = item.amountHigh {
                                Text("约 \(low.mealNumber(1))–\(high.mealNumber(1)) \(item.basis.unit) · \(item.uncertainty)").font(.caption)
                            }
                        }
                    }
                    ForEach(draft.portions.filter { old in !estimates.contains { $0.id == old.id } }) { old in
                        Text("将移除 · \(old.name)").foregroundStyle(.red)
                    }
                }
                Section {
                    Button("应用到这餐", action: applyEstimates)
                } footer: { Text("请先核对修改内容。应用后仍可逐项调整，确认餐食后才计入汇总。") }
                if let recognitionResponse { AIResponseButton(response: recognitionResponse) }
            }.journalForm().navigationTitle("核对 AI 结果").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { showEstimates = false } } }
        }
    }

    private func photoMenu(_ title: String, icon: String, mode: PhotoPurpose) -> some View {
        Menu {
            Button("拍照", systemImage: "camera") {
                Task { await openCamera(mode: mode) }
            }
            Button("从照片图库选择", systemImage: "photo") { purpose = mode; picker = true }
        } label: { Label(title, systemImage: icon) }
    }

    @MainActor private func openCamera(mode: PhotoPurpose) async {
        purpose = mode
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            message = "此设备没有可用相机，请从照片图库选择。"
            return
        }
        if await AVCaptureDevice.requestAccess(for: .video) { camera = true }
        else { message = "相机访问已关闭。可从照片图库选择，或在系统设置中打开相机权限。" }
    }

    @MainActor private func handle(_ data: Data) async throws {
        let image = try await MealRecognition.prepare(data)
        try Task.checkCancellation()
        if purpose == .meal { draft.photo = image; afterPhoto = nil; recognitionResponse = nil; return }
        if purpose == .after { afterPhoto = image; recognitionResponse = nil; return }
        let text = try await FoodLabelReader.readLabel(image)
        try Task.checkCancellation()
        let parsed = LabelParser.parse(text)
        var item = FoodPortion.blank(source: .label)
        item.values = parsed
        item.basis = parsed.basis ?? .per100g
        item.amount = item.basis.denominator
        item.basisVerified = false
        item.labelText = text
        editing = item
    }

    private func analyze() {
        let photo = draft.photo
        recognitionResponse = nil
        run {
            // Persist a new meal before the network round trip so the photo is recoverable.
            if draft.original == nil && photo != nil {
                try meals.save(draft, confirmed: false)
                hasRecovery = true
            }
            let prompt = MealEstimate.prompt(correction: instruction, existing: draft.portions, hasPhoto: photo != nil, paired: afterPhoto != nil)
            let response = try await AIClient.complete(prompt: prompt, image: photo, after: afterPhoto, model: settings.model)
            try Task.checkCancellation()
            recognitionResponse = response
            let updated = try MealEstimate.revised(response.content, existing: draft.portions)
            guard updated != draft.portions else {
                message = updated.isEmpty
                    ? "没能确认食物或你吃下的份量。请补充菜名、个人份量，或从食材库手动添加。"
                    : "这餐没有改动。请明确写出要改的食物和份量，同名食物可注明第几项。"
                return
            }
            estimates = updated
            matched = []
            accepted = []
            showEstimates = true
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        working = true
        pendingTask = Task { @MainActor in
            defer { working = false; pendingTask = nil }
            do { try await operation() }
            catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }

    private func save(confirmed: Bool) {
        do {
            var saving = draft
            if !confirmed && !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                saving.note = [draft.note, instruction].filter { !$0.isEmpty }.joined(separator: "\n")
            }
            try meals.save(saving, confirmed: confirmed, corrections: rememberChanges ? corrections : [])
            if confirmed && collectSamples {
                settings.addSamples(EstimateSample.compare(estimated: comparison, confirmed: saving.portions, model: sampleModel))
            }
            didSave(draft.date)
            dismiss()
        } catch {
            message = "保存失败，请重试。\(error.localizedDescription)"
        }
    }
}
