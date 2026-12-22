import Foundation
import ZIPFoundation

enum ArchiveFixtureFactory {
    static func makeCBZ(entries: [(String, Data)]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        let archiveURL = root.appendingPathComponent("fixture.cbz")
        let archive = try Archive(url: archiveURL, accessMode: .create)
        for (path, data) in entries {
            try archive.addEntry(
                with: path,
                type: .file,
                uncompressedSize: Int64(data.count),
                compressionMethod: .deflate,
                provider: { position, size in
                    let lower = Int(position)
                    let upper = min(lower + size, data.count)
                    return data.subdata(in: lower..<upper)
                }
            )
        }
        return archiveURL
    }
}
