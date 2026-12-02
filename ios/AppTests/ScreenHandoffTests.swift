import Foundation
import SwiftData
import Testing
import UIKit
import TapLateCore
@testable import TapLate

@MainActor struct ScreenHandoffTests {
    @Test func waitsForCompletedCopyAndKeepsReceiptAfterRestart() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("storage")
        let inbox = try CaptureInbox(documents: root, storage: storage)
        let now = Date()
        let first = inbox.documents.appendingPathComponent("capture-1.png")
        let second = inbox.documents.appendingPathComponent("capture-2.png")
        let image = testImage()
        let partial = Data(image.data.prefix(28))
        try partial.write(to: first)
        #expect(try inbox.ready(at: now).isEmpty)
        let incomplete = try #require(inbox.ready(at: now.addingTimeInterval(1)).first)
        #expect(throws: ImageImportError.self) { try inbox.bytes(incomplete) }
        inbox.report(incomplete)
        try image.data.write(to: first)
        try image.data.write(to: second)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(1)], ofItemAtPath: first.path)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(2)], ofItemAtPath: second.path)
        #expect(try inbox.ready(at: now.addingTimeInterval(2)).isEmpty)
        let ready = try inbox.ready(at: now.addingTimeInterval(3))
        #expect(ready.map(\.url.lastPathComponent) == ["capture-1.png", "capture-2.png"])
        let firstEntry = try #require(ready.first)
        let secondEntry = try #require(ready.last)
        #expect(firstEntry.id != secondEntry.id)
        do {
            let repository = try DeviceSessionRepository(directory: storage)
            let coordinator = try SessionCoordinator(repository: repository)
            for entry in ready {
                let id = try await coordinator.importImage(inbox.bytes(entry), captureID: entry.id) { try await ImageImport.normalize($0) }
                #expect(id == entry.id)
            }
            #expect(coordinator.sessions.map(\.id) == ready.map(\.id))
            // Interruption after SwiftData commits and before deleting either capture.
            #expect(FileManager.default.fileExists(atPath: first.path))
        }
        let repository = try DeviceSessionRepository(directory: storage)
        let coordinator = try SessionCoordinator(repository: repository)
        let restarted = try CaptureInbox(documents: root, storage: storage)
        #expect(try restarted.ready(at: now).isEmpty)
        let retry = try restarted.ready(at: now.addingTimeInterval(1))
        #expect(retry.map(\.id) == ready.map(\.id))
        for entry in retry {
            #expect(try repository.hasReceivedCapture(entry.id))
            let id = try await coordinator.importImage(Data(), captureID: entry.id) { _ in
                Issue.record("A stored capture should not be normalized again")
                throw ImageImportError.invalid
            }
            #expect(id == entry.id)
            try restarted.stored(entry)
        }
        #expect(coordinator.sessions.count == 2)
        #expect(!FileManager.default.fileExists(atPath: second.path))
        try coordinator.deleteSession(firstEntry.id)
        #expect(try repository.hasReceivedCapture(firstEntry.id))
    }

    @Test func stagesExternalFileAndLeavesItsOriginalIntact() throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = try CaptureInbox(documents: root, storage: root)
        let source = root.appendingPathComponent("photo.png")
        let bytes = testImage().data
        try bytes.write(to: source)
        try inbox.receive(source)
        let file = try #require(inbox.ready().first)
        #expect(try inbox.bytes(file) == bytes)
        try inbox.stored(file)
        #expect(try Data(contentsOf: source) == bytes)
    }

    @Test func opensOlderSwiftDataStoreWithAnExistingScreenshot() throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let id = UUID()
        do {
            let schema = Schema([SavedSession.self])
            let configuration = ModelConfiguration(schema: schema, url: root.appendingPathComponent("Sessions.store"), cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: [configuration])
            let session = ScreenshotSession(id: id, createdAt: Date(), width: 160, height: 100,
                                            attempt: TranslationAttempt(configuration: .init(), order: 1))
            container.mainContext.insert(SavedSession(session: session, payload: try JSONEncoder().encode(session)))
            try container.mainContext.save()
        }
        let repository = try DeviceSessionRepository(directory: root)
        let sessions = try repository.load()
        #expect(sessions.map(\.id) == [id])
        #expect(sessions.first?.tileHeights == nil)
        #expect(try !repository.hasReceivedCapture(id))
    }

    private func testImage() -> CapturedImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 100), format: format).pngData {
            UIColor.white.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 160, height: 100))
        }
        return CapturedImage(data: image, width: 160, height: 100)
    }
}
