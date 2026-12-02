import Foundation
import Testing
import UIKit
import TapLateCore
@testable import TapLate

@MainActor struct StitchRasterTests {
    @Test func persistsAStitchLargerThanTheSingleImageLimitAndReopensItsTiles() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let width = 1290
        let height = 4_900
        let file = root.appendingPathComponent("long-source.png")
        try image(width: width, height: height) { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 40, y: 80, width: 64, height: 64))
        }.write(to: file)
        let screenshot = try await StitchRaster.prepare(file, in: root)
        let photos = Array(repeating: screenshot, count: 4)
        let page = try await StitchRaster.assemble(photos, crops: photos.map { _ in StitchCrop(top: 0, bottom: 1) }, in: root)
        #expect(page.width * page.height > 25_000_000)
        #expect(page.height == height * 4)
        #expect(page.tileHeights.max() == StitchRaster.tileHeight)
        let target = root.appendingPathComponent("repository")
        let id: UUID
        do {
            let repository = try DeviceSessionRepository(directory: target)
            let coordinator = try SessionCoordinator(repository: repository)
            id = try coordinator.captureStitch(page)
            #expect(coordinator.sessions.count == 1)
        }
        let repository = try DeviceSessionRepository(directory: target)
        let coordinator = try SessionCoordinator(repository: repository)
        let session = try #require(coordinator.sessions.first)
        #expect(session.id == id)
        #expect(session.tileHeights == page.tileHeights)
        let urls = repository.tileURLs(id, count: page.tileHeights.count)
        #expect(urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        try coordinator.deleteSession(id)
        #expect(urls.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }

    @Test func overlapCropKeepsAllOriginalRowsAndOnlyOneCopyOfAWordAcrossTileSeam() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let width = 560
        let height = 640
        let first = root.appendingPathComponent("first.png")
        let second = root.appendingPathComponent("second.png")
        let labels = ["Pearl", "Silver", "Amber", "Copper", "Cream", "Orange", "Orchid",
                      "Coffee", "Quartz", "Indigo", "Marine", "Lemon", "Coral", "Jade"]
        let positions = [60, 130, 200, 270, 340, 410, 480, 550, 630, 700, 745, 840, 910, 990]
        for (origin, file) in [(0, first), (440, second)] {
            try image(width: width, height: height) { _ in
                for (word, y) in zip(labels, positions) where y >= origin && y + 52 <= origin + height {
                    (word as NSString).draw(at: CGPoint(x: 24, y: y - origin),
                                            withAttributes: [.font: UIFont.systemFont(ofSize: 44)])
                }
            }.write(to: file)
        }
        let a = try await StitchRaster.prepare(first, in: root)
        let b = try await StitchRaster.prepare(second, in: root)
        let page = try await StitchRaster.assemble([a, b], crops: [.init(top: 0, bottom: 608.0 / Double(height)),
                                                                   .init(top: 168.0 / Double(height), bottom: 1)], in: root)
        #expect(page.height == 1_080)
        let urls = page.tileHeights.indices.map { page.directory.appendingPathComponent("\($0).png") }
        let regions = try await VisionRecognition.regions(width: page.width, tileHeights: page.tileHeights, urls: urls)
        #expect(regions.map(\.rawText) == labels)
    }

    private func makeDirectory() throws -> URL {
        let root = URL.temporaryDirectory.appendingPathComponent("stitch-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    private func image(width: Int, height: Int, draw: (UIGraphicsImageRendererContext) -> Void) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            draw(context)
        }
    }
}
