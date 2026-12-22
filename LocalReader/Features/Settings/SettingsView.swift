import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var themeStore: ThemeStore
    let assetStore: ThemeAssetStore?

    var body: some View {
        ThemedSurface(page: themeStore.resolvedPage(slot: .settings)) {
            List {
                Section("外观") {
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
                    Text("文件和主题图片只保存在本设备，不会上传到云端。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
