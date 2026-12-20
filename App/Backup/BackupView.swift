import SwiftUI
import SwiftData
import UniformTypeIdentifiers

private struct BackupDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json, .commaSeparatedText]
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw ArchiveIssue.invalid }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct BackupView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var settings: AppSettings
    @Environment(FavoriteFoods.self) private var favorites
    @State private var photos = false
    @State private var exporting = false
    @State private var importing = false
    @State private var working = false
    @State private var format = UTType.json
    @State private var file: BackupDocument?
    @State private var archive: JournalArchive?
    @State private var restoreProfile = false
    @State private var confirm = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                Toggle("在备份中包含餐照", isOn: $photos)
                Button("导出 JSON 备份", systemImage: "square.and.arrow.up") { export(.json) }
                Button("导出饮食明细 CSV", systemImage: "tablecells") { export(.commaSeparatedText) }
                NavigationLink("管理餐照占用") { PhotoStorage() }
                DisclosureGroup("备份包含哪些内容") {
                    Text("JSON 包含餐食、草稿、常吃套餐、收藏、饮食设置、完整日、训练计划和训练记录。每日预算快照、餐具和识别统计只保留在本机。CSV 仅含已确认食物。")
                        .font(.subheadline)
                }
            } header: { Text("导出到文件") } footer: {
                Text("文件未加密，请妥善保管。不导出密钥、健康授权或 Apple 健康原始数据。")
            }
            Section {
                Button("选择 JSON 备份", systemImage: "doc.badge.plus") { importing = true }
                if let archive {
                    LabeledContent("备份时间", value: archive.created.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("餐食（含草稿）", value: "\(archive.meals.count)")
                    LabeledContent("训练计划 / 记录", value: "\(archive.plans.count) / \(archive.sessions.count)")
                    LabeledContent("我的食物", value: "\(archive.bookmarks.personal.count)")
                    LabeledContent("常吃套餐", value: "\(archive.bookmarks.templates?.count ?? 0) 份")
                    Toggle("替换本机个人资料、目标及模型选择", isOn: $restoreProfile)
                    if restoreProfile, let limits = archive.profile.customDeficitLimits {
                        LabeledContent("备份中的缺口上限", value: limits.summary)
                        if limits.relaxesDefault {
                            Text(DeficitLimits.caution).font(.footnote).foregroundStyle(.orange)
                        }
                    }
                    Button("合并到本机") { confirm = true }
                    Button("取消导入", role: .cancel) { self.archive = nil }
                }
            } header: { Text("恢复到本机") } footer: {
                Text("仅从可信文件恢复，最大 100 MB。相同编号保留本机版本。收藏合并，同名套餐保留本机版本。已有进行中的训练时跳过备份中未结束的训练。合并到已有餐食的日期需重新标记完整。")
            }
            if working { ProgressView("正在处理…") }
        }
        .journalForm().navigationTitle("备份与恢复")
        .disabled(working)
        .fileExporter(isPresented: $exporting, document: file, contentType: format,
                      defaultFilename: "食练手记-\(MealAdviceContext.localDate(.now))") { result in
            file = nil
            do { _ = try result.get(); message = "文件已导出。" }
            catch { message = error.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            archive = nil
            restoreProfile = false
            do { load(try result.get()) } catch { message = error.localizedDescription }
        }
        .confirmationDialog("确认合并？新增记录无法一键撤销。", isPresented: $confirm, titleVisibility: .visible) {
            Button("确认合并") {
                guard let archive else { return }
                do {
                    let count = try archive.restore(into: context, settings: settings, favorites: favorites, restoreProfile: restoreProfile)
                    message = "已合并收藏，新增餐食、计划及训练记录共 \(count) 条。"
                    self.archive = nil
                } catch { message = error.localizedDescription }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if restoreProfile, let limits = archive?.profile.customDeficitLimits {
                Text("将同时恢复自定义缺口上限 \(limits.summary)。" + (limits.relaxesDefault ? DeficitLimits.caution : ""))
            }
        }
        .alert("备份与恢复", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
    }

    private func export(_ type: UTType) {
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                let snapshot = try JournalArchive(context: context, settings: settings, favorites: favorites, photos: photos && type == .json)
                let bytes = try await Task.detached(priority: .userInitiated) {
                    type == .json ? try snapshot.encoded() : snapshot.csv()
                }.value
                file = BackupDocument(bytes)
                format = type
                exporting = true
            } catch { message = error.localizedDescription }
        }
    }

    private func load(_ url: URL) {
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                archive = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let reader = try FileHandle(forReadingFrom: url)
                    defer { try? reader.close() }
                    guard let data = try reader.read(upToCount: JournalArchive.byteLimit + 1) else { throw ArchiveIssue.invalid }
                    return try JournalArchive.read(data)
                }.value
            } catch { message = error.localizedDescription }
        }
    }
}

private struct PhotoStorage: View {
    @EnvironmentObject private var settings: AppSettings
    @Query(sort: \Meal.date, order: .reverse) private var meals: [Meal]
    @Environment(\.modelContext) private var context
    @State private var removing: Meal?
    @State private var failed = false

    var body: some View {
        let sizes = Dictionary(uniqueKeysWithValues: meals.map { ($0.id, $0.storedPhotoSize) })
        let entries = meals.filter { sizes[$0.id, default: 0] > 0 }
        List {
            LabeledContent("\(entries.count) 张餐照", value: size(sizes.values.reduce(0, +)))
            ForEach(entries) { entry in
                HStack {
                    VStack(alignment: .leading) {
                        Text("\(entry.slotRaw) · \(entry.date.formatted(date: .abbreviated, time: .shortened))")
                        Text(size(sizes[entry.id, default: 0])).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("移除照片", role: .destructive) { removing = entry }
                }
            }
        }.journalForm().navigationTitle("餐照占用")
        .confirmationDialog("仅移除本机记录中的照片，保留餐食信息？", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { meal in
            Button("移除照片", role: .destructive) {
                do { try MealService(context: context, settings: settings).removePhoto(from: meal) }
                catch { failed = true }
            }
        }
        .alert("照片未能移除", isPresented: $failed) { Button("好") {} }
    }

    private func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
