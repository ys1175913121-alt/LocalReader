import SwiftUI

struct ThemeParameterControls: View {
    @Bindable var model: ThemeEditorModel
    let onImport: () -> Void

    var body: some View {
        Form {
            Section("页面") {
                Picker("编辑页面", selection: Binding(
                    get: { model.selectedSlot },
                    set: { model.select(slot: $0) }
                )) {
                    ForEach(ThemePageSlot.allCases) { slot in
                        Text(slot.displayName).tag(slot)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("启用背景", isOn: binding(
                    get: { model.currentPage.isEnabled },
                    set: { value in model.updateCurrentPage { $0.isEnabled = value } }
                ))
            }

            Section("背景") {
                Picker("类型", selection: binding(
                    get: { model.currentPage.backgroundKind },
                    set: { value in model.updateCurrentPage { $0.backgroundKind = value } }
                )) {
                    Text("纯色").tag(ThemeBackgroundKind.solid)
                    Text("渐变").tag(ThemeBackgroundKind.gradient)
                    Text("纹理").tag(ThemeBackgroundKind.texture)
                    Text("图片").tag(ThemeBackgroundKind.image)
                }
                Picker("图片显示", selection: binding(
                    get: { model.currentPage.cropMode },
                    set: { value in model.updateCurrentPage { $0.cropMode = value } }
                )) {
                    Text("填充").tag(ThemeCropMode.fill)
                    Text("适应").tag(ThemeCropMode.fit)
                    Text("原始").tag(ThemeCropMode.original)
                }
                Button("导入照片或文件", action: onImport)
                    .accessibilityIdentifier("theme-import-asset")
            }

            Section("可读性") {
                slider(L10n.text("遮罩"), value: binding(
                    get: { model.currentPage.overlayOpacity },
                    set: { value in model.updateCurrentPage { $0.overlayOpacity = value } }
                ), range: 0...1)
                slider(L10n.text("亮度"), value: binding(
                    get: { model.currentPage.brightness },
                    set: { value in model.updateCurrentPage { $0.brightness = value } }
                ), range: -1...1)
                slider(L10n.text("模糊"), value: binding(
                    get: { model.currentPage.blurRadius },
                    set: { value in model.updateCurrentPage { $0.blurRadius = value } }
                ), range: 0...24)
                slider(L10n.text("背景透明度"), value: binding(
                    get: { model.currentPage.backgroundOpacity },
                    set: { value in model.updateCurrentPage { $0.backgroundOpacity = value } }
                ), range: 0...1)
                slider(L10n.text("内容卡片透明度"), value: binding(
                    get: { model.currentPage.cardOpacity },
                    set: { value in model.updateCurrentPage { $0.cardOpacity = value } }
                ), range: 0...1)
                Toggle("使用系统材质卡片", isOn: binding(
                    get: { model.currentPage.usesMaterialCards },
                    set: { value in model.updateCurrentPage { $0.usesMaterialCards = value } }
                ))
            }
        }
        .formStyle(.grouped)
    }

    private func slider(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(value.wrappedValue, format: .number.precision(.fractionLength(2)))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: range)
        }
    }

    private func binding<Value>(
        get: @escaping () -> Value,
        set: @escaping (Value) -> Void
    ) -> Binding<Value> {
        Binding(get: get, set: set)
    }
}
