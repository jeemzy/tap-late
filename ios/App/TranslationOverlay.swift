import UIKit
import TapLateCore

extension TextRegion {
    var frame: CGRect { CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height) }
}

/// The source rectangles remain the identity and erasure masks. Only the presentation moves.
@MainActor struct TranslationOverlay {
    struct Label {
        let frame: CGRect
        let erase: CGRect
        let text: NSAttributedString
        let appearance: TextAppearance
        let padding: CGFloat

        var textFrame: CGRect { frame.insetBy(dx: padding, dy: padding) }
    }

    struct Band {
        let after: CGFloat
        let height: CGFloat
        let end: CGFloat
    }

    struct Slice {
        let source: CGRect
        let destination: CGRect
    }

    let size: CGSize
    private(set) var labels: [String: Label] = [:]
    private(set) var bands: [Band] = []
    private(set) var slices: [Slice] = []
    private var readingGroups: [ReadingGroup] = []
    var height: CGFloat { size.height + (bands.last.map { $0.end - $0.after } ?? 0) }

    init(size: CGSize, regions: [TextRegion], results: [String: RegionTranslation], minimumFont: CGFloat,
         appearance: (TextRegion) -> TextAppearance?, isClear: (CGRect, TextInk) -> Bool) {
        self.size = size
        let reference = UIFont.systemFont(ofSize: 20, weight: .medium)
        let rows = Self.rows(regions)
        var added: CGFloat = 0
        for (index, row) in rows.enumerated() {
            let previousEnd = index > 0 ? rows[index - 1].maxY : 0
            let nextStart = index + 1 < rows.count ? rows[index + 1].minY : size.height
            let margin = min(12, max(2, size.width * 0.025))
            let inputs = row.regions.enumerated().compactMap { position, region -> Input? in
                guard let result = results[region.id], let translated = result.translation,
                      !translated.isEmpty, translated != region.rawText else { return nil }
                let style = appearance(region) ?? TextAppearance(background: .init(red: 255, green: 255, blue: 255),
                                                                 foreground: .init(red: 0, green: 0, blue: 0))
                let fontSize = max(minimumFont, 20 * max(1, region.frame.height - 2) / reference.lineHeight * 0.93)
                let text = OverlayTextLabel.text(result, font: .systemFont(ofSize: fontSize, weight: .medium),
                                                 foreground: style.foreground)
                return Input(position: position, region: region, text: text, style: style)
            }
            guard !inputs.isEmpty else { continue }
            let candidates = inputs.map { input -> CGRect? in
                let source = input.region.frame
                let leftNeighbor = input.position > 0 ? row.regions[input.position - 1].frame : nil
                let rightNeighbor = input.position + 1 < row.regions.count ? row.regions[input.position + 1].frame : nil
                // Keep some of the gap between controls, even when both labels need it.
                let left = leftNeighbor.map { ($0.maxX + source.minX) / 2 + 1 } ?? min(source.minX, margin)
                let right = rightNeighbor.map { (source.maxX + $0.minX) / 2 - 1 } ?? max(source.maxX, size.width - margin)
                guard left < right, left <= source.minX, right >= source.maxX else { return nil }
                let width = min(right - left, max(source.width, input.text.singleLineWidth + 2))
                let centered = source.midX - width / 2
                let anchored = [centered, source.minX, source.maxX - width].map { min(max($0, left), right - width) }
                let height = max(source.height, input.text.wrappedHeight(at: width))
                let verticalClearance = min(max(0, nextStart - source.maxY), source.height * 2)
                let upper = max(source.minY - min(max(0, source.minY - previousEnd), 2), 0)
                for y in [source.minY, upper] where height <= source.maxY + verticalClearance - y {
                    for x in anchored {
                        let box = CGRect(x: x, y: y, width: width, height: height)
                        let surroundings = [
                            CGRect(x: box.minX, y: box.minY, width: max(0, source.minX - box.minX), height: box.height),
                            CGRect(x: source.maxX, y: box.minY, width: max(0, box.maxX - source.maxX), height: box.height),
                            CGRect(x: source.minX, y: box.minY, width: source.width, height: max(0, source.minY - box.minY)),
                            CGRect(x: source.minX, y: source.maxY, width: source.width, height: max(0, box.maxY - source.maxY))
                        ]
                        if surroundings.allSatisfy({ $0.isEmpty || isClear($0, input.style.background) }) { return box }
                    }
                }
                return nil
            }

            func place(_ input: Input, _ frame: CGRect, padding: CGFloat = 0) {
                labels[input.region.id] = Label(frame: frame, erase: input.region.frame.offsetBy(dx: 0, dy: added),
                                                text: input.text, appearance: input.style, padding: padding)
            }
            func recordGroup(reflowed: Bool) {
                guard let first = inputs.first else { return }
                let boxes = inputs.compactMap { labels[$0.region.id]?.frame }
                guard let start = boxes.map(\.minY).min(), let end = boxes.map(\.maxY).max() else { return }
                let left = first.region.frame.minX
                let typicalHeight = max(first.region.frame.height, minimumFont)
                if inputs.count == 1, var previous = readingGroups.last, previous.vertical,
                   abs(previous.left - left) <= typicalHeight,
                   row.minY - previous.sourceEnd <= typicalHeight * 2.8 {
                    previous.end = max(previous.end, end)
                    previous.count += 1
                    previous.sourceEnd = row.maxY
                    previous.expanded = previous.expanded || reflowed
                    readingGroups[readingGroups.count - 1] = previous
                } else {
                    readingGroups.append(ReadingGroup(start: start, end: end, count: inputs.count, left: left,
                                                      sourceEnd: row.maxY, expanded: reflowed, vertical: inputs.count == 1))
                }
            }

            if candidates.allSatisfy({ $0 != nil }) {
                for (input, frame) in zip(inputs, candidates) {
                    if let frame { place(input, frame.offsetBy(dx: 0, dy: added)) }
                }
                recordGroup(reflowed: false)
                continue
            }

            // Keep the original row's controls, prices and icons. Insert a reading row
            // under it and pack full translations left to right, then top to bottom.
            let after = min(size.height, ceil(row.maxY))
            let gap = max(4, minimumFont * 0.38)
            let start = after + added + gap
            var y = start
            var x = margin
            var lineHeight: CGFloat = 0
            for input in inputs {
                let width = min(size.width - 2 * margin, max(input.region.frame.width, input.text.singleLineWidth + 2 * gap))
                if x > margin, x + width > size.width - margin {
                    y += lineHeight + gap
                    x = margin
                    lineHeight = 0
                }
                let height = input.text.wrappedHeight(at: width - 2 * gap) + gap * 2
                place(input, CGRect(x: x, y: y, width: width, height: height), padding: gap)
                lineHeight = max(lineHeight, height)
                x += width + gap
            }
            let end = ceil(y + lineHeight + gap)
            bands.append(Band(after: after, height: end - after - added, end: end))
            recordGroup(reflowed: true)
            added = end - after
        }

        var sourceY: CGFloat = 0
        var shift: CGFloat = 0
        for band in bands {
            addSlice(from: sourceY, to: band.after, shift: shift)
            sourceY = band.after
            shift += band.height
        }
        addSlice(from: sourceY, to: size.height, shift: shift)
    }

    func sourceFrame(_ region: TextRegion) -> CGRect {
        let start = region.frame.minY
        let shift = bands.last(where: { $0.after <= start }).map { $0.end - $0.after } ?? 0
        return region.frame.offsetBy(dx: 0, dy: shift)
    }

    func focusOffset(viewportHeight: CGFloat) -> CGFloat {
        guard let group = readingGroups.filter(\.expanded).max(by: { $0.count < $1.count }) else { return 0 }
        return max(0, min(group.start, group.end - viewportHeight + 4))
    }

    private mutating func addSlice(from top: CGFloat, to bottom: CGFloat, shift: CGFloat) {
        guard top < bottom else { return }
        let source = CGRect(x: 0, y: top, width: size.width, height: bottom - top)
        slices.append(Slice(source: source, destination: source.offsetBy(dx: 0, dy: shift)))
    }

    private struct ReadingGroup {
        let start: CGFloat
        var end: CGFloat
        var count: Int
        let left: CGFloat
        var sourceEnd: CGFloat
        var expanded: Bool
        let vertical: Bool
    }

    private struct Input {
        let position: Int
        let region: TextRegion
        let text: NSAttributedString
        let style: TextAppearance
    }

    private struct Row {
        var regions: [TextRegion]
        var minY: CGFloat
        var maxY: CGFloat
    }

    private static func rows(_ regions: [TextRegion]) -> [Row] {
        let ordered = regions.sorted { ($0.frame.midY, $0.frame.minX, $0.id) < ($1.frame.midY, $1.frame.minX, $1.id) }
        var rows: [Row] = []
        for region in ordered {
            let frame = region.frame
            if var row = rows.last, let first = row.regions.first,
               abs(first.frame.midY - frame.midY) <= min(first.frame.height, frame.height) * 0.52 {
                row.regions.append(region)
                row.minY = min(row.minY, frame.minY)
                row.maxY = max(row.maxY, frame.maxY)
                rows[rows.count - 1] = row
            } else {
                rows.append(Row(regions: [region], minY: frame.minY, maxY: frame.maxY))
            }
        }
        for index in rows.indices {
            rows[index].regions.sort { ($0.frame.minX, $0.id) < ($1.frame.minX, $1.id) }
        }
        return rows
    }
}

extension NSAttributedString {
    var singleLineWidth: CGFloat { ceil(size().width) }

    func wrappedHeight(at width: CGFloat) -> CGFloat {
        let box = boundingRect(with: CGSize(width: max(1, width), height: .greatestFiniteMagnitude),
                               options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        return ceil(box.height) + 2
    }
}
