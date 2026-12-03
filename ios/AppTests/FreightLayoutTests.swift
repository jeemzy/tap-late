import Testing
import UIKit
import TapLateCore
@testable import TapLate

@MainActor struct FreightLayoutTests {
    private let labels = ["Sea transport", "Air transport", "Railway shipping", "Qatar Airways", "Back to China"]
    private let source = ["海运", "空运", "铁路运输", "卡塔尔航空", "回中国"]

    @Test(arguments: [true, false]) func freightSelector(horizontal: Bool) throws {
        let style = TextAppearance(background: .init(red: 255, green: 255, blue: 255),
                                   foreground: .init(red: 24, green: 24, blue: 24))
        var regions = source.enumerated().map { index, text in
            TextRegion(id: text, rawText: text, confidence: 1,
                       rect: .init(x: horizontal ? Double(12 + index * 64) : 26,
                                   y: horizontal ? 90 : Double(46 + index * 36), width: 44, height: 15),
                       appearance: style)
        }
        let price = TextRegion(id: "price", rawText: "¥29", confidence: 1,
                               rect: .init(x: 320, y: horizontal ? 90 : 118, width: 27, height: 15))
        let unrelated = TextRegion(id: "other", rawText: "其他", confidence: 1,
                                   rect: .init(x: 20, y: 242, width: 80, height: 18), appearance: style)
        regions += [price, unrelated]
        var translations = Dictionary(uniqueKeysWithValues: zip(source, labels).map {
            ($0.0, RegionTranslation(source: $0.0, translation: $0.1))
        })
        translations["other"] = .init(source: unrelated.rawText, translation: "Other")
        let icon = horizontal ? CGRect(x: 60, y: 93, width: 8, height: 10)
            : CGRect(x: 131, y: 122, width: 8, height: 10)
        let layout = TranslationOverlay(size: CGSize(width: 350, height: 300), regions: regions,
                                        results: translations, minimumFont: 14, appearance: { _ in style },
                                        probes: .init(mark: { area, _ in area.contains(icon) ? icon : nil }),
                                        isClear: { rect, _ in !rect.intersects(icon) })
        let placements = try source.map { try #require(layout.labels[$0]) }
        for (index, label) in placements.enumerated() {
            #expect(label.text.string == labels[index])
            #expect(!label.detailsOnly)
            #expect(label.textFrame.height + 0.01 >= label.text.wrappedHeight(at: label.textFrame.width))
            #expect(label.frame.intersection(layout.sourceFrame(price)).isEmpty)
            #expect(label.frame.maxX <= 350)
        }
        for (index, label) in placements.enumerated() {
            for other in placements.dropFirst(index + 1) {
                #expect(label.frame.intersection(other.frame).isEmpty)
                #expect(label.frame.minY < other.frame.minY ||
                        (label.frame.minY == other.frame.minY && label.frame.minX < other.frame.minX))
            }
        }
        if horizontal {
            let artwork = try #require(layout.artwork.first)
            #expect(layout.labels[artwork.regionID]?.frame.contains(artwork.destination) == true)
            #expect(layout.sourceFrame(unrelated).minY == 242)
        }
    }
}
