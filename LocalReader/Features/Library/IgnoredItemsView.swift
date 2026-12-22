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
                        "没有已忽略项目",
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
                            .accessibilityLabel("恢复 \(item.displayName)")

                            Menu {
                                Button(
                                    "清除记录",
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
            .navigationTitle("已忽略项目")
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
