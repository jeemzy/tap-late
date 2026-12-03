import UIKit
import TapLateCore

final class OverlayTextLabel: UILabel {
    func display(_ text: NSAttributedString?) {
        numberOfLines = 0
        lineBreakMode = .byWordWrapping
        textAlignment = .center
        isAccessibilityElement = false
        attributedText = text
    }

    static func text(_ result: RegionTranslation, font: UIFont, foreground: TextInk, background: TextInk? = nil, alignment: NSTextAlignment = .center) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byWordWrapping
        let text = NSMutableAttributedString(string: result.translation ?? "",
                                             attributes: [.font: font, .foregroundColor: (background.map { foreground.readable(on: $0) } ?? foreground).uiColor,
                                                          .paragraphStyle: paragraph])
        for span in result.colors ?? [] {
            guard span.location >= 0, span.length > 0, span.location <= text.length,
                  span.length <= text.length - span.location else { continue }
            text.addAttribute(.foregroundColor, value: (background.map { span.ink.readable(on: $0) } ?? span.ink).uiColor,
                              range: NSRange(location: span.location, length: span.length))
        }
        return text
    }
}

extension TextInk {
    var uiColor: UIColor {
        UIColor(red: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }

    init?(color: UIColor) {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha), alpha > 0.8 else { return nil }
        func channel(_ value: CGFloat) -> UInt8 { UInt8((min(1, max(0, value)) * 255).rounded()) }
        self.init(red: channel(red), green: channel(green), blue: channel(blue))
    }
}
