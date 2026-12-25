import QuickLook
import SwiftUI

struct QuickLookReaderView: View {
    let session: ReaderSession
    let onClose: () -> Void
    let onReturnHome: (() -> Void)?

    var body: some View {
        NavigationStack {
            QuickLookDocumentController(
                url: session.sourceURL,
                title: session.item.displayName
            )
            .ignoresSafeArea(.container, edges: .bottom)
            .navigationTitle(session.item.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onClose) {
                        Label(L10n.text("返回"), systemImage: "chevron.backward")
                    }
                    .accessibilityLabel(L10n.text("关闭阅读器"))
                    .accessibilityIdentifier("关闭阅读器")
                    .keyboardShortcut(.escape, modifiers: [])
                }
                if let onReturnHome {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: onReturnHome) {
                            Image(systemName: "house")
                        }
                        .accessibilityLabel(L10n.text("回到书桌"))
                        .accessibilityIdentifier("return-home")
                    }
                }
            }
        }
        .accessibilityIdentifier("quicklook-reader")
    }
}

private struct QuickLookDocumentController: UIViewControllerRepresentable {
    let url: URL
    let title: String

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url, title: title)
    }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        controller.currentPreviewItemIndex = 0
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        if context.coordinator.update(url: url, title: title) {
            controller.reloadData()
        }
    }

    static func dismantleUIViewController(_ controller: QLPreviewController, coordinator: Coordinator) {
        coordinator.releaseAccess()
    }

    final class PreviewItem: NSObject, QLPreviewItem {
        let previewItemURL: URL?
        let previewItemTitle: String?

        init(url: URL, title: String) {
            self.previewItemURL = url
            self.previewItemTitle = title
        }
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        private var url: URL
        private var title: String
        private var item: PreviewItem
        private var hasSecurityAccess = false

        init(url: URL, title: String) {
            self.url = url
            self.title = title
            self.item = PreviewItem(url: url, title: title)
            super.init()
            hasSecurityAccess = url.startAccessingSecurityScopedResource()
        }

        deinit {
            releaseAccess()
        }

        func update(url: URL, title: String) -> Bool {
            guard self.url != url || self.title != title else { return false }
            if self.url != url {
                releaseAccess()
                self.url = url
                hasSecurityAccess = url.startAccessingSecurityScopedResource()
            }
            self.title = title
            self.item = PreviewItem(url: url, title: title)
            return true
        }

        func releaseAccess() {
            guard hasSecurityAccess else { return }
            hasSecurityAccess = false
            url.stopAccessingSecurityScopedResource()
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            1
        }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            item
        }
    }
}
