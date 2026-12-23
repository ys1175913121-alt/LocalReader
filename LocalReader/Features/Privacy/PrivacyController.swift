import SwiftUI
import UIKit

extension EnvironmentValues {
    @Entry var isPrivateLibrary = false
    @Entry var readerWindowID = UUID()
}

// Each library owns the complete dependency graph, including its ID lookups,
// search results, thumbnail cache and reading-progress writer.
@MainActor
final class ReaderLibrary: Identifiable {
    let id: UUID
    let store: LibraryStore
    let repository: GRDBShelfRepository
    let importer: FileImportService
    let directories: DirectoryImportService
    let relocation: RelocationService
    let reader: ReaderPreparationService
    let pages: UnifiedImagePageLoader
    let covers: ShelfCoverLoader

    init(id: UUID = UUID(), database: AppDatabase, managedRoot: URL?) {
        self.id = id
        let repository = GRDBShelfRepository(database: database)
        self.repository = repository
        let coder = SystemBookmarkCoder()
        let files = FileImportService(repository: repository, bookmarkCoder: coder)
        let directories = DirectoryImportService(repository: repository, bookmarkCoder: coder)
        self.importer = files
        self.directories = directories
        let sync = managedRoot.map {
            ManagedLibrarySyncService(rootURL: $0, scanner: ManagedLibraryScanner(), repository: repository,
                                      fileImportService: files, directoryImportService: directories)
        }
        let mutation = managedRoot.map {
            ManagedLibraryMutationService(rootURL: $0, repository: repository, bookmarkCoder: coder)
        }
        store = LibraryStore(repository: repository, syncService: sync, mutationService: mutation,
                             coalesceProgress: managedRoot == nil)
        relocation = RelocationService(repository: repository, bookmarkCoder: coder)
        reader = ReaderPreparationService(repository: repository, bookmarkCoder: coder)
        pages = UnifiedImagePageLoader(archiveCache: managedRoot == nil ? nil : ArchivePageCache.shared)
        covers = ShelfCoverLoader(repository: repository, bookmarkCoder: coder, imagePageLoader: pages)
    }
}

@Observable @MainActor
final class PrivacyController {
    private let vault: PrivateVault
    let publicRoot: URL
    private(set) var configured: Bool
    private(set) var busy = false
    private(set) var active: ReaderLibrary?
    private var owner: UUID?
    private var opening: UUID?
    private let now: () -> Date
    private(set) var retryAfter = Date.distantPast

    init(support: URL, publicRoot: URL, now: @escaping () -> Date = { .now }) {
        self.now = now
        let vault = PrivateVault(support: support)
        self.vault = vault
        self.publicRoot = publicRoot
        configured = vault.exists
        if configured, let state = try? vault.attempts().load() { retryAfter = state.deadline }
    }

    func library(for window: UUID) -> ReaderLibrary? {
        owner == window ? active : nil
    }

    func enter(window: UUID, password: String, confirmation: String?) async throws {
        guard !busy, active == nil else { throw PrivacyError.busy }
        let attempts = try configured ? vault.attempts() : nil
        var state = try attempts?.load() ?? PrivacyAttempts.State()
        retryAfter = max(retryAfter, state.deadline)
        guard now() >= retryAfter else { throw PrivacyError.invalidPassword }
        busy = true
        let id = UUID()
        opening = window
        defer {
            opening = nil
            configured = vault.exists
            busy = false
        }
        do {
            let database = try await Task.detached(priority: .userInitiated) { [vault] in
                try vault.open(password: password, confirmation: confirmation, id: id)
            }.value
            guard opening == window, !Task.isCancelled else {
                vault.close(id: id)
                throw CancellationError()
            }
            do { try attempts?.clear() } catch {
                vault.close(id: id)
                throw PrivacyError.unavailable
            }
            retryAfter = .distantPast
            owner = window
            active = ReaderLibrary(id: id, database: database, managedRoot: nil)
        } catch PrivacyError.invalidPassword {
            if state.failures < 5 { state.failures += 1 }
            if state.failures >= 5 { state.deadline = now().addingTimeInterval(30) }
            retryAfter = state.deadline
            try attempts?.save(state)
            throw PrivacyError.invalidPassword
        }
    }

    func lock(window: UUID) {
        if opening == window { opening = nil }
        guard let library = library(for: window) else { return }
        active = nil
        owner = nil
        busy = true
        Task {
            await library.store.flushReadingProgress()
            vault.close(id: library.id)
            busy = false
        }
    }

    func delete() throws {
        guard !busy, active == nil else { throw PrivacyError.busy }
        let attempts = try? vault.attempts()
        try vault.delete()
        try? attempts?.clear()
        configured = false
        retryAfter = .distantPast
    }
}

struct ReaderWindow: View {
    let standard: ReaderLibrary
    let privacy: PrivacyController
    let themeStore: ThemeStore
    let themeAssetStore: ThemeAssetStore?
    let useSamples: Bool
    @State private var windowID = UUID()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let unlocked = privacy.library(for: windowID)
        let library = unlocked ?? standard
        let isPrivate = unlocked != nil
        LibraryView(
            store: library.store,
            sampleRepository: !isPrivate && useSamples ? library.repository : nil,
            importer: library.importer,
            directoryImporter: library.directories,
            relocation: library.relocation,
            readerPreparation: library.reader,
            imagePageLoader: library.pages,
            shelfCoverLoader: library.covers,
            themeStore: isPrivate ? nil : themeStore,
            themeAssetStore: isPrivate ? nil : themeAssetStore
        )
        .id(library.id)
        .environment(privacy)
        .environment(\.readerWindowID, windowID)
        .environment(\.isPrivateLibrary, isPrivate)
        .privacySensitive(isPrivate)
        .background {
            if isPrivate { PrivacyCurtain { privacy.lock(window: windowID) } }
        }
        .onChange(of: phase) { _, value in
            if value == .background { privacy.lock(window: windowID) }
        }

    }
}

// Cover the entire UIKit window, including a presented reader, before the
// system captures the app-switcher thumbnail.
private struct PrivacyCurtain: UIViewRepresentable {
    let onDisconnect: () -> Void
    func makeUIView(context: Context) -> GuardView {
        let view = GuardView()
        view.onDisconnect = onDisconnect
        return view
    }
    func updateUIView(_ view: GuardView, context: Context) {}
    static func dismantleUIView(_ view: GuardView, coordinator: ()) { view.stop() }

    final class GuardView: UIView {
        var onDisconnect: (() -> Void)?
        private let shield = UIView()
        override func didMoveToWindow() {
            super.didMoveToWindow()
            stop()
            guard let scene = window?.windowScene else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(hide),
                name: UIScene.willDeactivateNotification, object: scene)
            NotificationCenter.default.addObserver(self, selector: #selector(reveal),
                name: UIScene.didActivateNotification, object: scene)
            NotificationCenter.default.addObserver(self, selector: #selector(disconnect),
                name: UIScene.didDisconnectNotification, object: scene)
        }
        @objc private func hide() {
            guard let window else { return }
            shield.frame = window.bounds
            shield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            shield.backgroundColor = .systemBackground
            window.addSubview(shield)
        }
        @objc private func disconnect() { onDisconnect?() }
        @objc private func reveal() { shield.removeFromSuperview() }
        func stop() {
            NotificationCenter.default.removeObserver(self)
            reveal()
        }
    }
}
