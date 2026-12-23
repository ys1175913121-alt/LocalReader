import SwiftUI

enum LibraryReviewMode: String, Identifiable {
    case duplicates, missing
    var id: Self { self }
}

struct LibraryReview: View {
    let store: LibraryStore
    let mode: LibraryReviewMode
    let relocate: (ShelfItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var result: LibraryReport?
    @State private var selection = Set<UUID>()
    @State private var confirming = false
    @State private var removing = false
    @State private var revision = 0
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Group {
                if let result {
                    if result.isEmpty {
                        ContentUnavailableView {
                            Label(mode == .duplicates ? L10n.text("未发现重复或失效记录") : L10n.text("所有原文件均可访问"),
                                  systemImage: "checkmark.circle")
                        }
                    } else {
                        results(result)
                    }
                } else {
                    ProgressView("正在检查书架")
                }
            }
            .navigationTitle(mode == .duplicates ? Text("书架查重") : Text("失联文件"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }.disabled(removing)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("重新检查", systemImage: "arrow.clockwise") { revision += 1 }
                        .disabled(removing || result == nil)
                }
            }
            .alert("文件检查", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("确定") { if result == nil { dismiss() } }
            } message: { Text(failure ?? "") }
        }
        .interactiveDismissDisabled(removing)
        .task(id: revision) { await check() }
    }

    private func bulkActions(_ report: LibraryReport) -> some View {
        let all = report.selectAll(from: selection)
        let selectedAll = all == selection && report.keepsOnePerGroup(selection)
        return HStack(spacing: 12) {
            Button {
                if selectedAll {
                    selection.subtract((report.duplicates + report.sameNames).flatMap { $0.books.map(\.id) })
                } else {
                    selection = all
                }
            } label: {
                Label(selectedAll ? L10n.text("取消全选") : L10n.text("全选"),
                      systemImage: selectedAll ? "checkmark.circle.fill" : "circle")
                    .frame(minHeight: 40)
            }
            .accessibilityIdentifier("review-select-all")
            Spacer(minLength: 0)
            if !report.duplicates.isEmpty && !report.sameNames.isEmpty {
                Button("全选同名项") { selection = report.selectAll(from: selection, namesOnly: true) }
                    .disabled(report.selectAll(from: selection, namesOnly: true) == selection)
                    .accessibilityIdentifier("review-select-names")
            } else {
                Text("每组至少保留一本").font(.footnote).foregroundStyle(.secondary)
            }
        }.font(.subheadline.weight(.medium))
    }

    private func results(_ report: LibraryReport) -> some View {
        List {
            if !report.duplicates.isEmpty {
                Section {
                    Text("已勾选多余副本，优先保留最近读过的记录。每组至少留一本。")
                }
                ForEach(report.duplicates) { group in
                    Section("内容相同") {
                        ForEach(group.books) { book in row(book, report) }
                    }
                }
            }
            ForEach(report.sameNames) { group in
                Section("仅文件名相同，请手动核对") {
                    ForEach(group.books) { book in row(book, report) }
                }
            }
            if !report.missing.isEmpty {
                Section("找不到原文件") {
                    ForEach(report.missing) { book in row(book, report, relink: true) }
                }
            }
            if !report.uncertain.isEmpty {
                Section("暂时无法验证，请检查云盘、设备或访问权限") {
                    ForEach(report.uncertain) { book in row(book, report, relink: true, selectable: false) }
                }
            }
        }
        .disabled(removing)
        .safeAreaInset(edge: .bottom) {
            if removing {
                ProgressView("正在检查书架").padding()
            } else if !report.duplicates.isEmpty || !report.sameNames.isEmpty || !report.missing.isEmpty {
                VStack(spacing: 8) {
                    if !report.duplicates.isEmpty || !report.sameNames.isEmpty {
                        bulkActions(report)
                    }
                    Text("只移除勾选的书架记录，保留本地文件。").font(.footnote).foregroundStyle(.secondary)
                    Button(role: .destructive) { confirming = true } label: {
                        Text(L10n.text("移除所选记录（%@）", String(selection.count))).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("review-remove")
                    .disabled(selection.isEmpty || !report.keepsOnePerGroup(selection))
                    .confirmationDialog("移除书架记录？", isPresented: $confirming, titleVisibility: .visible) {
                        Button("移除记录", role: .destructive) {
                            removing = true
                            revision += 1
                        }
                        Button("取消", role: .cancel) {}
                    } message: {
                        if report.sameNames.contains(where: { group in group.books.contains { selection.contains($0.id) } }) {
                            Text("包含仅文件名相同的记录，内容可能不同。移除后备注、封面和进度会清除，本地文件保留。")
                        } else {
                            Text("这些记录的备注、封面和阅读进度将一并移除。本地文件不会删除。")
                        }
                    }
                }.padding().background(.regularMaterial)
            }
        }
    }

    private func row(_ book: ShelfItem, _ report: LibraryReport, relink: Bool = false,
                     selectable: Bool = true) -> some View {
        let checked = selection.contains(book.id)
        return HStack {
            Button {
                if checked { selection.remove(book.id) } else { selection.insert(book.id) }
            } label: {
                HStack(spacing: 12) {
                    if selectable {
                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(checked ? Color.red : Color.secondary)
                            .font(.title3)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.displayName).font(.headline)
                        Text(report.locations[book.id] ?? book.originalFileName)
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        HStack {
                            Text(book.createdAt, format: .dateTime.year().month().day().hour().minute())
                            if let progress = book.readingProgress { Text(progress.pageLabel) }
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!selectable)
            .accessibilityAddTraits(checked ? .isSelected : [])
            if relink {
                Button("重新定位") { relocate(book); dismiss() }.buttonStyle(.borderless)
            }
        }
    }

    private func check() async {
        defer { removing = false }
        let previous = result
        if !removing { result = nil }
        do {
            if mode == .missing || !removing { await store.synchronize() }
            else { try await store.load() }
            try Task.checkCancellation()
            let fresh = try await store.inspectLibrary(full: mode == .duplicates)
            try Task.checkCancellation()
            if removing, let previous {
                if !selection.isEmpty && previous.eligible(selection, after: fresh) == selection {
                    await store.flushReadingProgress()
                    try Task.checkCancellation()
                    try await store.remove(itemIDs: Array(selection))
                    store.missingCount = fresh.missing.filter { !selection.contains($0.id) }.count
                    store.uncertainCount = fresh.uncertain.count
                    dismiss()
                    return
                }
                failure = L10n.text("文件状态已变化，请重新核对。")
            }
            result = fresh
            selection = mode == .missing ? Set(fresh.missing.map(\.id)) : fresh.suggestions
        } catch is CancellationError {
            return
        } catch {
            failure = error.localizedDescription
        }
    }
}
