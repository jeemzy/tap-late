import Foundation
import Testing
import UIKit
import TapLateCore
@testable import TapLate

@Suite @MainActor struct ScreenshotOverlayTests {
    @Test func `samples separate gray and blue ink within the same source line`() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 100), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 240, height: 100))
            let font = UIFont.systemFont(ofSize: 23, weight: .medium)
            ("已同意" as NSString).draw(at: CGPoint(x: 12, y: 17),
                                    withAttributes: [.font: font, .foregroundColor: UIColor(white: 0.61, alpha: 1)])
            ("服务协议" as NSString).draw(at: CGPoint(x: 93, y: 17),
                                     withAttributes: [.font: font, .foregroundColor: UIColor(red: 0.1, green: 0.48, blue: 0.90, alpha: 1)])
        }
        let source = try #require(image.cgImage)
        let line = CGRect(x: 12, y: 17, width: 175, height: 28)
        let base = try #require(ScreenshotInk.sample(source, in: line))
        let gray = try #require(ScreenshotInk.sample(source, in: CGRect(x: 12, y: 17, width: 70, height: 28),
                                                    background: base.background))
        let blue = try #require(ScreenshotInk.sample(source, in: CGRect(x: 93, y: 17, width: 94, height: 28),
                                                    background: base.background))
        #expect(base.background.red >= 245 && base.background.green >= 245 && base.background.blue >= 245)
        #expect(gray.foreground.red > 130 && gray.foreground.red < 190)
        #expect(gray.foreground.red == gray.foreground.blue)
        #expect(Int(blue.foreground.blue) > Int(blue.foreground.red) + 100)
        #expect(base.hasMixedInk)
    }

    @Test func `source bitmap stays visible when zooming or shifting translated content`() throws {
        let size = CGSize(width: 350, height: 900)
        let bitmap = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let backdrop = ScreenshotBackdrop(page: ScreenshotPage(image: bitmap))
        backdrop.show(CGRect(x: 0, y: 200, width: 350, height: 125))
        let original = try #require(backdrop.subviews.first)
        #expect((original.subviews.first as? UIImageView)?.image === bitmap)
        let source = CGRect(x: 0, y: 200, width: 350, height: 700)
        backdrop.setSlices([.init(source: source, destination: source.offsetBy(dx: 0, dy: 90))])
        backdrop.show(CGRect(x: 0, y: 300, width: 350, height: 100))
        let shifted = try #require(backdrop.subviews.first)
        #expect(shifted.frame.minY == 290)
        #expect(shifted.subviews.first?.frame.minY == -200)
    }

    @Test func `wrapped translated labels preserve attributed ink and the complete result`() throws {
        let translation = "I have read and agree to the Privacy and Service Agreement"
        let label = OverlayTextLabel()
        label.frame = CGRect(x: 0, y: 0, width: 100, height: 20)
        let gray = TextInk(red: 152, green: 152, blue: 152)
        let blue = TextInk(red: 36, green: 121, blue: 225)
        let range = (translation as NSString).range(of: "Privacy and Service Agreement")
        let sourceStyle = TextAppearance(background: .init(red: 255, green: 255, blue: 255), foreground: gray,
                                         colors: [.init(location: range.location, length: range.length, ink: blue)])
        let formatted = FormattedTranslation.source(translation, appearance: sourceStyle)
        let colors = FormattedTranslation.colors(in: formatted, matching: translation)
        let result = RegionTranslation(source: "我已阅读并同意《隐私及服务协议》", translation: translation, colors: colors)
        let persisted = try JSONDecoder().decode(RegionTranslation.self, from: JSONEncoder().encode(result))
        label.display(OverlayTextLabel.text(persisted, font: .systemFont(ofSize: 14), foreground: gray))
        #expect(label.numberOfLines == 0)
        #expect(label.lineBreakMode == .byWordWrapping)
        #expect(label.attributedText?.string == translation)
        #expect(result.translation == translation)
        let text = try #require(label.attributedText)
        let font = try #require(text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        #expect(font.lineHeight <= label.bounds.height)
        #expect(text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor == gray.uiColor)
        #expect(text.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? UIColor == blue.uiColor)
    }

}
