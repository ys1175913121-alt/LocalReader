import SwiftUI
import UniformTypeIdentifiers
import UIKit

enum FolderPickerGuidance {
    static func shouldPresent(hasCompletedSelection _: Bool) -> Bool {
        !ProcessInfo.processInfo.isMacCatalystApp
    }

    static func shouldPersistAcknowledgement(for urls: [URL]) -> Bool {
        !urls.isEmpty
    }
}

struct DocumentPicker: UIViewControllerRepresentable {
    let contentTypes: [UTType]
    let allowsMultipleSelection: Bool
    let onPick: ([URL]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(
            forOpeningContentTypes: contentTypes,
            asCopy: false
        )
        if !ProcessInfo.processInfo.isMacCatalystApp, contentTypes.contains(.folder),
           let documentsURL = FileManager.default.urls(
               for: .documentDirectory,
               in: .userDomainMask
           ).first
        {
            controller.directoryURL = documentsURL
        }
        controller.allowsMultipleSelection = allowsMultipleSelection
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(
        _ controller: UIDocumentPickerViewController,
        context: Context
    ) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentPicker

        init(parent: DocumentPicker) {
            self.parent = parent
        }

        func documentPicker(
            _ controller: UIDocumentPickerViewController,
            didPickDocumentsAt urls: [URL]
        ) {
            parent.onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}
