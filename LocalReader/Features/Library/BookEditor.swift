import SwiftUI
import PhotosUI

struct BookEditor: View {
    @Environment(\.dismiss) private var dismiss
    let item: ShelfItem
    let loader: any ShelfCoverLoading
    let store: LibraryStore
    @State private var name: String
    @State private var change: CoverChange = .keep
    @State private var selection: PhotosPickerItem?
    @State private var saving = false
    @State private var errorMessage: String?

    init(item: ShelfItem, loader: any ShelfCoverLoading, store: LibraryStore) {
        self.item = item
        self.loader = loader
        self.store = store
        _name = State(initialValue: item.displayName)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 24) {
                        Group {
                            if case .replace(let data) = change, let image = UIImage(data: data) {
                                Image(uiImage: image).resizable().scaledToFill()
                            } else if change == .reset {
                                Image(systemName: "book.closed").font(.largeTitle)
                            } else {
                                ShelfCoverView(item: item, loader: loader)
                            }
                        }
                        .frame(width: 92, height: 134)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 14) {
                            PhotosPicker(selection: $selection, matching: .images) {
                                Label("更换封面", systemImage: "photo")
                            }
                            .accessibilityIdentifier("choose-cover")
                            if selection != nil {
                                ProgressView()
                            } else if change == .reset {
                                Text("保存后使用原封面").font(.footnote).foregroundStyle(.secondary)
                                Button("撤销") { change = .keep }
                            } else if item.coverRevision != nil || change != .keep {
                                Button("恢复原封面") { change = .reset }
                            }
                        }
                        .buttonStyle(.borderless)
                    }.padding(.vertical, 8)
                }
                Section {
                    TextField("书名或备注", text: $name, axis: .vertical)
                        .accessibilityIdentifier("book-title")
                    if name != item.originalTitle {
                        Button("恢复原书名") { name = item.originalTitle }
                    }
                } header: { Text("书名或备注") }
                  footer: { Text("只修改书架中的名称和封面，原文件保持不变。") }
                Section("书籍信息") {
                    let current = store.items.first { $0.id == item.id } ?? item
                    LabeledContent("原文件", value: item.originalFileName)
                    if let pages = current.totalPages ?? current.readingProgress?.pageCount {
                        LabeledContent("总页数", value: L10n.text("%@ 页", String(pages)))
                    }
                    if current.supportsTextCount {
                        LabeledContent("总字数", value: current.countSummary ??
                            (store.unavailableCounts.contains(item.id) || current.status != .available ? L10n.text("暂时无法统计") : L10n.text("统计中…")))
                        Text("仅计算可提取的汉字、字母和数字，不含空格和标点。图片中的文字不计入。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    LabeledContent("导入时间", value: item.createdAt.formatted(.dateTime.locale(L10n.locale).year().month().day().hour().minute()))
                    if item.readingProgress != nil, let date = item.lastOpenedAt {
                        LabeledContent("最近阅读", value: date.readingTime)
                    }
                }
            }
            .navigationTitle(L10n.text("编辑书籍"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saving = true
                        Task {
                            defer { saving = false }
                            do {
                                try await store.editBook(id: item.id, name: name, cover: change)
                                dismiss()
                            } catch { errorMessage = error.localizedDescription }
                        }
                    }
                    .disabled(saving || selection != nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .interactiveDismissDisabled(saving)
            .task(id: selection) {
                guard let photo = selection else { return }
                do {
                    guard let data = try await photo.loadTransferable(type: Data.self) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let jpeg = try await CoverPhoto.jpeg(from: data)
                    try Task.checkCancellation()
                    change = .replace(jpeg)
                } catch {
                    if !Task.isCancelled { errorMessage = L10n.text("未能读取图片，请选择其他图片。") }
                }
                if !Task.isCancelled { selection = nil }
            }
            .alert("编辑书籍", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("好") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }
}
