import Foundation
import ZIPFoundation

struct BookText: Equatable, Sendable {
    struct Chapter: Equatable, Sendable {
        let title: String
        let body: String
    }
    let chapters: [Chapter]
    static let byteLimit = 24 * 1024 * 1024

    enum Failure: LocalizedError {
        case tooLarge, invalidText, invalidEPUB, noText
        var errorDescription: String? {
            switch self {
            case .tooLarge: L10n.text("正文过大，暂时只支持展开后 24 MB 以内的文字书。")
            case .invalidText: L10n.text("无法识别文字编码，请尝试另存为 UTF-8。")
            case .invalidEPUB: L10n.text("无法读取 EPUB 的目录或正文。请检查文件是否完整、未加密且包含有效的文字章节。")
            case .noText: L10n.text("没有找到可阅读的文字。纯图片 EPUB 暂不支持。")
            }
        }
    }

    static func load(_ url: URL, format: FileFormat) throws -> BookText {
        try Task.checkCancellation()
        if format == .epub { return try epub(url) }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: byteLimit + 1) ?? Data()
        guard data.count <= byteLimit else { throw Failure.tooLarge }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let utf16 = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
        guard let decoded = String(data: data, encoding: utf16 ? .utf16 : .utf8) ?? String(data: data, encoding: gb)
        else { throw Failure.invalidText }
        let source = decoded.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}"))
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var chapters = [Chapter]()
        var title = url.deletingPathExtension().lastPathComponent
        var lines: [String] = []
        func finish() {
            let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty { chapters.append(Chapter(title: title, body: body)) }
            lines.removeAll(keepingCapacity: true)
        }
        for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
            try Task.checkCancellation()
            let value = String(line)
            if format == .markdown {
                let level = line.prefix(while: { $0 == "#" }).count
                if (1...6).contains(level), line.dropFirst(level).first == " " {
                    finish()
                    title = String(line.dropFirst(level + 1))
                    lines.append(title)
                    continue
                }
                if let parsed = try? AttributedString(markdown: value,
                        options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                    lines.append(String(parsed.characters))
                    continue
                }
            }
            lines.append(value)
        }
        finish()
        guard !chapters.isEmpty else { throw Failure.noText }
        return BookText(chapters: chapters)
    }

    private static func epub(_ url: URL) throws -> BookText {
        let archive: Archive
        do { archive = try Archive(url: url, accessMode: .read) }
        catch { throw Failure.invalidEPUB }
        var entries = [String: Entry]()
        for (i, entry) in archive.enumerated() {
            try Task.checkCancellation()
            guard i < 50_000 else { throw Failure.tooLarge }
            if entry.type == .directory { continue }
            guard entry.type == .file, let path = try? ArchivePath(entry.path),
                  entries.updateValue(entry, forKey: path.value) == nil else { throw Failure.invalidEPUB }
        }
        var remaining = byteLimit
        func parse(_ name: String) throws -> PublicationXML {
            guard let entry = entries[name] else { throw Failure.invalidEPUB }
            guard entry.uncompressedSize <= remaining else { throw Failure.tooLarge }
            var data = Data()
            let crc = try archive.extract(entry) { chunk in
                try Task.checkCancellation()
                guard chunk.count <= remaining else { throw Failure.tooLarge }
                remaining -= chunk.count
                data.append(chunk)
            }
            guard crc == entry.checksum else { throw Failure.invalidEPUB }
            return try PublicationXML.read(data)
        }
        let container = try parse("META-INF/container.xml")
        guard let opf = container.package, let path = try? ArchivePath(opf) else { throw Failure.invalidEPUB }
        let package = try parse(path.value)
        var chapters: [Chapter] = []
        var seen = Set<String>()
        for id in package.spine {
            try Task.checkCancellation()
            guard let href = package.items[id] else { throw Failure.invalidEPUB }
            let parts = href.split(separator: "#", maxSplits: 1)
            guard let raw = parts.first?.removingPercentEncoding, !raw.contains(":"),
                  !raw.hasPrefix("/"), !raw.contains("\\") else { throw Failure.invalidEPUB }
            var components = path.value.split(separator: "/").dropLast().map(String.init)
            for component in raw.split(separator: "/") {
                if component == "." { continue }
                if component == ".." {
                    guard !components.isEmpty else { throw Failure.invalidEPUB }
                    components.removeLast()
                } else { components.append(String(component)) }
            }
            let name = components.joined(separator: "/")
            guard seen.insert(name).inserted else { continue }
            let section = try parse(name)
            let body = section.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty {
                let title = section.heading.trimmingCharacters(in: .whitespacesAndNewlines)
                chapters.append(Chapter(title: title.isEmpty ? L10n.text("第 %@ 节", String(chapters.count + 1)) : title, body: body))
            }
        }
        guard !chapters.isEmpty else { throw Failure.noText }
        return BookText(chapters: chapters)
    }
}

// Read local XHTML text in spine order. Never load external resources or execute web content.
private final class PublicationXML: NSObject, XMLParserDelegate {
    var package: String?
    var items = [String: String]()
    var spine = [String]()
    var text = ""
    var heading = ""
    private var insideBody = false
    private var hiddenDepth = 0
    private var readingHeading = false

    static func read(_ data: Data) throws -> PublicationXML {
        guard let xml = String(data: data, encoding: .utf8), !xml.contains("<!ENTITY") else {
            throw BookText.Failure.invalidEPUB
        }
        let parser = XMLParser(data: Data(xml.replacingOccurrences(of: "&nbsp;", with: "&#160;").utf8))
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        let document = PublicationXML()
        parser.delegate = document
        let ok = parser.parse()
        try Task.checkCancellation()
        guard ok else { throw BookText.Failure.invalidEPUB }
        return document
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes attrs: [String: String]) {
        if Task.isCancelled { parser.abortParsing(); return }
        if hiddenDepth > 0 { hiddenDepth += 1; return }
        switch name.lowercased() {
        case "rootfile": if package == nil { package = attrs["full-path"] }
        case "item": if let id = attrs["id"] { items[id] = attrs["href"] }
        case "itemref": if let ref = attrs["idref"], attrs["linear"] != "no" { spine.append(ref) }
        case "body": insideBody = true
        case "script", "style", "rt", "svg": hiddenDepth = 1
        case "br", "hr": if insideBody { text.append("\n") }
        case "h1", "h2", "h3": readingHeading = insideBody && heading.isEmpty
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard insideBody, hiddenDepth == 0 else { return }
        text.append(string)
        if readingHeading { heading.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if hiddenDepth > 0 { hiddenDepth -= 1; return }
        guard insideBody else { return }
        switch name.lowercased() {
        case "body": insideBody = false
        case "h1", "h2", "h3": readingHeading = false; text.append("\n\n")
        case "p", "div", "li", "blockquote", "section", "h4", "h5", "h6":
            if !text.hasSuffix("\n") { text.append("\n") }
        default: break
        }
    }
}
