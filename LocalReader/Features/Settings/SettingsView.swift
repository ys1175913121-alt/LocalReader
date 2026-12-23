import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper.appearance") private var appearance = PaperAppearance.paper
    @Bindable var themeStore: ThemeStore
    let assetStore: ThemeAssetStore?

    var body: some View {
        ThemedSurface(page: themeStore.resolvedPage(slot: .settings)) {
            List {
                Section("外观") {
                    Picker(selection: $appearance) {
                        ForEach(PaperAppearance.allCases, id: \.self) { style in
                            Text(style.title).tag(style)
                        }
                    } label: {
                        Label("显示模式", systemImage: "circle.lefthalf.filled")
                    }.accessibilityIdentifier("paper-mode")
                    NavigationLink {
                        LanguageSettingsView()
                    } label: {
                        LabeledContent {
                            Text(LanguageSettings.shared.selection.title)
                        } label: {
                            Label("语言", systemImage: "globe")
                        }
                    }
                    .accessibilityIdentifier("settings-language")
                    NavigationLink {
                        ThemeSettingsView(store: themeStore, assetStore: assetStore)
                    } label: {
                        Label("界面主题", systemImage: "paintpalette")
                    }
                    .accessibilityIdentifier("settings-theme")
                }
                Section {
                    NavigationLink {
                        PrivacySettingsView()
                    } label: {
                        Label("隐私空间", systemImage: "lock.rectangle.stack")
                    }.accessibilityIdentifier("settings-privacy")
                }
                Section("本地存储") {
                    LabeledContent("内容位置", value: L10n.text("本机文件"))
                    CacheSettingsRow()
                    Text(L10n.text("storage.summary"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("关于") {
                    NavigationLink {
                        ReaderInformation(title: "隐私政策", paragraphs: [
                            "policy.overview", "policy.library", "policy.archives", "policy.private", "policy.deletion", "policy.contact"
                        ])
                    } label: {
                        Label("隐私政策", systemImage: "hand.raised")
                    }.accessibilityIdentifier("settings-policy")
                    NavigationLink {
                        ReaderInformation(title: "技术支持", paragraphs: [
                            "support.files", "support.password", "support.report"
                        ])
                    } label: {
                        Label("技术支持", systemImage: "questionmark.circle")
                    }.accessibilityIdentifier("settings-support")
                    NavigationLink {
                        LicenseNotices()
                    } label: {
                        Label("开源许可", systemImage: "doc.text")
                    }.accessibilityIdentifier("settings-licenses")
                    LabeledContent("版本", value: AppMetadata.version)
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle(L10n.text("设置"))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
            }
        }
    }
}

private struct ReaderInformation: View {
    let title: String
    let paragraphs: [String]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(paragraphs, id: \.self) { key in
                    Text(L10n.text(key)).lineSpacing(4).accessibilityIdentifier(key)
                }
                Divider()
                if let address = URL(string: "mailto:" + AppMetadata.contact) {
                    Link(destination: address) {
                        Label(AppMetadata.contact, systemImage: "envelope")
                    }.accessibilityIdentifier("support-email")
                }
                LabeledContent("版本", value: AppMetadata.version).foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
            .frame(maxWidth: 620, alignment: .leading)
            .padding(24)
        }
        .navigationTitle(L10n.text(title))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LicenseNotices: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(AppMetadata.licenses, id: \.name) { license in
                    Text(license.name).font(.headline)
                    Text(verbatim: license.text).font(.callout).lineSpacing(3)
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: 620, alignment: .leading)
            .padding(24)
        }
        .navigationTitle(L10n.text("开源许可"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LanguageSettingsView: View {
    private let settings = LanguageSettings.shared

    var body: some View {
        List {
            Section {
                option(.system)
            } footer: {
                Text("使用设备的首选语言。如不支持，则使用英语。")
            }
            Section {
                ForEach(AppLanguage.allCases.filter { $0 != .system }) { language in
                    option(language)
                }
            }
        }
        .navigationTitle(L10n.text("语言"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func option(_ language: AppLanguage) -> some View {
        let selected = settings.selection == language
        return Button {
            settings.selection = language
        } label: {
            HStack {
                Text(language.title).foregroundStyle(.primary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint)
                }
            }
            .frame(minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("language-" + language.rawValue)
    }
}


private struct CacheSettingsRow: View {
    @State private var size: Int64?
    @State private var confirming = false
    @State private var clearing = false
    @State private var failed = false

    var body: some View {
        Button {
            confirming = true
        } label: {
            HStack {
                Label("清理漫画缓存", systemImage: "trash")
                Spacer()
                if let size, !clearing {
                    Text(size.formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                } else { ProgressView() }
            }
        }
        .accessibilityIdentifier("settings-clear-cache")
        .disabled(clearing || (size ?? 0) == 0)
        .task { size = await ArchivePageCache.shared.usage() }
        .confirmationDialog("清理漫画缓存", isPresented: $confirming, titleVisibility: .visible) {
            Button("清理漫画缓存", role: .destructive) {
                clearing = true
                Task {
                    do { try await ArchivePageCache.shared.removeAll() }
                    catch { failed = true }
                    size = await ArchivePageCache.shared.usage()
                    clearing = false
                }
            }
        } message: {
            Text("仅删除已缓存的漫画页面，保留原文件、书架和阅读进度。")
        }
        .alert("操作失败", isPresented: $failed) { Button("好") {} }
    }
}
