import CoreImage
import Testing
import UIKit
import TapLateCore
@testable import TapLate

@MainActor struct LiveVideoTests {
    @Test func floatingWindowRequiresDisplayableVideoInAnActiveVisibleScene() {
        func readiness(enqueued: Bool = true, displayable: Bool = true, visible: Bool = true,
                       active: Bool = true, possible: Bool = true) -> FloatingWindowReadiness {
            FloatingWindowReadiness(frameEnqueued: enqueued, frameDisplayable: displayable, previewVisible: visible,
                                    foregroundActive: active, pipPossible: possible)
        }
        #expect(!readiness(displayable: false).canOpen)
        #expect(!readiness(active: false).canOpen)
        #expect(!readiness(enqueued: false).canOpen)
        #expect(!readiness(visible: false).canOpen)
        #expect(!readiness(possible: false).canOpen)
        #expect(readiness().canOpen)
    }

    @Test func wholeScreenKeepsBothDuplicateLabels() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 180, height: 300)
        let image = try #require(UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 200, width: 180, height: 100))
        }.cgImage)
        let sampler = LiveFrameSampler(scope: .whole)
        let appearance = TextAppearance(background: .init(red: 255, green: 255, blue: 255),
                                        foreground: .init(red: 0, green: 0, blue: 0))
        let regions = [12, 58].enumerated().map { index, y in
            TextRegion(id: String(index), rawText: "搜索", confidence: 1,
                       rect: .init(x: 12, y: Double(y), width: 120, height: 30), appearance: appearance)
        }
        let result = RegionTranslation(source: "搜索", translation: "Search")
        let translated = try #require(LiveVideo.sample(image: image, regions: regions, results: ["0": result, "1": result]))
        let frame = try #require(translated.withUnsafeSampleBuffer { sampler.frame($0, orientation: .up) })
        let labels = frame.signature
        // Both labels have white backgrounds. The space between them still belongs to the original page.
        for y in [16, 62] { #expect(labels[y * 96 / 300 * 96 + 12] > 240) }
        #expect(labels[48 * 96 / 300 * 96 + 12] < 5)
    }

    @Test func expandedFreightSelectorStaysReadableInTheFloatingVideoFrame() async throws {
        let size = CGSize(width: 420, height: 236)
        let english = ["Sea transport", "Air transport", "Railway shipping", "Qatar Airways", "Back to China"]
        let chinese = ["海运", "空运", "铁路运输", "卡塔尔航空", "回中国"]
        let white = TextInk(red: 255, green: 255, blue: 255)
        let black = TextInk(red: 0, green: 0, blue: 0)
        let regions = chinese.enumerated().map { index, text in
            TextRegion(id: String(index), rawText: text, confidence: 1,
                       rect: .init(x: Double(24 + index * 77), y: 145, width: 58, height: 17),
                       appearance: TextAppearance(background: white, foreground: black))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = try #require(UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for region in regions {
                (region.rawText as NSString).draw(at: region.frame.origin, withAttributes: [.font: UIFont.systemFont(ofSize: 11)])
            }
        }.cgImage)
        let results = Dictionary(uniqueKeysWithValues: zip(regions, english).map { region, label in
            (region.id, RegionTranslation(source: region.rawText, translation: label))
        })
        try await checkRenderedSelector(image: image, regions: regions, results: results)
    }

    @Test func selectorKeepsTheThreeSourceIconsWithTheirEnglishLabels() async throws {
        let size = CGSize(width: 420, height: 236)
        let white = TextInk(red: 255, green: 255, blue: 255)
        let black = TextInk(red: 0, green: 0, blue: 0)
        let source = ["官方资讯", "新手指引", "限制物品"]
        let regions = source.enumerated().map { index, text in
            TextRegion(id: String(index), rawText: text, confidence: 1,
                       rect: .init(x: Double(47 + 136 * index), y: 82, width: 62, height: 16),
                       appearance: TextAppearance(background: white, foreground: black))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = try #require(UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for (index, region) in regions.enumerated() {
                let icon = CGRect(x: region.frame.minX - 25, y: 84, width: 13, height: 13)
                [UIColor.systemOrange, UIColor.systemBlue, UIColor.systemGreen][index].setFill()
                UIBezierPath(roundedRect: icon, cornerRadius: CGFloat(index * 3)).fill()
                (region.rawText as NSString).draw(at: region.frame.origin, withAttributes: [.font: UIFont.systemFont(ofSize: 13)])
            }
        }.cgImage)
        let results = Dictionary(uniqueKeysWithValues: TranslationUnit.grouped(regions, width: 420, height: 236).map { unit in
            (unit.id, RegionTranslation(source: unit.source, translation: unit.fixedTranslation))
        })
        try await checkRenderedSelector(image: image, regions: regions, results: results, pairedIcons: 3)
    }

    @Test(arguments: [false, true])
    func parcelShortcutsReflowWithoutErasingAnEdgeMark(hasEdgeMark: Bool) async throws {
        let size = CGSize(width: 468, height: 288)
        let fill = TextInk(red: 249, green: 237, blue: 236)
        let ink = TextInk(red: 129, green: 123, blue: 123)
        let tracking = "YT1234567890"
        let source = ["售卖商品勿拆", "拍摄数量照片", "拍摄尺码照片"]
        let fragments = ["勿拆", "数量", "尺码"]
        let english = ["Keep items sealed", "Take quantity photos", "Take photos of the size"]
        let chips = (0..<3).map { CGRect(x: 18 + $0 * 147, y: 112, width: 133, height: 30) }
        let drawingRegions = source.enumerated().map { index, text in
            TextRegion(id: String(index), rawText: text, confidence: 1,
                       rect: .init(x: chips[index].minX + 16, y: 119, width: 99, height: 16),
                       appearance: .init(background: fill, foreground: ink))
        }
        let trackerOrigin = CGPoint(x: 130, y: 24)
        let mark = CGRect(x: 441, y: 114, width: 3, height: 8)
        let pager = CGRect(x: 208, y: 192, width: 46, height: 4)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = try #require(UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for (chip, region) in zip(chips, drawingRegions) {
                fill.uiColor.setFill()
                UIBezierPath(roundedRect: chip, cornerRadius: 4).fill()
                (region.rawText as NSString).draw(at: region.frame.origin, withAttributes: [
                    .font: UIFont.systemFont(ofSize: 15), .foregroundColor: ink.uiColor,
                ])
            }
            (tracking as NSString).draw(at: trackerOrigin, withAttributes: [
                .font: UIFont.monospacedSystemFont(ofSize: 18, weight: .semibold), .foregroundColor: UIColor.systemRed,
            ])
            UIColor.systemBlue.setFill()
            context.fill(pager)
            if hasEdgeMark { context.fill(mark) }
        }.cgImage)
        let recognized = try await VisionRecognition.regions(in: image)
        let tracker = try #require(recognized.first { $0.rawText == tracking })
        let regions = try fragments.map { fragment in try #require(recognized.first { $0.rawText.contains(fragment) }) }
        let units = TranslationUnit.grouped(recognized, width: size.width, height: size.height, includesStatusBar: false)
        let results = try Dictionary(uniqueKeysWithValues: zip(regions, english).map { region, label in
            let unit = try #require(units.first { $0.id == region.id })
            return (unit.id, RegionTranslation(source: unit.source, translation: label).placed(on: unit))
        })
        let layout = LiveVideo.nearbyLayout(image: image, regions: recognized, results: results)
        #expect(layout.labels[tracker.id] == nil)
        #expect(layout.masks.allSatisfy { !$0.frame.intersects(tracker.frame) && !$0.frame.intersects(pager) })
        if hasEdgeMark {
            #expect(layout.masks.allSatisfy { !$0.frame.intersects(mark) })
            #expect(layout.labels.values.allSatisfy { !$0.frame.intersects(mark) })
            return
        }

        let labels = try regions.map { try #require(layout.labels[$0.id]) }
        #expect(labels.map { $0.text.string } == english)
        #expect(labels.allSatisfy { $0.appearance.background.distanceSquared(to: fill) <= 8 * 8 })
        #expect(zip(labels, labels.dropFirst()).allSatisfy { first, second in
            first.frame.minY < second.frame.minY ||
                (first.frame.minY == second.frame.minY && first.frame.minX < second.frame.minX)
        })
        try await checkRenderedSelector(image: image, regions: recognized, results: results)
    }

    @Test func parcelHeaderFitsItsLabelsAroundTheTrackingNumber() async throws {
        let size = CGSize(width: 468, height: 288)
        let tracking = "YT1234567890"
        let sources = ["快递单号", tracking, "复制", "到库状态", "未到库"]
        let english = ["Tracking number", tracking, "Copy", "Warehouse status", "Not arrived at warehouse"]
        let origins = [
            CGPoint(x: 24, y: 29), CGPoint(x: 144, y: 29), CGPoint(x: 397, y: 29),
            CGPoint(x: 24, y: 106), CGPoint(x: 144, y: 106),
        ]
        let widths: [CGFloat] = [70, 134, 36, 70, 53]
        let regions = sources.indices.map { index in
            TextRegion(id: String(index), rawText: sources[index], confidence: 1,
                       rect: .init(x: origins[index].x, y: origins[index].y + 1,
                                   width: widths[index], height: 19))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = try #require(UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.58, alpha: 1).setStroke()
            UIBezierPath(roundedRect: CGRect(x: 380, y: 20, width: 68, height: 36), cornerRadius: 18).stroke()
            for (index, source) in sources.enumerated() {
                (source as NSString).draw(at: origins[index], withAttributes: [
                    .font: index == 1 ? UIFont.monospacedSystemFont(ofSize: 17, weight: .semibold)
                        : (UIFont(name: "PingFangSC-Regular", size: 17) ?? .systemFont(ofSize: 17)),
                    .foregroundColor: index == 1 ? UIColor.systemRed : UIColor(white: 0.40, alpha: 1),
                ])
            }
        }.cgImage)
        // Check OCR coverage separately so placement can use stable cell rectangles.
        let recognized = try await VisionRecognition.regions(in: image)
        let transcript = recognized.map(\.rawText).joined().filter { !$0.isWhitespace }
        #expect(transcript.contains(tracking), "Recognized: \(transcript)")
        let results = Dictionary(uniqueKeysWithValues: zip(regions, english).map { region, value in
            (region.id, RegionTranslation(source: region.rawText, translation: value))
        })
        let layout = LiveVideo.nearbyLayout(image: image, regions: regions, results: results)
        let tracker = regions[1]
        #expect(layout.labels[tracker.id] == nil)
        #expect(layout.masks.allSatisfy { !$0.frame.intersects(tracker.frame) })
        #expect(Set(layout.labels.values.map { $0.text.string }) == Set(english.filter { $0 != tracking }))
    }

    @Test func longParcelNoticeWrapsAtReadableSizeInsideTheCrop() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 468, height: 288)
        let image = try #require(UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }.cgImage)
        let notice = TextRegion(id: "notice", rawText: "我司免费仓储时间为：入仓时间加180天，无付费仓储服务。", confidence: 1,
                                rect: .init(x: 25, y: 92, width: 395, height: 16))
        let next = TextRegion(id: "next", rawText: "包裹备注", confidence: 1,
                              rect: .init(x: 25, y: 172, width: 66, height: 16))
        let english = "Free storage lasts 180 days from the date your parcel arrives at the warehouse. Paid storage is unavailable."
        let result = RegionTranslation(source: notice.rawText, translation: english)
        let layout = LiveVideo.nearbyLayout(image: image, regions: [notice, next], results: [notice.id: result])
        let label = try #require(layout.labels[notice.id])
        #expect(label.text.string == english)
        #expect(label.textFrame.maxY <= next.frame.minY)
        let font = try #require(label.text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        #expect(font.pointSize >= 18)
    }

    @Test func updatingMarkerKeepsThePreviousCropAndItsRim() throws {
        let size = CGSize(width: 468, height: 288)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = try #require(UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.systemRed.setFill()
            context.fill(CGRect(x: 40, y: 208, width: 122, height: 24))
        }.cgImage)
        let sampler = LiveFrameSampler(scope: .whole)
        func signature(updating: Bool) throws -> [UInt8] {
            let sample = try #require(LiveVideo.sample(image: image, regions: [], results: [:],
                                                       nearby: true, edge: .above, updating: updating))
            return try #require(sample.withUnsafeSampleBuffer { sampler.frame($0, orientation: .up)?.signature })
        }
        let completed = try signature(updating: false)
        let waiting = try signature(updating: true)
        let changed = completed.indices.filter { abs(Int(completed[$0]) - Int(waiting[$0])) > 8 }
        #expect(!changed.isEmpty)
        #expect(changed.allSatisfy { $0 % 96 > 71 })
    }

    private func checkRenderedSelector(image: CGImage, regions: [TextRegion], results: [String: RegionTranslation],
                                       pairedIcons: Int = 0) async throws {
        let size = CGSize(width: image.width, height: image.height)
        let inset = (480.0 * ScopeBorder.inset).rounded()
        let content = CGRect(x: 0, y: 0, width: 480, height: 300).insetBy(dx: inset, dy: inset)
        let scale = min(content.width / size.width, content.height / size.height)
        let layout = LiveVideo.nearbyLayout(image: image, regions: regions, results: results)
        #expect(layout.artwork.count == pairedIcons)
        for artwork in layout.artwork {
            let item = try #require(layout.labels[artwork.regionID])
            #expect(item.frame.contains(artwork.destination))
            #expect(!item.textFrame.intersects(artwork.destination))
        }
        let rendered = try #require(LiveVideo.sample(image: image, regions: regions, results: results, nearby: true))
        let frame = try #require(rendered.withUnsafeSampleBuffer { buffer -> CGImage? in
            guard let pixels = buffer.imageBuffer else { return nil }
            let image = CIImage(cvPixelBuffer: pixels)
            return CIContext().createCGImage(image, from: image.extent)
        })
        let viewportHeight = min(content.height / scale, layout.height)
        let top = layout.focusOffset(viewportHeight: viewportHeight, keepAllVisible: true)
        let left = content.midX - size.width * scale / 2
        let first = content.midY - viewportHeight * scale / 2
        for region in regions where results[region.id]?.translation != nil {
            let label = try #require(layout.labels[region.id])
            let expected = try #require(results[region.id]?.translation)
            let rect = CGRect(x: left + label.textFrame.minX * scale, y: first + (label.textFrame.minY - top) * scale,
                              width: label.textFrame.width * scale, height: label.textFrame.height * scale)
            #expect(content.contains(rect))
            // Vision returns horizontal rows across the whole frame. Read one
            // control at a time to verify words that wrap in adjacent controls.
            let tile = try #require(frame.cropping(to: rect.integral.insetBy(dx: -1, dy: -1)))
            let text = try await VisionRecognition.regions(in: tile)
                .map(\.rawText).joined(separator: " ").lowercased()
            #expect(text.contains(expected.lowercased()))
        }
    }

    @Test func nearbyWindowHasAnOuterGreenRimAndInnerBlackRimWithClearContent() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 480, height: 300)
        let image = try #require(UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }.cgImage)
        let video = try #require(LiveVideo.sample(image: image, regions: [], results: [:], nearby: true, edge: .above))
        try video.withUnsafeSampleBuffer { sample in
            let pixels = try #require(sample.imageBuffer)
            CVPixelBufferLockBaseAddress(pixels, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
            let base = try #require(CVPixelBufferGetBaseAddress(pixels)).assumingMemoryBound(to: UInt8.self)
            func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
                let p = base + y * CVPixelBufferGetBytesPerRow(pixels) + 4*x
                return (Int(p[2]), Int(p[1]), Int(p[0]))
            }
            for (x, y) in [(2,150),(477,150),(240,2),(240,297)] {
                let (r,g,b) = rgb(x,y)
                #expect(g > r + 65 && g > b + 30)
            }
            for (x, y) in [(5,150),(474,150),(240,5),(240,294)] {
                let (r,g,b) = rgb(x,y)
                #expect(max(r,g,b) < 25)
            }
            let clearAcrossWidth = (12..<468).allSatisfy { x in
                let (r,g,b) = rgb(x,150)
                return min(r,g,b) > 248
            }
            #expect(clearAcrossWidth)
        }
    }

    @Test func trackingSurvivesACoveredEdgeButRejectsAnUnframedGreenCard() {
        let width = 320, height = 640
        let box = CGRect(x: 38, y: 123, width: 160, height: 100)
        func screen(coverTop: Bool = false, plain: Bool = false) -> ScopeBorderDetector {
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            for y in 123..<223 {
                for x in 38..<198 {
                    let depth = min(x - 38, 197 - x, y - 123, 222 - y)
                    let color: [UInt8]
                    if coverTop && depth < 4 && y < 128 { color = [190, 190, 190] }
                    else if depth < 2 || plain { color = [33, 156, 92] }
                    else if depth == 2 { color = [6, 6, 6] }
                    else { continue }
                    let i = (y * width + x) * 4
                    for c in 0..<3 { pixels[i+c] = color[c] }
                }
            }
            return ScopeBorderDetector(rgba: pixels, width: width, height: height)
        }
        #expect(screen().window(previous: nil) == box)
        #expect(screen(coverTop: true).window(previous: box) == box)
        #expect(screen(plain: true).window(previous: box) == nil)
    }

    @Test func scopeReadsOnlyAdjacentChineseAndRecoversAfterOcclusion() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 400, height: 800)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let sampler = LiveFrameSampler(scope: .near)
        let pageImage = try #require(renderer.image { _ in UIColor.black.setFill(); UIRectFill(CGRect(origin: .zero, size: size)) }.cgImage)
        let marked = try #require(LiveVideo.sample(image: pageImage, regions: [], results: [:], nearby: true))
        let ci = CIContext()
        let tile = try #require(marked.withUnsafeSampleBuffer { buffer -> CGImage? in
            guard let pixels = buffer.imageBuffer else { return nil }
            let image = CIImage(cvPixelBuffer: pixels)
            return ci.createCGImage(image, from: image.extent)
        })
        func sample(_ window: CGRect?, scrolled: Bool = false, rotated: Bool = false) throws -> SampledLiveFrame? {
            var page = try #require(renderer.image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
                let style: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 36), .foregroundColor: UIColor.black]
                ((scrolled ? "手机" : "相机") as NSString).draw(at: CGPoint(x: 44, y: 218), withAttributes: style)
                ("商品" as NSString).draw(at: CGPoint(x: 172, y: 490), withAttributes: style)
                if let window {
                    ctx.cgContext.saveGState()
                    UIBezierPath(roundedRect: window, cornerRadius: 15).addClip()
                    UIImage(cgImage: tile).draw(in: window)
                    ctx.cgContext.restoreGState()
                }
            }.cgImage)
            if rotated {
                let sideways = CIImage(cgImage: page).oriented(.left)
                page = try #require(ci.createCGImage(sideways, from: sideways.extent))
            }
            let input = try #require(LiveVideo.sample(image: page, regions: [], results: [:]))
            return input.withUnsafeSampleBuffer { sampler.frame($0, orientation: rotated ? .right : .up) }
        }
        for (box, scroll, rotate, edge, expected) in [
            (CGRect(x: 26, y: 70, width: 200, height: 125), false, false, ReadingEdge.below, "相机"),
            (CGRect(x: 26, y: 70, width: 200, height: 125), true, false, .below, "手机"),
            (CGRect(x: 118, y: 610, width: 240, height: 150), false, true, .above, "商品")
        ] {
            let sampled = try sample(box, scrolled: scroll, rotated: rotate)
            let frame = try #require(sampled)
            let area = try #require(frame.area)
            #expect(area.edge == edge)
            #expect(!area.crop.intersects(box))
            #expect(abs(area.crop.minX - box.minX) <= 3)
            #expect(abs(area.crop.width - box.width) <= 4)
            let words = try await VisionRecognition.regions(in: frame.image).map(\.rawText).joined().replacingOccurrences(of: " ", with: "")
            #expect(words == expected)
        }
        for hidden in [nil, CGRect(x: -150, y: 40, width: 200, height: 125)] as [CGRect?] {
            let missing = try sample(hidden)
            #expect(missing == nil)
        }
        let recovered = try sample(CGRect(x: 26, y: 70, width: 200, height: 125))
        #expect(recovered != nil)
    }
}
