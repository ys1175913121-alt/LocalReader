import CoreGraphics
import Foundation
import ImageIO

enum DirectoryImageLoadingError: LocalizedError, Equatable {
    case invalidRelativePath
    case escapedAuthorizedRoot
    case invalidTargetSize
    case invalidImage

    var errorDescription: String? {
        switch self {
        case .invalidRelativePath:
            L10n.text("页面索引包含不安全的图片路径。")
        case .escapedAuthorizedRoot:
            L10n.text("图片路径超出了已授权的文件夹。")
        case .invalidTargetSize:
            L10n.text("无法确定页面的显示尺寸。")
        case .invalidImage:
            L10n.text("这张图片已损坏或不是受支持的图片格式。")
        }
    }
}

enum DirectoryPagePathResolver {
    static func resolve(rootURL: URL, page: PageRecord) throws -> URL {
        let locator = page.sourceLocator.isEmpty
            ? page.relativePath
            : page.sourceLocator
        let path = locator as NSString
        let components = path.pathComponents
        guard !locator.isEmpty,
              !path.isAbsolutePath,
              !components.isEmpty,
              components.allSatisfy({ component in
                  component != "." && component != ".." && component != "/"
              })
        else {
            throw DirectoryImageLoadingError.invalidRelativePath
        }

        let authorizedRoot = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = rootURL
            .appendingPathComponent(locator, isDirectory: false)
            .standardizedFileURL
            .resolvingSymlinksInPath()
        let rootComponents = authorizedRoot.pathComponents
        let candidateComponents = candidate.pathComponents
        guard candidateComponents.count > rootComponents.count,
              candidateComponents.starts(with: rootComponents)
        else {
            throw DirectoryImageLoadingError.escapedAuthorizedRoot
        }
        return candidate
    }
}

enum ImagePageSourceResolver {
    static func resolve(sourceURL: URL, page: PageRecord) throws -> URL {
        let values = try? sourceURL.resourceValues(
            forKeys: [.isRegularFileKey, .isDirectoryKey]
        )
        if values?.isRegularFile == true {
            let locator = page.sourceLocator.isEmpty
                ? page.relativePath
                : page.sourceLocator
            let path = locator as NSString
            guard !locator.isEmpty,
                  !path.isAbsolutePath,
                  path.pathComponents.count == 1,
                  locator == sourceURL.lastPathComponent
            else {
                throw DirectoryImageLoadingError.invalidRelativePath
            }
            return sourceURL.standardizedFileURL.resolvingSymlinksInPath()
        }
        return try DirectoryPagePathResolver.resolve(
            rootURL: sourceURL,
            page: page
        )
    }
}

struct ReaderPageImage: @unchecked Sendable {
    let cgImage: CGImage
}

enum ImagePageDecoder {
    static func decode(
        url: URL,
        targetPixelSize: CGSize
    ) throws -> ReaderPageImage {
        let sourceOptions = [
            kCGImageSourceShouldCache: false
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(
            url as CFURL,
            sourceOptions
        ), CGImageSourceGetCount(source) > 0 else {
            throw DirectoryImageLoadingError.invalidImage
        }
        return try thumbnail(source: source, targetPixelSize: targetPixelSize)
    }

    static func thumbnail(source: CGImageSource, targetPixelSize: CGSize) throws -> ReaderPageImage {
        let maximumPixelSize = max(targetPixelSize.width, targetPixelSize.height)
        guard maximumPixelSize.isFinite, maximumPixelSize > 0 else {
            throw DirectoryImageLoadingError.invalidTargetSize
        }

        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(ceil(maximumPixelSize))
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            thumbnailOptions
        ) else {
            throw DirectoryImageLoadingError.invalidImage
        }
        return ReaderPageImage(cgImage: image)
    }
}

protocol ImagePageLoading: Sendable {
    func loadPage(
        rootURL: URL,
        page: PageRecord,
        targetPixelSize: CGSize
    ) async throws -> ReaderPageImage
}

struct DirectoryImagePageLoader: ImagePageLoading, Sendable {
    let securityScope: SecurityScope

    init(securityScope: SecurityScope = .system) {
        self.securityScope = securityScope
    }

    func loadPage(
        rootURL: URL,
        page: PageRecord,
        targetPixelSize: CGSize
    ) async throws -> ReaderPageImage {
        try Task.checkCancellation()
        let maximumPixelSize = max(targetPixelSize.width, targetPixelSize.height)
        guard maximumPixelSize.isFinite, maximumPixelSize > 0 else {
            throw DirectoryImageLoadingError.invalidTargetSize
        }

        let scope = securityScope
        let loadingTask = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try scope.withAccess(to: rootURL) { authorizedRoot in
                try Task.checkCancellation()
                let imageURL = try ImagePageSourceResolver.resolve(
                    sourceURL: authorizedRoot,
                    page: page
                )
                try Task.checkCancellation()
                let image = try ImagePageDecoder.decode(
                    url: imageURL,
                    targetPixelSize: targetPixelSize
                )
                try Task.checkCancellation()
                return image
            }
        }

        return try await withTaskCancellationHandler {
            try await loadingTask.value
        } onCancel: {
            loadingTask.cancel()
        }
    }
}
