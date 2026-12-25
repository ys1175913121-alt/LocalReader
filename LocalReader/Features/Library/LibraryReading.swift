import SwiftUI
import UniformTypeIdentifiers

extension LibraryView {
    func sevenZipPage(_ input: SevenZipSelection) -> SevenZipChooser {
        let callback: (() -> Void)? = hasBooks ? { returnHome() } : nil
        return SevenZipChooser(selection: input, store: store, isPrivate: isPrivate, allowed: { allowed($0) },
                               home: callback, importFiles: { selection in
            router.cover = nil
            startImport(selection)
        })
    }

    var libraryPages: some View {
        pickerPages
        .fullScreenCover(item: $router.cover) { destination in
            switch destination.value {
            case .archive(let source):
                sevenZipPage(source)
            case .reader(let session):
                if session.content.isQuickLook {
                    QuickLookReaderView(
                        session: session,
                        onClose: { router.cover = nil },
                        onReturnHome: hasBooks ? {
                            router.cover = nil
                            returnHome()
                        } : nil
                    )
                    .interactiveDismissDisabled()
                } else {
                    ReaderView(
                        session: session,
                        loader: imagePageLoader,
                        onProgress: { progress in
                            if !session.isTemporary {
                                deskSelection = session.id
                                store.recordReading(itemID: session.id, progress: progress)
                            }
                        },
                        onClose: { store.commitProgress(); router.cover = nil },
                        onReturnHome: hasBooks ? {
                            store.commitProgress()
                            router.cover = nil
                            returnHome()
                        } : nil
                    )
                    .interactiveDismissDisabled()
                }
            }
        }
        .overlay {
            if importTask != nil || isPreparingReader {
                ZStack {
                    Color.black.opacity(0.12)
                        .ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(isPreparingReader ? L10n.text("正在打开阅读器") : L10n.text("正在按目录整理书籍"))
                            .font(.headline)
                        Button("取消", role: .cancel) {
                            if isPreparingReader {
                                readerPreparationTask?.cancel()
                            } else {
                                importTask?.cancel()
                            }
                        }
                    }
                    .padding(20)
                    .background(
                        .regularMaterial,
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                }
            }
        }
        .overlay(alignment: .top) {
            if let categoryNotice {
                Label(categoryNotice, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.bold()).padding(.horizontal, 18).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule()).padding(.top, 12)
                    .allowsHitTesting(false)
                    .task(id: categoryNotice) {
                        do { try await Task.sleep(for: .seconds(2)) } catch { return }
                        self.categoryNotice = nil
                    }
            }
        }
    }

    func startReader(item: ShelfItem) {
        if item.status == .unavailable {
            relocate(item)
            return
        }
        if let link = item.archiveLink {
            do {
                let source = try link.resolve()
                guard allowed(source.grants + [source.first]) else { return }
                deskSelection = item.id
                router.open(.archive(SevenZipSelection(sets: [source], savedItem: item)))
            } catch { relocate(item) }
            return
        }
        prepareReader {
            await store.flushReadingProgress()
            return try await readerPreparation.prepare(itemID: item.id)
        }
    }

    func prepareReader(_ prepare: @escaping @MainActor () async throws -> ReaderSession) {
        readerPreparationTask?.cancel()
        let requestID = UUID()
        readerPreparationRequestID = requestID
        isPreparingReader = true
        readerPreparationTask = Task { @MainActor in
            defer {
                if readerPreparationRequestID == requestID {
                    isPreparingReader = false
                    readerPreparationTask = nil
                    readerPreparationRequestID = nil
                }
            }
            do {
                let session = try await prepare()
                try Task.checkCancellation()
                guard readerPreparationRequestID == requestID else { return }
                router.open(.reader(session))
            } catch is CancellationError {
            } catch {
                guard readerPreparationRequestID == requestID else { return }
                store.report(error)
            }
        }
    }
}
