import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ThemeImageMetadata: Equatable, Sendable {
    let mimeType: String
    let pixelWidth: Int
    let pixelHeight: Int
    let byteCount: Int64
}

enum ThemeImageProcessorError: Error, Equatable {
    case unreadable
    case unsupportedFormat
    case animatedImageUnsupported
    case cannotCreateDerivative
}

struct ThemeImageProcessor: Sendable {
    private let supportedTypeIdentifiers: Set<String> = [
        UTType.jpeg.identifier,
        UTType.png.identifier,
        UTType.heic.identifier,
        UTType.webP.identifier
    ]

    func inspect(url: URL) throws -> ThemeImageMetadata {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source)
        else {
            if let declaredType = UTType(filenameExtension: url.pathExtension),
               supportedTypeIdentifiers.contains(declaredType.identifier)
            {
                throw ThemeImageProcessorError.unreadable
            }
            throw ThemeImageProcessorError.unsupportedFormat
        }
        let typeIdentifier = type as String
        guard supportedTypeIdentifiers.contains(typeIdentifier),
              let imageType = UTType(typeIdentifier),
              let properties = CGImageSourceCopyPropertiesAtIndex(
                  source,
                  0,
                  nil
              ) as? [CFString: Any]
        else {
            throw ThemeImageProcessorError.unsupportedFormat
        }
        guard CGImageSourceGetCount(source) <= 1,
              imageType != .gif
        else {
            throw ThemeImageProcessorError.animatedImageUnsupported
        }
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
            ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
            ?? 0
        guard width > 0, height > 0 else {
            throw ThemeImageProcessorError.unreadable
        }
        let byteCount = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            .flatMap(Int64.init)
            ?? 0
        return ThemeImageMetadata(
            mimeType: imageType.preferredMIMEType ?? "image/*",
            pixelWidth: width,
            pixelHeight: height,
            byteCount: byteCount
        )
    }

    func writeJPEGDerivative(
        from sourceURL: URL,
        to destinationURL: URL,
        maxPixelDimension: Int,
        quality: Double
    ) throws {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(
                  source,
                  0,
                  [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: maxPixelDimension
                  ] as CFDictionary
              ),
              let destination = CGImageDestinationCreateWithURL(
                  destinationURL as CFURL,
                  UTType.jpeg.identifier as CFString,
                  1,
                  nil
              )
        else {
            throw ThemeImageProcessorError.cannotCreateDerivative
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: min(max(quality, 0), 1)
        ]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ThemeImageProcessorError.cannotCreateDerivative
        }
    }
}
