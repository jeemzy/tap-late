import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

@MainActor final class CaptureInbox {
    struct Entry: Equatable {
        let url: URL
        let id: UUID
        let modified: Date
        let size: Int
        let capturedAt: Date?
        var sortKey: (Date, String) { (capturedAt ?? modified, url.lastPathComponent) }
    }

    private struct Observation {
        let file: Entry
        let since: Date
    }

    let documents: URL
    private let sharedFiles: URL
    private var observed: [URL: Observation] = [:]
    private var reported: [URL: Entry] = [:]
    private let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]

    init(documents: URL, storage: URL) throws {
        self.documents = documents.appendingPathComponent("Translate Inbox", isDirectory: true)
        sharedFiles = storage.appendingPathComponent("Shared Captures", isDirectory: true)
        for directory in [self.documents, sharedFiles] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    func ready(at now: Date = Date()) throws -> [Entry] {
        let pending = try entries(in: sharedFiles, namedByID: true)
        let candidates = try entries(in: documents, namedByID: false)
        let urls = Set(candidates.map(\.url))
        observed = observed.filter { urls.contains($0.key) }
        let existing = urls.union(pending.map(\.url))
        reported = reported.filter { existing.contains($0.key) }
        var stable: [Entry] = []
        for candidate in candidates {
            if let observation = observed[candidate.url], observation.file == candidate {
                if now.timeIntervalSince(observation.since) >= 0.5 { stable.append(candidate) }
            } else {
                observed[candidate.url] = Observation(file: candidate, since: now)
            }
        }
        let queued = stable + pending
        return queued.filter { reported[$0.url] != $0 }
            .sorted { $0.sortKey < $1.sortKey }
    }

    func receive(_ source: URL) throws {
        guard source.isFileURL, let type = UTType(filenameExtension: source.pathExtension),
              type.conforms(to: .image) else { throw ImageImportError.invalid }
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        if source.deletingLastPathComponent().standardizedFileURL == documents.standardizedFileURL { return }

        var coordinationError: NSError?
        var staged = Result<Void, any Error>.failure(ImageImportError.invalid)
        // The provider may revoke access after this callback. Stage the bytes while
        // access is held and preserve the provider's source file.
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
            staged = Result {
                let info = try url.resourceValues(forKeys: keys)
                guard info.isRegularFile == true, info.isSymbolicLink != true else { throw ImageImportError.invalid }
                guard let size = info.fileSize, size > 0 else { throw ImageImportError.invalid }
                guard size <= ImageImport.maximumBytes else { throw ImageImportError.tooLarge }
                let data = try Data(contentsOf: url)
                try ImageImport.validateComplete(data)
                let destination = sharedFiles.appendingPathComponent(UUID().uuidString).appendingPathExtension(source.pathExtension)
                try data.write(to: destination, options: [.atomic, .completeFileProtection])
            }
        }
        if let coordinationError { throw coordinationError }
        try staged.get()
    }

    func bytes(_ entry: Entry) throws -> Data {
        guard entry.size > 0 else { throw ImageImportError.invalid }
        guard entry.size <= ImageImport.maximumBytes else { throw ImageImportError.tooLarge }
        let data = try Data(contentsOf: entry.url)
        try ImageImport.validateComplete(data)
        return data
    }

    func stored(_ entry: Entry) throws {
        // With unique capture names there is one file per delivery. Guard also
        // against deleting a file being replaced while normalization was running.
        guard let current = try? information(entry.url, id: entry.id), current == entry else { return }
        try FileManager.default.removeItem(at: entry.url)
        observed.removeValue(forKey: entry.url)
        reported.removeValue(forKey: entry.url)
    }

    func report(_ entry: Entry) { reported[entry.url] = entry }
    func retry() { reported.removeAll() }
    func retry(filename: String) {
        reported = reported.filter { $0.key.lastPathComponent != filename || $0.key.deletingLastPathComponent().path != documents.path }
    }
    func isShortcutFile(_ entry: Entry) -> Bool { entry.url.deletingLastPathComponent().path == documents.path }
    func id(forFilename filename: String) -> UUID { Self.captureID(filename) }

    private func entries(in directory: URL, namedByID: Bool) throws -> [Entry] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
            .compactMap { url in
                guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) else { return nil }
                let name = url.lastPathComponent
                let id = namedByID ? UUID(uuidString: url.deletingPathExtension().lastPathComponent) : Self.captureID(name)
                guard let id else { return nil }
                return try? information(url, id: id)
            }
    }

    private func information(_ url: URL, id: UUID) throws -> Entry? {
        // Avoid reusing the enumeration URL's cached properties after an await.
        let fresh = URL(fileURLWithPath: url.path)
        let info = try fresh.resourceValues(forKeys: keys)
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let modified = info.contentModificationDate, let size = info.fileSize else { return nil }
        let timestamp = fresh.deletingLastPathComponent().path == documents.path
            ? CaptureLink.captureTime(for: fresh.lastPathComponent) : nil
        return Entry(url: fresh, id: id, modified: modified, size: size, capturedAt: timestamp)
    }

    private static func captureID(_ name: String) -> UUID {
        let hash = Array(SHA256.hash(data: Data(("shortcut:" + name.precomposedStringWithCanonicalMapping).utf8)).prefix(16))
        return UUID(uuid: (hash[0], hash[1], hash[2], hash[3], hash[4], hash[5], hash[6], hash[7],
                           hash[8], hash[9], hash[10], hash[11], hash[12], hash[13], hash[14], hash[15]))
    }
}
