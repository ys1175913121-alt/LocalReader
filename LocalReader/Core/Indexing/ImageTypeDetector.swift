import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageTypeDetector {
    static func detect(url: URL) -> FileFormat? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source) as String?,
              let type = UTType(identifier)
        else {
            return nil
        }

        return map(type: type)
    }

    static func map(type: UTType) -> FileFormat? {
        if type.conforms(to: .jpeg) { return .jpeg }
        if type.conforms(to: .png) { return .png }
        if type.conforms(to: .gif) { return .gif }
        if type.conforms(to: .tiff) { return .tiff }
        if type.conforms(to: .bmp) { return .bmp }
        if type.conforms(to: .heic) || type.conforms(to: .heif) {
            return .heif
        }
        if type.identifier == "org.webmproject.webp" { return .webp }
        if type.identifier == "public.avif" || type.identifier == "org.aomedia.avif" {
            return .avif
        }
        return nil
    }
}
