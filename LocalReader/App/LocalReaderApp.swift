import SwiftUI
import UIKit

@main
struct LocalReaderApp: App {
    @State private var store: LibraryStore
    @State private var themeStore: ThemeStore
    private let sampleRepository: GRDBShelfRepository?
    private let importer: FileImportService
    private let directoryImporter: DirectoryImportService
    private let relocation: RelocationService
    private let readerPreparation: ReaderPreparationService
    private let imagePageLoader: UnifiedImagePageLoader
    private let shelfCoverLoader: ShelfCoverLoader
    private let themeAssetStore: ThemeAssetStore?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #if targetEnvironment(macCatalyst)
        // Limit automatic scanning to an app-owned location on macOS.
        let support = base.appendingPathComponent("LocalReader", isDirectory: true)
        let documents = support.appendingPathComponent("Books", isDirectory: true)
        #else
        let support = base
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #endif
        for directory in [support, documents] {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        #if DEBUG
        Self.prepareUITestFixture(documents: documents, support: support)
        #endif
        let database = try! AppDatabase.fileBacked(
            url: support.appendingPathComponent("library.sqlite")
        )
        let repository = GRDBShelfRepository(database: database)
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        sampleRepository = arguments.contains("-ui-testing") && !arguments.contains("-with-samples") ? nil : repository
        #else
        sampleRepository = repository
        #endif
        let themeRepository = GRDBThemeRepository(database: database)
        let bookmarkCoder = SystemBookmarkCoder()
        let securityScope = SecurityScope.system
        let importer = FileImportService(
            repository: repository,
            bookmarkCoder: bookmarkCoder,
            securityScope: securityScope
        )
        let directoryImporter = DirectoryImportService(
            repository: repository,
            bookmarkCoder: bookmarkCoder,
            securityScope: securityScope
        )
        let syncService = ManagedLibrarySyncService(
            rootURL: documents,
            scanner: ManagedLibraryScanner(),
            repository: repository,
            fileImportService: importer,
            directoryImportService: directoryImporter
        )
        let mutationService = ManagedLibraryMutationService(
            rootURL: documents,
            repository: repository,
            bookmarkCoder: bookmarkCoder
        )
        _store = State(
            initialValue: LibraryStore(
                repository: repository,
                syncService: syncService,
                mutationService: mutationService
            )
        )
        let themeAssetStore = try? ThemeAssetStore(
            rootURL: support.appendingPathComponent("ThemeAssets", isDirectory: true)
        )
        _themeStore = State(
            initialValue: ThemeStore(
                repository: themeRepository,
                assetStore: themeAssetStore
            )
        )
        self.importer = importer
        self.directoryImporter = directoryImporter
        relocation = RelocationService(
            repository: repository,
            bookmarkCoder: bookmarkCoder,
            securityScope: securityScope
        )
        readerPreparation = ReaderPreparationService(
            repository: repository,
            bookmarkCoder: bookmarkCoder
        )
        imagePageLoader = UnifiedImagePageLoader(securityScope: securityScope)
        shelfCoverLoader = ShelfCoverLoader(
            repository: repository,
            bookmarkCoder: bookmarkCoder,
            imagePageLoader: imagePageLoader,
            securityScope: securityScope
        )
        self.themeAssetStore = themeAssetStore
    }

    var body: some Scene {
        WindowGroup {
            AppLaunchTransitionView(themeStore: themeStore) {
                LibraryView(
                    store: store,
                    sampleRepository: sampleRepository,
                    importer: importer,
                    directoryImporter: directoryImporter,
                    relocation: relocation,
                    readerPreparation: readerPreparation,
                    imagePageLoader: imagePageLoader,
                    shelfCoverLoader: shelfCoverLoader,
                    themeStore: themeStore,
                    themeAssetStore: themeAssetStore
                )
            }
            .environment(\.locale, L10n.locale)
        }
    }

    #if DEBUG
    private static func prepareUITestFixture(documents: URL, support: URL) {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-ui-testing") else { return }
        if arguments.contains("-reset-reader-settings") {
            let defaults = UserDefaults.standard
            defaults.removeObject(forKey: "reader.pageMode")
            defaults.removeObject(forKey: "reader.scrollDirection")
            defaults.removeObject(forKey: "reader.autoPageTurnEnabled")
            defaults.removeObject(forKey: "reader.autoPageTurnInterval")
        }
        let resetsLibrary = arguments.contains("-reset-library")
        let seedsHierarchy = arguments.contains("-managed-hierarchy-fixture")
        let seedsImageReader = arguments.contains("-image-reader-fixture")
        let seedsPDFReader = arguments.contains("-pdf-reader-fixture")
        guard resetsLibrary || seedsHierarchy || seedsImageReader || seedsPDFReader else { return }

        let databaseURL = support.appendingPathComponent("library.sqlite")
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(
                at: URL(fileURLWithPath: databaseURL.path + suffix)
            )
        }
        let fixtureRoot = documents.appendingPathComponent("测试资料", isDirectory: true)
        try? FileManager.default.removeItem(at: fixtureRoot)
        let imageFixtureRoot = documents.appendingPathComponent("测试图片", isDirectory: true)
        try? FileManager.default.removeItem(at: imageFixtureRoot)
        let pdfFixtureURL = documents.appendingPathComponent("测试PDF.pdf", isDirectory: false)
        try? FileManager.default.removeItem(at: pdfFixtureURL)

        if seedsHierarchy {
            let fixtureURL = fixtureRoot
                .appendingPathComponent("第 1 章", isDirectory: true)
                .appendingPathComponent("示例.pdf", isDirectory: false)
            try? FileManager.default.createDirectory(
                at: fixtureURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? Data("%PDF-1.4\n%%EOF\n".utf8).write(to: fixtureURL, options: .atomic)
        }

        if seedsImageReader,
           let imageData = Data(
               base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
           ) {
            try? FileManager.default.createDirectory(
                at: imageFixtureRoot,
                withIntermediateDirectories: true
            )
            if arguments.contains("-nested-images") {
                for series in [10, 2, 20] {
                    for chapter in 1...(series == 20 ? 344 : 36) {
                        let folder = imageFixtureRoot.appendingPathComponent("作品\(series)/第\(chapter)话")
                        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        for page in 1...2 {
                            try? imageData.write(to: folder.appendingPathComponent("\(page).png"))
                        }
                    }
                }
            }
            for pageNumber in 1...3 {
                let pageURL = imageFixtureRoot.appendingPathComponent(
                    String(format: "%03d.png", pageNumber)
                )
                try? imageData.write(to: pageURL, options: .atomic)
            }
        }

        if seedsPDFReader {
            Self.writePDFFixture(to: pdfFixtureURL, pages: arguments.contains("-multi-page") ? 3 : 1)
        }
    }

    private static func writePDFFixture(to url: URL, pages: Int) {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        do {
            try renderer.writePDF(to: url) { context in
                for page in 1...pages {
                    context.beginPage()
                    let title = "本地阅读 PDF 测试"
                    let body = "第 \(page) 页"
                    (title as NSString).draw(
                        at: CGPoint(x: 72, y: 72),
                        withAttributes: [
                            .font: UIFont.boldSystemFont(ofSize: 24),
                            .foregroundColor: UIColor.black,
                        ]
                    )
                    (body as NSString).draw(
                        at: CGPoint(x: 72, y: 120),
                        withAttributes: [
                            .font: UIFont.systemFont(ofSize: 16),
                            .foregroundColor: UIColor.darkGray,
                        ]
                    )
                }
            }
        } catch {
            assertionFailure("无法生成 PDF UI 测试夹具: \(error)")
        }
    }
    #endif
}
