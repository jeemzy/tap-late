#if DEBUG
import UIKit
import AppIntents
import UniformTypeIdentifiers
import TapLateCore

/// Deterministic layout fixture. Never compiled into the installable Release IPA.
@MainActor final class PreviewEngine: ScreenshotEngine {
    static let regions = [
        TextRegion(id: "r001", rawText: "蓝色 旗舰款", confidence: 0.98, rect: PixelRect(x: 24, y: 420, width: 300, height: 42)),
        TextRegion(id: "r002", rawText: "¥88.00", confidence: 0.99, rect: PixelRect(x: 24, y: 492, width: 220, height: 46)),
        TextRegion(id: "r008", rawText: "128 / 128", confidence: 0.99, rect: PixelRect(x: 24, y: 545, width: 220, height: 40)),
        TextRegion(id: "r003", rawText: "加入购物车", confidence: 0.98, rect: PixelRect(x: 24, y: 780, width: 370, height: 48)),
        TextRegion(id: "r004", rawText: "顶部标签", confidence: 0.98, rect: PixelRect(x: 24, y: 10, width: 200, height: 40)),
        TextRegion(id: "r005", rawText: "底部标签", confidence: 0.98, rect: PixelRect(x: 24, y: 855, width: 200, height: 40)),
        TextRegion(id: "r006", rawText: "我同意《隐私政策》", confidence: 0.98, rect: PixelRect(x: 24, y: 600, width: 330, height: 24)),
        TextRegion(id: "r007", rawText: "推荐使用第三方一键登录", confidence: 0.98, rect: PixelRect(x: 24, y: 625, width: 330, height: 24))
    ]

    private static let freightText = ["Sea transport", "Air transport", "Railway shipping", "Qatar Airways", "Back to China"]

    static var freightDirection: Bool? {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--freight-horizontal") { return true }
        if arguments.contains("--freight-vertical") { return false }
        return nil
    }

    private static func freightRegions(horizontal: Bool) -> [TextRegion] {
        let originals = ["海运", "空运", "铁路运输", "卡塔尔航空", "回中国"]
        return originals.enumerated().map { index, text in
            let active = index == 0
            let background = active ? TextInk(red: 229, green: 247, blue: 239) : TextInk(red: 255, green: 255, blue: 255)
            let foreground = active ? TextInk(red: 19, green: 101, blue: 64) : TextInk(red: 31, green: 31, blue: 31)
            return TextRegion(id: "freight-\(index)", rawText: text, confidence: 1,
                              rect: .init(x: horizontal ? Double(20 + 76 * index) : 43,
                                          y: horizontal ? 204 : Double(160 + 54 * index), width: 60, height: 17),
                              appearance: TextAppearance(background: background, foreground: foreground))
        } + [TextRegion(id: "price", rawText: "¥29", confidence: 1,
                        rect: .init(x: 327, y: horizontal ? 267 : 214, width: 47, height: 21))]
    }

    static func freightImage(horizontal: Bool) -> CapturedImage {
        let size = CGSize(width: 420, height: 830)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let title: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 24), .foregroundColor: UIColor.black]
            ("Shipping method" as NSString).draw(at: CGPoint(x: 20, y: 88), withAttributes: title)
            for region in freightRegions(horizontal: horizontal) {
                let box = region.frame
                let color = region.appearance?.foreground.uiColor ?? UIColor.black
                if let appearance = region.appearance {
                    appearance.background.uiColor.setFill()
                    UIBezierPath(roundedRect: box.insetBy(dx: -4, dy: -7), cornerRadius: 5).fill()
                }
                (region.rawText as NSString).draw(at: box.origin, withAttributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: color])
            }
            UIColor.systemOrange.setFill()
            UIBezierPath(ovalIn: CGRect(x: horizontal ? 82 : 123, y: horizontal ? 207 : 271, width: 9, height: 9)).fill()
            ("Shipping options may vary by order." as NSString).draw(at: CGPoint(x: 20, y: 500),
                                                                     withAttributes: [.font: UIFont.systemFont(ofSize: 15)])
        }
        return CapturedImage(data: image, width: 420, height: 830)
    }

    private static var pixelScale: Double { ProcessInfo.processInfo.arguments.contains("--large-image") ? 3 : 1 }
    private var recognizedIDs: [UUID] = []
    func recognize(_ session: ScreenshotSession) async throws -> [TextRegion] {
        if PackingPreview.enabled { return PackingPreview.regions }
        if let direction = Self.freightDirection { return Self.freightRegions(horizontal: direction) }
        if !recognizedIDs.contains(session.id) { recognizedIDs.append(session.id) }
        let args = ProcessInfo.processInfo.arguments
        let index = recognizedIDs.firstIndex(of: session.id)
        let second = ((args.contains("--warm-capture") || args.contains("--warm-link")) && index == 1)
            || (args.contains("--warm-inbox") && index == 2) || args.contains("--cold-link")
        return Self.regions.map { region in
            let r = region.rect, scale = Self.pixelScale
            let source = second && region.id == "r001" ? "红色" : region.rawText
            return TextRegion(id: region.id, rawText: source, confidence: region.confidence,
                              rect: PixelRect(x: r.x * scale, y: r.y * scale, width: r.width * scale, height: r.height * scale))
        }
    }
    func translationUnits(for session: ScreenshotSession) -> [TranslationUnit] {
        PackingPreview.enabled ? TranslationUnit.grouped(session.regions, width: Double(session.width), height: Double(session.height))
            : session.regions.map(TranslationUnit.init)
    }

    func translateUnits(_ units: [TranslationUnit], configuration: EngineConfiguration,
                        emit: @MainActor (String, RegionTranslation) throws -> Void) async throws {
        if PackingPreview.enabled {
            for unit in units {
                try emit(unit.id, RegionTranslation(source: unit.source, translation: PackingPreview.translation(unit)))
            }
        } else {
            try await translate(units.map(\.requestRegion), configuration: configuration, emit: emit)
        }
    }

    func translate(_ regions: [TextRegion], configuration: EngineConfiguration,
                   emit: @MainActor (String, RegionTranslation) throws -> Void) async throws {
        if Self.freightDirection != nil {
            for region in regions {
                let translation = Int(region.id.replacingOccurrences(of: "freight-", with: "")).map { Self.freightText[$0] } ?? region.rawText
                try emit(region.id, RegionTranslation(source: region.rawText, translation: translation))
            }
            return
        }
        let agreement = "I agree to the Privacy Policy"
        let range = (agreement as NSString).range(of: "Privacy Policy")
        let blue = TextInk(red: 32, green: 122, blue: 222)
        let gray = TextInk(red: 119, green: 119, blue: 119)
        let text = ["r001": "Blue · premium", "r002": "¥88.00", "r008": "128 / 128", "r003": "Add to cart", "r004": "Top label", "r005": "Bottom label",
                    "r006": agreement, "r007": "We recommend using a third-party sign-in service to sign in with one tap."]
        for region in regions {
            let colors: [TextColorSpan]? = region.id == "r006"
                ? [.init(location: 0, length: range.location, ink: gray),
                   .init(location: range.location, length: range.length, ink: blue)] : nil
            let translation = region.rawText == "红色" ? "Red" : text[region.id]
            try emit(region.id, RegionTranslation(source: region.rawText, translation: translation, colors: colors))
        }
    }

    static func rates(file: URL) throws -> ECBRateStore {
        // A previously saved, stale snapshot exercises the real store's offline path.
        if !ProcessInfo.processInfo.arguments.contains("--no-rates") {
            let snapshot = #"{"checkedAt":0,"rates":{"date":"2026-11-12","cny":8,"pln":4,"usd":1.1}}"#
            try Data(snapshot.utf8).write(to: file)
        }
        return ECBRateStore(file: file) { throw URLError(.notConnectedToInternet) }
    }

    static func submitSecondCapture() async throws {
        var intent = TranslateScreenshotIntent()
        intent.image = IntentFile(data: image(second: true).data, filename: "second.png", type: .png)
        _ = try await intent.perform()
    }

    static let linkFixture = "20261203-074600-012-9"
    static let linkURL = URL(string: "taplate://import?capture=" + linkFixture)!

    static func openFixtureLink() {
        UIApplication.shared.open(linkURL)
    }

    static func prepareLinkCapture(_ inbox: CaptureInbox) async throws {
        try await Task.sleep(for: .seconds(2))
        try image(second: true).data.write(to: inbox.documents.appendingPathComponent("capture-\(linkFixture).png"), options: .atomic)
    }

    static func enqueueInboxCaptures(_ inbox: CaptureInbox) throws {
        for (index, second) in [false, true].enumerated() {
            let url = inbox.documents.appendingPathComponent("capture-\(index).png")
            try image(second: second).data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(Double(index))], ofItemAtPath: url.path)
        }
    }

    static func stitchPhotos(in directory: URL) async throws -> [StitchPhoto] {
        var photos: [StitchPhoto] = []
        for number in 1...3 {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let size = CGSize(width: 420, height: 900)
            let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                for row in 0..<9 {
                    let top = CGFloat(row * 100)
                    UIColor(hue: CGFloat(number * 9 + row) / 39, saturation: 0.6, brightness: 0.8, alpha: 1).setFill()
                    context.fill(CGRect(x: 82, y: top + 8, width: 254, height: 83))
                    ("Screenshot \(number), row \(row + 1)" as NSString).draw(at: CGPoint(x: 100, y: top + 40),
                                                                             withAttributes: [.font: UIFont.systemFont(ofSize: 20)])
                }
            }
            let url = directory.appendingPathComponent("fixture-\(number).png")
            try data.write(to: url)
            photos.append(try await StitchRaster.prepare(url, in: directory))
        }
        return photos
    }

    static func image(second: Bool = false) -> CapturedImage {
        let size = CGSize(width: 420, height: 900)
        let format = UIGraphicsImageRendererFormat()
        format.scale = Self.pixelScale
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.white.setFill(); context.fill(CGRect(origin: .zero, size: size))
            (second ? UIColor.red : UIColor(red: 0.88, green: 0.93, blue: 0.97, alpha: 1)).setFill()
            UIBezierPath(roundedRect: CGRect(x: 24, y: 115, width: 372, height: 260), cornerRadius: 20).fill()
            ("Screenshot layout fixture" as NSString).draw(at: CGPoint(x: 24, y: 70), withAttributes: [.font: UIFont.systemFont(ofSize: 20), .foregroundColor: UIColor.darkGray])
            for region in regions {
                let r = region.rect
                let isCompact = region.id == "r006" || region.id == "r007"
                let source = second && region.id == "r001" ? "红色" : region.rawText
                let styled = NSMutableAttributedString(string: source,
                    attributes: [.font: UIFont.systemFont(ofSize: isCompact ? 17 : 26),
                                 .foregroundColor: isCompact ? UIColor(white: 0.47, alpha: 1) : UIColor.black])
                if region.id == "r006" {
                    let range = (region.rawText as NSString).range(of: "《隐私政策》")
                    styled.addAttribute(.foregroundColor, value: UIColor.systemBlue, range: range)
                }
                styled.draw(in: CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
            }
            ("UI fixture · not an accuracy benchmark" as NSString).draw(at: CGPoint(x: 24, y: 735), withAttributes: [.font: UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.darkGray])
        }
        return CapturedImage(data: data, width: Int(420 * Self.pixelScale), height: Int(900 * Self.pixelScale))
    }
}
#endif
