import Testing
import UIKit
import TapLateCore
@testable import TapLate

@MainActor struct PackingLayoutTests {
    private let white = TextInk(red: 255, green: 255, blue: 255)
    private let red = TextInk(red: 220, green: 20, blue: 45)

    private func region(_ id: String, _ text: String, _ frame: CGRect) -> TextRegion {
        TextRegion(id: id, rawText: text, confidence: 1,
                   rect: .init(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height),
                   appearance: .init(background: white, foreground: red))
    }

    @Test func shippingPromptStaysInsideItsOutlineAndDoesNotCoverTheLabel() throws {
        let prompt = region("prompt", "请选择发货渠道", CGRect(x: 229, y: 70, width: 95, height: 16))
        let title = region("title", "Preferred shipping method", CGRect(x: 18, y: 70, width: 154, height: 17))
        let sourcePill = CGRect(x: 221, y: 64, width: 113, height: 28)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = try #require(UIGraphicsImageRenderer(size: CGSize(width: 350, height: 220), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 350, height: 220))
            UIColor.systemRed.setStroke()
            let path = UIBezierPath(roundedRect: sourcePill, cornerRadius: 13)
            path.lineWidth = 2
            path.stroke()
        }.cgImage)
        let outline = try #require(ScreenshotInk.outline(image, around: prompt.frame, background: white, foreground: red))
        let layout = TranslationOverlay(size: CGSize(width: 350, height: 220), regions: [title, prompt],
                                        results: ["prompt": .init(source: prompt.rawText, translation: "Choose a shipping method")],
                                        minimumFont: 13, appearance: { $0.appearance },
                                        probes: .init(outline: { _, _ in outline }),
                                        isClear: { ScreenshotInk.isClear(image, in: $0, background: $1) })
        let rendered = try #require(layout.labels["prompt"])
        #expect(rendered.stroke != nil)
        #expect(rendered.frame.contains(rendered.textFrame))
        #expect(!rendered.frame.intersects(title.frame))
        #expect(rendered.text.string == "Choose a shipping method")
        #expect(layout.height == 220)
    }

    @Test func translatedActionKeepsTheWideFilledSubmitPill() throws {
        let source = CGRect(x: 280, y: 76, width: 75, height: 16)
        let pill = CGRect(x: 264, y: 63, width: 132, height: 43)
        let action = TextRegion(id: "submit", rawText: "提交打包", confidence: 1,
                                rect: .init(x: source.minX, y: source.minY, width: source.width, height: source.height),
                                appearance: .init(background: red, foreground: white))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = try #require(UIGraphicsImageRenderer(size: CGSize(width: 420, height: 160), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 420, height: 160))
            red.uiColor.setFill()
            UIBezierPath(roundedRect: pill, cornerRadius: 21).fill()
        }.cgImage)
        let outline = try #require(ScreenshotInk.outline(image, around: source, background: red, foreground: white))
        #expect(outline.surrounding != nil)
        let layout = TranslationOverlay(size: CGSize(width: 420, height: 160), regions: [action],
                                        results: ["submit": .init(source: action.rawText, translation: "Submit packing request")],
                                        minimumFont: 13, appearance: { $0.appearance },
                                        probes: .init(outline: { _, _ in outline }),
                                        isClear: { ScreenshotInk.isClear(image, in: $0, background: $1) })
        let rendered = try #require(layout.labels["submit"])
        #expect(rendered.text.string == "Submit packing request")
        #expect(!rendered.detailsOnly)
        #expect(rendered.appearance.background == red)
        #expect(abs(rendered.frame.midY - pill.midY) <= 2)
        #expect(rendered.radius >= 18)
    }

    @Test func widePlaceholderWrapsWithoutCoveringTheFieldBorder() throws {
        let field = CGRect(x: 28, y: 62, width: 364, height: 91)
        let source = CGRect(x: 41, y: 75, width: 306, height: 17)
        let placeholder = region("placeholder", "请填写您的特殊打包需求，客服及仓库人员均可见", source)
        let hint = "Enter any special packing instructions. Customer service and warehouse staff can see this note."
        let layout = TranslationOverlay(size: CGSize(width: 420, height: 181), regions: [placeholder],
                                        results: ["placeholder": .init(source: placeholder.rawText, translation: hint)],
                                        minimumFont: 13, appearance: { $0.appearance }, isClear: { _, _ in true })
        let rendered = try #require(layout.labels["placeholder"])
        #expect(rendered.text.string == hint)
        #expect(!rendered.detailsOnly)
        #expect(rendered.frame.minX == source.minX)
        #expect(rendered.frame.width == source.width)
        #expect(rendered.frame.height > source.height)
        #expect(field.insetBy(dx: 2, dy: 2).contains(rendered.frame))
    }

    @Test func longParagraphGrowsInsideItsCardAsOneBlock() throws {
        let first = region("a", "若您未填写具体打包要求，仓库将视情况自动去除",
                           CGRect(x: 35, y: 65, width: 242, height: 15))
        let second = region("b", "鞋盒、衣物外盒、广告纸、赠品，以节省空间。",
                            CGRect(x: 35, y: 84, width: 225, height: 15))
        let footer = region("footer", "Order 123", CGRect(x: 25, y: 126, width: 90, height: 17))
        let body = "The warehouse may remove shoe boxes, outer clothing boxes, flyers, gifts and removable batteries to save space. List any items you want to keep in the packing instructions. Missing items may be ineligible for compensation if they were not listed."
        let layout = TranslationOverlay(size: CGSize(width: 330, height: 180), regions: [first, second, footer],
                                        results: ["a": .init(source: first.rawText + second.rawText, translation: body,
                                                             coveredRegionIDs: ["a", "b"], kind: .paragraph)],
                                        minimumFont: 13, appearance: { $0.appearance },
                                        probes: .init(stretchable: { _ in true }), isClear: { _, _ in true })
        let rendered = try #require(layout.labels["a"])
        #expect(rendered.text.string == body)
        #expect(layout.labels["b"] == nil)
        #expect(rendered.frame.minX == first.frame.minX)
        #expect(rendered.frame.maxY <= layout.sourceFrame(footer).minY)
        #expect(layout.sourceFrame(footer).minY > footer.frame.minY)
        #expect(layout.masks.map(\.frame) == [first.frame, second.frame])
        #expect(layout.slices.contains { $0.destination.height > $0.source.height })
    }

    @Test func neighboringControlsDoNotBothPaintIntoTheSameGap() throws {
        let left = region("left", "运输方式", CGRect(x: 18, y: 30, width: 47, height: 15))
        let right = region("right", "包装方式", CGRect(x: 191, y: 30, width: 45, height: 15))
        let layout = TranslationOverlay(size: CGSize(width: 260, height: 145), regions: [left, right],
                                        results: ["left": .init(source: left.rawText, translation: "Preferred shipping method"),
                                                  "right": .init(source: right.rawText, translation: "Packing instructions")],
                                        minimumFont: 13, appearance: { $0.appearance }, isClear: { _, _ in true })
        let first = try #require(layout.labels["left"])
        let second = try #require(layout.labels["right"])
        #expect(!first.detailsOnly && !second.detailsOnly)
        #expect(first.frame.maxX < second.frame.minX)
        #expect(layout.height == 145)
    }

    @Test(arguments: [false, true], [false, true])
    func wrappedNotesUseOnlyBlankSpaceInsideTheField(pictureInPicture: Bool, hasAccessory: Bool) throws {
        let size = CGSize(width: 420, height: 258)
        let field = CGRect(x: 24, y: 42, width: 370, height: 156)
        let first = region("first", "此备注信息入仓时会[打印贴到快递外包装]便于仓库人",
                           CGRect(x: 37, y: 52, width: 333, height: 16))
        let second = region("second", "员处理时查阅，此备注只对当前快递单号生效，不对订单生",
                            CGRect(x: 37, y: 73, width: 333, height: 16))
        let ending = region("ending", "效。", CGRect(x: 37, y: 94, width: 26, height: 16))
        let button = region("button", "保存备注", CGRect(x: 168, y: 216, width: 85, height: 16))
        let regions = [first, second, ending, button]
        let body = "When the parcel arrives, this note will be printed and attached to its outer packaging for warehouse staff. It applies only to this tracking number and does not apply to the order."
        let unit = try #require(TranslationUnit.grouped(regions, width: 420, height: 258).first)
        let result = RegionTranslation(source: unit.source, translation: body).placed(on: unit)
        let accessory = CGRect(x: 316, y: 94, width: 26, height: 14)
        let layout = TranslationOverlay(size: size, regions: regions, results: [unit.id: result],
                                        minimumFont: pictureInPicture ? 28 : 13,
                                        pictureInPicture: pictureInPicture, appearance: { $0.appearance },
                                        isClear: { rect, _ in
            field.insetBy(dx: 2, dy: 2).contains(rect) && (!hasAccessory || !rect.intersects(accessory))
        })
        if hasAccessory {
            #expect(layout.labels["first"]?.detailsOnly != false)
            #expect(layout.masks.isEmpty)
            return
        }
        let label = try #require(layout.labels["first"])
        #expect(label.text.string == body)
        #expect(!label.detailsOnly)
        #expect(field.insetBy(dx: 2, dy: 2).contains(label.frame))
        #expect(layout.masks.map(\.frame) == [first.frame, second.frame, ending.frame])
        #expect(layout.sourceFrame(button) == button.frame)
    }

    @Test func protectsUnknownArtworkAndKeepsTheOriginalHitArea() {
        let item = region("a", "提交打包", CGRect(x: 240, y: 62, width: 45, height: 13))
        let layout = TranslationOverlay(size: CGSize(width: 300, height: 130), regions: [item],
                                        results: ["a": .init(source: item.rawText, translation: "Submit packing request")],
                                        minimumFont: 13, appearance: { $0.appearance }, isClear: { _, _ in false })
        #expect(layout.labels.isEmpty)
        #expect(layout.masks.isEmpty)
        #expect(layout.sourceFrame(item) == item.frame)
        #expect(layout.height == 130)
    }
}
