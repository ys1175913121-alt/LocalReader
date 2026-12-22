import SwiftUI

struct IgnoredItemsView: View {
    let items: [ManagedSourcePreference]
    let onRestore: (String) -> Void
    let onClear: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    ContentUnavailableView(
                        L10n.text("没有已忽略项目"),
                        systemImage: "eye.slash"
                    )
                } else {
                    List(items) { item in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.displayName)
                                Text(item.relativePath)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 8)
                            Button {
                                onRestore(item.relativePath)
                            } label: {
                                Image(systemName: "arrow.uturn.backward")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(L10n.text("恢复 %@", item.displayName))

                            Menu {
                                Button(
                                    L10n.text("清除记录"),
                                    systemImage: "trash",
                                    role: .destructive
                                ) {
                                    onClear(item.relativePath)
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .accessibilityLabel("更多操作")
                        }
                    }
                }
            }
            .navigationTitle(L10n.text("已忽略项目"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
    }
}
