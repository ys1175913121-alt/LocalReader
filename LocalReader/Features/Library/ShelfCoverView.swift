import SwiftUI

struct ShelfCoverPresentation: Equatable {
    let symbolName: String
    let formatLabel: String
}

enum ShelfCoverPlaceholder {
    static func presentation(
        sourceKind: SourceKind,
        format: FileFormat
    ) -> ShelfCoverPresentation {
        if sourceKind == .imageDirectory {
            return ShelfCoverPresentation(
                symbolName: "photo.on.rectangle.angled",
                formatLabel: L10n.text("图片")
            )
        }
        if sourceKind == .archive {
            return ShelfCoverPresentation(
                symbolName: "archivebox",
                formatLabel: format.rawValue.uppercased()
            )
        }
        if format == .pdf {
            return ShelfCoverPresentation(
                symbolName: "doc.richtext",
                formatLabel: "PDF"
            )
        }
        if format.isWordDocument {
            return ShelfCoverPresentation(
                symbolName: "doc.text",
                formatLabel: format.rawValue.uppercased()
            )
        }
        if format.isImage {
            return ShelfCoverPresentation(
                symbolName: "photo",
                formatLabel: format.rawValue.uppercased()
            )
        }
        return ShelfCoverPresentation(
            symbolName: "doc",
            formatLabel: format == .unknown ? L10n.text("文件") : format.rawValue.uppercased()
        )
    }
}

struct ShelfCoverView: View {
    let item: ShelfItem
    let loader: any ShelfCoverLoading

    @Environment(\.displayScale) private var displayScale
    @State private var cover: ShelfCoverImage?

    var body: some View {
        GeometryReader { proxy in
            let request = Request(
                id: item.id, fingerprint: item.coverRevision ?? item.fileFingerprint,
                width: max(Int((proxy.size.width * displayScale).rounded(.up)), 1),
                height: max(Int((proxy.size.height * displayScale).rounded(.up)), 1)
            )
            ZStack {
                if let cover {
                    Image(
                        decorative: cover.cgImage,
                        scale: 1,
                        orientation: .up
                    )
                    .resizable()
                    .scaledToFill()
                } else {
                    placeholder
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.09), lineWidth: 0.6)
            }
            .shadow(color: .black.opacity(0.12), radius: 5, y: 3)
            .task(id: request) {
                cover = nil
                do {
                    let loadedCover = try await loader.loadCover(
                        itemID: item.id,
                        targetPixelSize: CGSize(
                            width: request.width,
                            height: request.height
                        )
                    )
                    try Task.checkCancellation()
                    cover = loadedCover
                } catch is CancellationError {
                } catch {
                    cover = nil
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        let presentation = ShelfCoverPlaceholder.presentation(
            sourceKind: item.sourceKind,
            format: item.format
        )
        let color = item.format == .pdf ? "#A95640" : "#365871"
        return ZStack {
            Color(hex: color)
            VStack(spacing: 6) {
                Image(systemName: presentation.symbolName)
                    .font(.title2)
                Text(presentation.formatLabel)
                    .font(.caption2.bold())
            }
            .foregroundStyle(.white)
        }
    }

    private struct Request: Hashable {
        let id: UUID
        let fingerprint: String
        let width: Int
        let height: Int
    }
}
