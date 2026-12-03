import Testing
@testable import TapLateCore

struct TranslationUnitTests {
    private let red = TextInk(red: 205, green: 30, blue: 32)
    private let green = TextInk(red: 21, green: 122, blue: 40)

    private func region(_ id: String, _ text: String, x: Double = 40, y: Double, width: Double = 285,
                        ink: TextInk? = nil) -> TextRegion {
        TextRegion(id: id, rawText: text, confidence: 0.99, rect: .init(x: x, y: y, width: width, height: 16),
                   appearance: ink.map { .init(background: .init(red: 255, green: 255, blue: 255), foreground: $0) })
    }

    @Test func joinsWrappedLinesButSeparatesCardsAndControls() {
        let raw = [
            region("heading", "温馨提示", y: 120, width: 68),
            region("a", "若您未填写具体打包要求，仓库将视情况自动去除", y: 160, ink: red),
            region("b", "鞋盒、衣物外盒、广告纸、赠品，以节省空间。", y: 181, ink: red),
            region("c", "为避免包裹打包完成后重复返工，耽误您的邮寄时间", y: 250, ink: green),
            region("d", "请在提交后及时与我们客服联系。", y: 271, width: 216, ink: green),
            region("control-1", "提交打包", x: 65, y: 320, width: 78),
            region("control-2", "提交打包", x: 210, y: 320, width: 78),
        ]
        let units = TranslationUnit.grouped(raw, width: 390, height: 850)
        #expect(units.map(\.regionIDs) == [["heading"], ["a", "b"], ["c", "d"], ["control-1"], ["control-2"]])
        #expect(units[1].source == raw[1].rawText + raw[2].rawText)
        #expect(units[1].kind == .paragraph)
        #expect(units[2].kind == .paragraph)
    }

    @Test func joinsTheProcessingTimeWithoutTreatingInAppTimesAsStatusChrome() {
        let raw = [
            region("clock", "22:19元", x: 31, y: 22, width: 58),
            region("battery", "30", x: 339, y: 22, width: 28),
            region("body-clock", "订单 22:19元", y: 120, width: 100),
            region("duration", "订单标准处理时长为", x: 105, y: 310, width: 180),
            region("range", "2 – 5 工时内", x: 137, y: 333, width: 116),
        ]
        let units = TranslationUnit.grouped(raw, width: 390, height: 850)
        #expect(units.prefix(3).map(\.kind) == [.verbatim, .verbatim, .label])
        #expect(units.last?.kind == .processingTime)
        #expect(units.last?.regionIDs == ["duration", "range"])
        #expect(units.last?.fixedTranslation == "Standard processing time: 2–5 working hours")
    }

    @Test func doesNotJoinNeighboringColumnsOrProtectedDetails() {
        let raw = [
            region("left", "请填写您所需的特别说明", y: 160, width: 145, ink: red),
            region("right", "包装须知请仔细阅读", x: 200, y: 163, width: 145, ink: red),
            region("right2", "退回商品需重新排队", x: 200, y: 182, width: 145, ink: red),
            region("address", "波兰 Greater Poland", y: 184, width: 135, ink: red),
            region("phone", "电话 +48000123456", y: 207, width: 120, ink: red),
        ]
        let units = TranslationUnit.grouped(raw, width: 390, height: 850)
        #expect(units.map(\.regionIDs) == [["left"], ["right", "right2"], ["address"], ["phone"]])
        #expect(units.suffix(2).map(\.kind) == [.verbatim, .verbatim])
    }
}
