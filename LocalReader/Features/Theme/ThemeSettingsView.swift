import SwiftUI

struct ThemeSettingsView: View {
    @Bindable var store: ThemeStore
    let assetStore: ThemeAssetStore?

    @State private var showNewTheme = false
    @State private var editingTheme: LocalTheme?
    @State private var errorMessage: String?

    init(store: ThemeStore, assetStore: ThemeAssetStore? = nil) {
        self.store = store
        self.assetStore = assetStore
    }

    var body: some View {
        ThemedSurface(page: store.resolvedPage(slot: .settings)) {
            List {
                Section("当前主题") {
                    VStack(alignment: .leading, spacing: 12) {
                        preview(store.activeTheme)
                            .frame(height: 156)
                        themeRow(store.activeTheme, active: true)
                    }
                    .padding(.vertical, 8)
                }

                Section("我的主题") {
                    ForEach(store.themes.filter { !$0.isBuiltIn && $0.id != store.activeTheme.id }) { theme in
                        themeRow(theme, active: false)
                            .swipeActions(edge: .leading) {
                                Button("应用") { apply(theme) }
                                    .tint(.accentColor)
                            }
                    }
                    Button {
                        showNewTheme = true
                    } label: {
                        Label("新建主题", systemImage: "plus")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("theme-create")
                }

                if !store.activeTheme.isBuiltIn {
                    Section {
                        Button("恢复默认主题") { apply(.defaultTheme) }
                            .accessibilityIdentifier("theme-restore-default")
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle(L10n.text("界面主题"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showNewTheme) {
            NavigationStack {
                ThemeEditorView(store: store, assetStore: assetStore)
            }
        }
        .sheet(item: $editingTheme) { theme in
            NavigationStack {
                ThemeEditorView(store: store, theme: theme, assetStore: assetStore)
            }
        }
        .alert("主题操作失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .task {
            if store.themes.isEmpty {
                do { try await store.load() }
                catch { errorMessage = error.localizedDescription }
            }
        }
    }

    private func preview(_ theme: LocalTheme) -> some View {
        let page = ThemeRendering.resolve(
            theme: theme, slot: .library, overrides: [:],
            assets: store.assets, assetURLProvider: assetStore
        )
        return ThemeBookStrip()
            .background {
                if page.isEnabled {
                    ThemePreviewView(page: page, showsSampleContent: false)
                } else {
                    WelcomePaper()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08))
            }
            .accessibilityHidden(true)
    }

    private func themeRow(_ theme: LocalTheme, active: Bool) -> some View {
        HStack(spacing: 12) {
            if !active {
                preview(theme).frame(width: 88, height: 60)
            }
            if theme.isBuiltIn {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.text("默认")).font(.headline)
                    Text("内置").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Button {
                    editingTheme = theme
                } label: {
                    HStack(spacing: 6) {
                        Text(theme.name).font(.headline).lineLimit(2).truncationMode(.middle)
                        Image(systemName: "pencil").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("theme-edit-" + theme.id.uuidString)
            }
            if theme.isBuiltIn { Spacer() }
            if active {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .accessibilityLabel("当前主题")
                    .accessibilityIdentifier("theme-active")
            }
            if !theme.isBuiltIn {
                Menu {
                    actions(for: theme, active: active)
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("更多操作")
                .accessibilityIdentifier("theme-actions-" + theme.id.uuidString)
            }
        }
        .padding(.vertical, active ? 0 : 4)
        .contextMenu {
            if !theme.isBuiltIn { actions(for: theme, active: active) }
        }
    }

    @ViewBuilder
    private func actions(for theme: LocalTheme, active: Bool) -> some View {
        if !active {
            Button("应用", systemImage: "checkmark.circle") { apply(theme) }
        }
        Button("复制", systemImage: "plus.square.on.square") {
            perform { _ = try await store.copy(themeID: theme.id) }
        }
        if !active {
            Button("删除", systemImage: "trash", role: .destructive) {
                perform { try await store.delete(themeID: theme.id) }
            }
        }
    }

    private func apply(_ theme: LocalTheme) {
        perform { try await store.apply(themeID: theme.id) }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await action() }
            catch { errorMessage = error.localizedDescription }
        }
    }
}
