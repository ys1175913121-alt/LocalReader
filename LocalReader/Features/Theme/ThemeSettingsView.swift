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
                ThemeRow(
                    theme: store.activeTheme,
                    isActive: true,
                    assets: store.assets,
                    assetStore: assetStore
                )
            }
            Section("我的主题") {
                ForEach(store.themes.filter { !$0.isBuiltIn }) { theme in
                    ThemeRow(
                        theme: theme,
                        isActive: theme.id == store.activeTheme.id,
                        assets: store.assets,
                        assetStore: assetStore
                    )
                        .contentShape(Rectangle())
                        .onTapGesture { editingTheme = theme }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button("应用") {
                                Task {
                                    do { try await store.apply(themeID: theme.id) }
                                    catch { errorMessage = error.localizedDescription }
                                }
                            }
                            .tint(.accentColor)
                        }
                        .contextMenu {
                            Button("应用", systemImage: "checkmark.circle") {
                                Task { try? await store.apply(themeID: theme.id) }
                            }
                            Button("复制", systemImage: "plus.square.on.square") {
                                Task { try? await store.copy(themeID: theme.id) }
                            }
                            Button("删除", systemImage: "trash", role: .destructive) {
                                Task { try? await store.delete(themeID: theme.id) }
                            }
                        }
                }
                Button {
                    showNewTheme = true
                } label: {
                    Label("新建主题", systemImage: "plus")
                }
                .accessibilityIdentifier("theme-create")
            }
            Section("默认主题") {
                ThemeRow(
                    theme: store.themes.first(where: \.isBuiltIn) ?? .defaultTheme,
                    isActive: store.activeTheme.isBuiltIn,
                    assets: store.assets,
                    assetStore: assetStore
                )
                Button("恢复默认主题") {
                    Task {
                        do {
                            try await store.apply(themeID: LocalTheme.defaultTheme.id)
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }
                .accessibilityIdentifier("theme-restore-default")
            }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle(L10n.text("界面主题"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("新建", systemImage: "plus") { showNewTheme = true }
            }
        }
        .sheet(isPresented: $showNewTheme) {
            NavigationStack {
                ThemeEditorView(store: store, assetStore: assetStore)
            }
        }
        .sheet(item: $editingTheme) { theme in
            NavigationStack {
                ThemeEditorView(
                    store: store,
                    theme: theme,
                    assetStore: assetStore
                )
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
            if store.themes.isEmpty { try? await store.load() }
        }
    }
}

private struct ThemeRow: View {
    let theme: LocalTheme
    let isActive: Bool
    let assets: [UUID: ThemeAsset]
    let assetStore: ThemeAssetStore?

    var body: some View {
        HStack(spacing: 12) {
            ThemePreviewView(
                page: ThemeRendering.resolve(
                    theme: theme,
                    slot: .library,
                    overrides: [:],
                    assets: assets,
                    assetURLProvider: assetStore
                ),
                compact: true
            )
            .frame(width: 84, height: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(theme.isBuiltIn ? L10n.text("默认") : theme.name)
                    .font(.headline)
                Text(theme.isBuiltIn ? L10n.text("内置") : L10n.text("我的主题"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isActive {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.tint)
                    .accessibilityLabel("当前主题")
            }
        }
        .padding(.vertical, 4)
    }
}
