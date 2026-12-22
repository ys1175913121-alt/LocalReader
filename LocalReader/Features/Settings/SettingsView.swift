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
                        ThemeSettingsView(store: themeStore, assetStore: assetStore)
                    } label: {
                        Label("界面主题", systemImage: "paintpalette")
                    }
                    .accessibilityIdentifier("settings-theme")
                }
                Section("本地存储") {
                    LabeledContent("内容位置", value: "本机文件")
                    Text("文件和主题图片只保存在本设备，不会上传到云端。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("设置")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
            }
        }
    }
}
