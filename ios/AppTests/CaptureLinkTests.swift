import Foundation
import Testing
@testable import TapLate

struct CaptureLinkTests {
    private let token = "20261203-074600-012-9"

    @Test func parsesOnlyOneGeneratedCaptureToken() throws {
        let link = try #require(CaptureLink(url: URL(string: "taplate://import?capture=\(token)")!))
        #expect(link.filename == "capture-\(token).png")
        for bad in ["taplate://import?capture=../file", "taplate://import?capture=%2Ffile",
                    "taplate://import?capture=\(token)&capture=\(token)",
                    "taplate://import/elsewhere?capture=\(token)", "taplate://other?capture=\(token)",
                    "https://import?capture=\(token)", "taplate://import?capture=\(token)#bad"] {
            #expect(CaptureLink(url: URL(string: bad)!) == nil)
        }
    }

    @Test func preservesTheCopiedHostAndGuestWhenBuildingTheShortcutURL() throws {
        let base = "livecontainer2://livecontainer-launch?bundle-name=tap-late.app&container-folder-name=another-guest"
        let link = try #require(CaptureLink(url: URL(string: "taplate://import?capture=\(token)")!))
        let prefix = try #require(CaptureLink.launchPrefix(base))
        let wrapped = try #require(URL(string: prefix + link.encodedPayload))
        let components = try #require(URLComponents(url: wrapped, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "livecontainer2")
        #expect(components.queryItems?.first(where: { $0.name == "container-folder-name" })?.value == "another-guest")
        let encoded = try #require(components.queryItems?.first(where: { $0.name == "open-url" })?.value)
        let bytes = try #require(Data(base64Encoded: encoded))
        #expect(String(decoding: bytes, as: UTF8.self) == link.url.absoluteString)
    }

    @Test func namedCapturesKeepCaptureOrderAcrossDelayedWrites() throws {
        let older = try #require(CaptureLink.captureTime(for: "capture-20261203-074600-012-9.png"))
        let newer = try #require(CaptureLink.captureTime(for: "capture-20261203-074600-022-1.png"))
        #expect(older < newer)
        #expect(CaptureLink.captureTime(for: "photo.png") == nil)
    }

    @Test func duplicateWakeupsPreserveTheFirstActiveDeadline() throws {
        let link = try #require(CaptureLink(url: URL(string: "taplate://import?capture=\(token)")!))
        var requests = CaptureWakeups()
        let start = Date(timeIntervalSinceReferenceDate: 25)
        requests.enqueue(link)
        #expect(requests.expired(at: start).isEmpty)
        requests.enqueue(link)
        #expect(requests.expired(at: start.addingTimeInterval(4.99)).isEmpty)
        requests.sawUnreadable(link.filename)
        #expect(requests.expired(at: start.addingTimeInterval(5)) == [.init(filename: link.filename, unreadable: true)])
        #expect(requests.expired(at: start.addingTimeInterval(6)).isEmpty)
    }
}
