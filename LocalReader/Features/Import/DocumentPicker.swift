import SwiftUI
import UniformTypeIdentifiers
import UIKit

enum FolderPickerGuidance {
    static func shouldPresent(hasCompletedSelection: Bool) -> Bool {
        !hasCompletedSelection && !ProcessInfo.processInfo.isMacCatalystApp
    }
}

// Keep the original URLs (including the picker grants). A parent already
// covers every selected descendant, even when the child was selected first.
struct ImportSelection {
    let folders: [URL]
    let files: [URL]

    init(_ urls: [URL] = [], foldersOnly: Bool = false) {
        let folders = urls.filter { url in
            foldersOnly || url.hasDirectoryPath || SecurityScope.system.withAccess(to: url) {
                (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            }
        }
        let paths = Set(folders.map { $0.standardizedFileURL.path })
        var seen = Set<String>()
        let roots = urls.filter { url in
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else { return false }
            return !paths.contains { path.hasPrefix($0 + "/") }
        }
        self.folders = roots.filter { paths.contains($0.standardizedFileURL.path) }
        files = roots.filter { !paths.contains($0.standardizedFileURL.path) }
    }
}

struct DocumentPicker: UIViewControllerRepresentable {
    @Environment(\.isPrivateLibrary) private var isPrivate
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
        if !isPrivate, !ProcessInfo.processInfo.isMacCatalystApp, contentTypes == [.folder],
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
