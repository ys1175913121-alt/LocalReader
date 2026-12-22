import SwiftUI

struct ThemeEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: ThemeEditorModel
    @State private var showAssetPicker = false
    @State private var errorMessage: String?
    @State private var isSaving = false

    private let assetStore: ThemeAssetStore?

    init(
        store: ThemeStore,
        theme: LocalTheme? = nil,
        assetStore: ThemeAssetStore? = nil
    ) {
        self.assetStore = assetStore
        _model = State(
            initialValue: ThemeEditorModel(
                store: store,
                theme: theme,
                assetStore: assetStore
            )
        )
    }

    var body: some View {
        GeometryReader { geometry in
            Group {
                #if os(iOS)
                if UIDevice.current.userInterfaceIdiom == .pad,
                   geometry.size.width >= 800
                {
                    iPadLayout
                } else {
                    iPhoneLayout
                }
                #else
                iPhoneLayout
                #endif
            }
        }
        .navigationTitle(model.name.isEmpty ? L10n.text("主题编辑") : model.name)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") {
                    model.cancel()
                    dismiss()
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    save()
                }
                .disabled(isSaving || !model.hasChanges)
                .accessibilityIdentifier("theme-save")
            }
        }
        .alert("无法保存主题", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .sheet(isPresented: $showAssetPicker) {
            ThemeAssetPicker(isPresented: $showAssetPicker) { url in
                importAsset(url)
            }
            .presentationDetents([.medium])
        }
    }

    private var iPhoneLayout: some View {
        ScrollView {
            VStack(spacing: 16) {
                TextField("主题名称", text: $model.name)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("theme-name")
                ThemePreviewView(page: model.previewPage)
                    .frame(height: 220)
                ThemeParameterControls(
                    model: model,
                    onImport: { showAssetPicker = true }
                )
                .frame(minHeight: 560)
            }
            .padding()
        }
    }

    private var iPadLayout: some View {
        NavigationSplitView {
            List(ThemePageSlot.allCases, selection: Binding(
                get: { model.selectedSlot },
                set: { if let value = $0 { model.select(slot: value) } }
            )) { slot in
                Label(slot.displayName, systemImage: icon(for: slot))
                    .tag(slot)
            }
            .navigationTitle(L10n.text("页面"))
        } detail: {
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("主题名称", text: $model.name)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("theme-name")
                    ThemePreviewView(page: model.previewPage)
                        .frame(minWidth: 320, idealWidth: 440, maxWidth: 560)
                        .frame(maxHeight: 420)
                }
                ThemeParameterControls(
                    model: model,
                    onImport: { showAssetPicker = true }
                )
                .frame(minWidth: 360, idealWidth: 460)
            }
            .padding(24)
            .navigationTitle(model.selectedSlot.displayName)
        }
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            do {
                _ = try await model.save()
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }

    private func importAsset(_ url: URL) {
        let didStart = url.startAccessingSecurityScopedResource()
        defer {
            if didStart { url.stopAccessingSecurityScopedResource() }
        }
        do {
            _ = try model.importAsset(from: url)
            showAssetPicker = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func icon(for slot: ThemePageSlot) -> String {
        switch slot {
        case .launch: return "sparkles.rectangle.stack"
        case .library: return "books.vertical"
        case .settings: return "gearshape"
        }
    }
}
