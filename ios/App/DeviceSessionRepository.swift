import Foundation
import SwiftData
import TapLateCore

@Model final class SavedSession {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var payload: Data

    init(session: ScreenshotSession, payload: Data) {
        id = session.id
        createdAt = session.createdAt
        self.payload = payload
    }
}

@Model final class ReceivedCapture {
    @Attribute(.unique) var id: UUID

    init(id: UUID) { self.id = id }
}

@MainActor final class DeviceSessionRepository: SessionRepository {
    private let container: ModelContainer
    private let context: ModelContext
    let directory: URL

    init(directory: URL? = nil) throws {
        let base = directory ?? URL.applicationSupportDirectory.appendingPathComponent("TapLate", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        var excluded = base
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        self.directory = base
        let schema = Schema([SavedSession.self, ReceivedCapture.self])
        let configuration = ModelConfiguration(schema: schema, url: base.appendingPathComponent("Sessions.store"), cloudKitDatabase: .none)
        container = try ModelContainer(for: schema, configurations: [configuration])
        context = ModelContext(container)
        context.autosaveEnabled = false
    }

    func load() throws -> [ScreenshotSession] {
        let rows = try context.fetch(FetchDescriptor<SavedSession>(sortBy: [SortDescriptor(\.createdAt)]))
        return try rows.map { try JSONDecoder().decode(ScreenshotSession.self, from: $0.payload) }
    }

    func insert(_ session: ScreenshotSession, image: Data) throws {
        try insert(session, image: image, delivery: false)
    }

    func insertDelivery(_ session: ScreenshotSession, image: Data) throws {
        try insert(session, image: image, delivery: true)
    }

    func insertStitch(_ session: ScreenshotSession, page: CapturedPage) throws {
        let payload = try JSONEncoder().encode(session)
        let destination = stitchDirectory(session.id)
        try FileManager.default.moveItem(at: page.directory, to: destination)
        do {
            context.insert(SavedSession(session: session, payload: payload))
            try context.save()
        } catch {
            context.rollback()
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    func tileURLs(_ id: UUID, count: Int) -> [URL] {
        let folder = stitchDirectory(id)
        return (0..<count).map { folder.appendingPathComponent("\($0).png") }
    }

    func thumbnailURL(_ session: ScreenshotSession) -> URL {
        session.tileHeights == nil ? imageURL(session.id) : stitchDirectory(session.id).appendingPathComponent("0.png")
    }

    private func stitchDirectory(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("stitch")
    }

    func hasReceivedCapture(_ id: UUID) throws -> Bool {
        try context.fetchCount(FetchDescriptor<ReceivedCapture>(predicate: #Predicate { $0.id == id })) > 0
    }

    private func insert(_ session: ScreenshotSession, image: Data, delivery: Bool) throws {
        let payload = try JSONEncoder().encode(session)
        let url = imageURL(session.id)
        try image.write(to: url, options: [.atomic, .completeFileProtection])
        do {
            context.insert(SavedSession(session: session, payload: payload))
            if delivery { context.insert(ReceivedCapture(id: session.id)) }
            try context.save()
        } catch {
            context.rollback()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    func remove(_ ids: Set<UUID>, retaining survivor: ScreenshotSession?) throws {
        do {
            let rows = try context.fetch(FetchDescriptor<SavedSession>())
            for row in rows {
                if ids.contains(row.id) { context.delete(row) }
                else if let survivor, row.id == survivor.id { row.payload = try JSONEncoder().encode(survivor) }
            }
            try context.save()
        } catch { context.rollback(); throw error }
    }

    // Metadata commits first. A restart can finish unlinking images after an interruption.
    func cleanOrphanImages(keeping ids: Set<UUID>) throws {
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        where ["png", "stitch"].contains(file.pathExtension) {
            if let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), !ids.contains(id) {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    func imageURL(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("png")
    }

    func update(_ session: ScreenshotSession) throws {
        let id = session.id
        let descriptor = FetchDescriptor<SavedSession>(predicate: #Predicate { $0.id == id })
        guard let saved = try context.fetch(descriptor).first else { throw CocoaError(.fileNoSuchFile) }
        let payload = try JSONEncoder().encode(session)
        saved.payload = payload
        do { try context.save() } catch { context.rollback(); throw error }
    }
}
