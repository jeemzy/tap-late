#if DEBUG
import UIKit
import TapLateCore

@MainActor enum PackingPreview {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("--packing-form") }
    static let size = CGSize(width: 420, height: 860)
    static let warning = "If you leave the packing instructions blank, the warehouse may remove shoe boxes, outer clothing boxes, flyers, gifts and removable batteries to save space. List any items you want to keep. Missing items may be ineligible for compensation if they were not listed."
    static let followup = "To avoid repacking and shipping delays, contact customer service promptly if your request cannot fit in the notes. Returned packages rejoin the packing queue."
    private static let white = TextInk(red: 255, green: 255, blue: 255)
    private static let dark = TextInk(red: 30, green: 30, blue: 34)
    private static let red = TextInk(red: 207, green: 30, blue: 40)
    private static let green = TextInk(red: 19, green: 115, blue: 42)
    private static let navy = TextInk(red: 50, green: 62, blue: 76)
    private static let pale = TextInk(red: 175, green: 175, blue: 175)

    static let regions = [
        region("time", "22:19元", 40, 16, 57, .init(background: navy, foreground: white)),
        region("battery", "30", 368, 16, 24, .init(background: navy, foreground: white)),
        region("title", "提交打包", 171, 63, 76, .init(background: navy, foreground: white)),
        region("name", "Alex Sample", 30, 125, 108),
        region("address", "14 Example Lane", 30, 149, 155),
        region("method", "首选渠道", 30, 213, 65),
        region("choose", "请选择发货渠道", 260, 213, 128, .init(background: white, foreground: red)),
        region("notes", "打包要求/备注", 30, 281, 130),
        region("placeholder", "请填写您的特殊打包需求，客服/仓库人员均可见", 43, 320, 329,
               .init(background: white, foreground: pale)),
        region("warning-title", "温馨提示", 30, 452, 69),
        region("warning", "若您未填写具体打包要求，仓库将视情况自动去除", 45, 490, 319, .init(background: white, foreground: red)),
        region("warning-2", "鞋盒、衣物外盒、广告纸、赠品、可拆卸电池等杂物", 45, 511, 319, .init(background: white, foreground: red)),
        region("warning-3", "以节省空间。如需保留请务必在打包要求中明确备注。", 45, 532, 326, .init(background: white, foreground: red)),
        region("followup", "为避免包裹打包完成后重复返工，耽误您的邮寄时间", 45, 605, 325, .init(background: white, foreground: green)),
        region("followup-2", "如有特殊要求备注栏无法描述请提交后及时联系。", 45, 626, 320, .init(background: white, foreground: green)),
        region("duration", "订单标准处理时长为", 129, 691, 162),
        region("range", "2 – 5 工时内", 159, 712, 102),
        region("order", "Order 846201", 23, 781, 135),
        region("submit", "提交打包", 280, 781, 75, .init(background: red, foreground: white)),
    ]

    private static func region(_ id: String, _ text: String, _ x: Double, _ y: Double, _ width: Double,
                               _ style: TextAppearance = .init(background: white, foreground: dark)) -> TextRegion {
        TextRegion(id: id, rawText: text, confidence: 1, rect: .init(x: x, y: y, width: width, height: 16), appearance: style)
    }

    static func translation(_ unit: TranslationUnit) -> String {
        switch unit.id {
        case "warning": warning
        case "followup": followup
        case "placeholder": "Enter any special packing instructions. Customer service and warehouse staff can see this note."
        default: unit.fixedTranslation ?? unit.source
        }
    }

    static func image() -> CapturedImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor(white: 0.96, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            navy.uiColor.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 420, height: 96))
            for rect in [CGRect(x: 12, y: 108, width: 396, height: 70), CGRect(x: 12, y: 191, width: 396, height: 62),
                         CGRect(x: 12, y: 266, width: 396, height: 154), CGRect(x: 12, y: 435, width: 396, height: 308)] {
                UIColor.white.setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: 16).fill()
            }
            UIColor(white: 0.91, alpha: 1).setStroke()
            UIBezierPath(rect: CGRect(x: 31, y: 309, width: 357, height: 90)).stroke()
            red.uiColor.setStroke()
            let choice = UIBezierPath(roundedRect: CGRect(x: 252, y: 205, width: 144, height: 32), cornerRadius: 16)
            choice.lineWidth = 2
            choice.stroke()
            red.uiColor.setFill()
            UIBezierPath(roundedRect: CGRect(x: 264, y: 768, width: 132, height: 43), cornerRadius: 21).fill()
            for item in regions {
                (item.rawText as NSString).draw(at: item.frame.origin, withAttributes: [
                    .foregroundColor: item.appearance?.foreground.uiColor ?? UIColor.black,
                    .font: UIFont.systemFont(ofSize: 13)
                ])
            }
        }
        return CapturedImage(data: image, width: Int(size.width), height: Int(size.height))
    }
}
#endif
