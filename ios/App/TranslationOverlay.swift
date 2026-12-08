import UIKit
import TapLateCore

extension TextRegion {
    var frame: CGRect { CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height) }
}

/// The source rectangles always identify the same OCR Regions. Presentation can grow a verified surface.
@MainActor struct TranslationOverlay {
    struct Mask {
        let frame: CGRect
        let color: TextInk
        let labelIDs: Set<String>
    }

    struct Outline {
        let frame: CGRect
        let stroke: TextInk?
        var surrounding: TextInk? = nil
    }

    struct Artwork {
        let regionID: String
        let source: CGRect
        let destination: CGRect
    }

    struct Label {
        let frame: CGRect
        let textFrame: CGRect
        let text: NSAttributedString
        let appearance: TextAppearance
        let radius: CGFloat
        let stroke: TextInk?
        let detailsOnly: Bool
    }

    struct Slice {
        let source: CGRect
        let destination: CGRect
    }

    struct Probes {
        var outline: (CGRect, TextAppearance) -> Outline? = { _, _ in nil }
        var mark: (CGRect, TextInk) -> CGRect? = { _, _ in nil }
        var stretchable: (CGRect) -> Bool = { _ in false }
        var clearFilledControl: (Outline, CGRect, TextInk) -> Bool = { _, _, _ in false }
    }

    private struct Expansion {
        let after: CGFloat
        let height: CGFloat
        let strip: CGRect
    }

    let size: CGSize
    private(set) var labels: [String: Label] = [:]
    private(set) var masks: [Mask] = []
    private(set) var artwork: [Artwork] = []
    private(set) var slices: [Slice] = []
    private var expansions: [Expansion] = []
    private var focus: [(frame: CGRect, count: Int)] = []
    var height: CGFloat { size.height + added }
    private var added: CGFloat { expansions.reduce(0) { $0 + $1.height } }

    init(size: CGSize, regions: [TextRegion], results: [String: RegionTranslation], minimumFont: CGFloat,
         pictureInPicture: Bool = false, compactFont: CGFloat? = nil, appearance: (TextRegion) -> TextAppearance?,
         probes: Probes = Probes(), isClear: (CGRect, TextInk) -> Bool) {
        self.size = size
        let bounds = CGRect(origin: .zero, size: size)
        let anchors = RegionTranslation.anchorIDs(in: results)
        let members = Dictionary(grouping: regions) { anchors[$0.id] ?? $0.id }
        let rows = Self.rows(regions)
        let margin = max(3, size.width * 0.027)

        for row in rows {
            let inputs = row.compactMap { region -> Input? in
                guard let result = results[region.id], let translated = result.translation, !translated.isEmpty,
                      translated != region.rawText, result.kind != .verbatim else { return nil }
                let fallback = compactFont ?? (pictureInPicture && result.kind == .paragraph ? minimumFont * 0.67 : nil)
                return Input(region: region, members: members[region.id] ?? [region], result: result,
                             style: appearance(region) ?? Self.blackOnWhite, minimumFont: minimumFont, compactFont: fallback)
            }
            guard !inputs.isEmpty else { continue }

            let rowReady = row.allSatisfy { results[$0.id] != nil || $0.rawText.range(of: "\\p{Han}", options: .regularExpression) == nil }
            if rowReady, inputs.count >= 3, inputs.allSatisfy({ $0.members.count == 1 }),
               placeSelector(inputs, row: row, regions: regions, margin: margin, pictureInPicture: pictureInPicture,
                             filledButtons: compactFont != nil, probes: probes, isClear: isClear) {
                continue
            }
            for input in inputs {
                let box = input.source
                let region = input.region
                let ids = Set(input.members.map(\.id))
                let other = regions.filter { !ids.contains($0.id) }
                let rowPeers = row.filter { !ids.contains($0.id) }
                let left = rowPeers.filter { $0.frame.midX < box.midX }.map(\.frame.maxX).max()
                let right = rowPeers.filter { $0.frame.midX > box.midX }.map(\.frame.minX).min()
                let leftLimit = left.map { min(box.minX, ($0 + box.minX) / 2 + 1) } ?? min(box.minX, margin)
                let rightLimit = right.map { max(box.maxX, ($0 + box.maxX) / 2 - 1) } ?? max(box.maxX, size.width - margin)
                let nextTop = other.filter { $0.frame.minY >= box.maxY - 0.5 && $0.frame.maxX > leftLimit && $0.frame.minX < rightLimit }
                    .map(\.frame.minY).min() ?? size.height
                let outline = input.members.count == 1 ? probes.outline(box, input.style) : nil
                let centered = input.result.kind == .processingTime || outline != nil ||
                    (input.result.kind != .paragraph && rowPeers.isEmpty && box.width <= size.width * 0.5 &&
                     abs(box.midX - size.width / 2) <= input.minimumFont)
                let align: NSTextAlignment = centered ? .center
                    : (box.minX > size.width * 0.53 && !rowPeers.isEmpty ? .right : .left)

                if let outline, (compactFont == nil || outline.surrounding == nil ||
                                 probes.clearFilledControl(outline, box, input.style.background)),
                   placeOutlined(input, outline: outline, left: leftLimit, right: rightLimit,
                                              nextTop: nextTop, bounds: bounds, other: other, clear: isClear) {
                    continue
                }
                if let inline = inlineFrame(input, left: leftLimit, right: rightLimit, nextTop: nextTop,
                                            alignment: align, other: other, bounds: bounds, clear: isClear) {
                    addLabel(input, frame: inline.0, text: inline.1)
                    continue
                }

                // Only prose may add height by repeating a strip inside its own card.
                if input.isBodyText(in: size.width), (!pictureInPicture || compactFont != nil),
                   let strip = seam(after: box.maxY, before: nextTop, regions: other, probes: probes) {
                    let width = min(box.maxX - box.minX, bounds.maxX - box.minX)
                    let text = input.text(at: compactFont ?? input.minimumFont, alignment: .left)
                    let height = text.wrappedHeight(at: width)
                    let needed = ceil(max(0, box.minY + height + input.minimumFont * 0.35 - strip.midY))
                    let intro = CGRect(x: box.minX, y: box.minY, width: width,
                                       height: max(box.height, strip.midY - box.minY))
                    if needed > 0, fits(intro, around: input.members.map(\.frame), peers: other,
                                        color: input.style.background, clear: isClear) {
                        let shift = offset(at: box.minY)
                        expand(at: strip, amount: needed)
                        erase(input)
                        let frame = CGRect(x: box.minX, y: box.minY + shift, width: width, height: height)
                        labels[region.id] = Label(frame: frame, textFrame: frame, text: text, appearance: input.style,
                                                  radius: 0, stroke: nil, detailsOnly: false)
                        if pictureInPicture { focus.append((frame, input.members.count)) }
                        continue
                    }
                }
                if !pictureInPicture { addDetailsMarker(input, right: rightLimit, bounds: bounds, peers: other, clear: isClear) }
            }
        }
        buildSlices()
    }

    func sourceFrame(_ region: TextRegion) -> CGRect {
        region.frame.offsetBy(dx: 0, dy: offset(at: region.frame.minY))
    }

    func focusOffset(viewportHeight: CGFloat, keepAllVisible: Bool = false) -> CGFloat {
        if keepAllVisible {
            let combined = labels.values.reduce(CGRect.null) { $0.union($1.textFrame) }
            if !combined.isNull, combined.height <= viewportHeight { return max(0, combined.maxY - viewportHeight) }
        }
        guard let group = focus.max(by: { $0.count < $1.count }) else { return 0 }
        return max(0, min(height - viewportHeight, group.frame.minY, group.frame.maxY - viewportHeight + 3))
    }

    func visibleLabels(in viewport: CGRect) -> Set<String> {
        var visible = Set(labels.compactMap { id, label in viewport.contains(label.textFrame) ? id : nil })
        for mask in masks where mask.labelIDs.count > 1 && !mask.labelIDs.isSubset(of: visible) {
            visible.subtract(mask.labelIDs)
        }
        return visible
    }

    private func inlineFrame(_ input: Input, left: CGFloat, right: CGFloat, nextTop: CGFloat,
                             alignment: NSTextAlignment, other: [TextRegion], bounds: CGRect,
                             clear: (CGRect, TextInk) -> Bool) -> (CGRect, NSAttributedString)? {
        let source = input.source
        // Vision's rectangle can exclude antialiasing just outside the glyphs.
        // Leave the peer checks in place when allowing this narrow fringe.
        let fringe = input.compactFont.map { min($0 / 12, input.region.frame.height * 0.1) } ?? 0
        let sourceFrames = input.members.map { $0.frame.insetBy(dx: -fringe, dy: -fringe) }
        let prose = input.isBodyText(in: bounds.width) || input.result.kind == .processingTime
        // Wide text already has a usable column, which may have subtle field borders.
        let keepColumn = prose || source.width >= bounds.width * 0.62
        for font in input.sizes {
            let text = input.text(at: font, alignment: alignment)
            let desired = keepColumn ? source.width : max(source.width, text.singleLineWidth + 2)
            let wide = min(right - left, desired)
            let widths = [wide, max(source.width, (wide + source.width) / 2), source.width]
            for width in widths where width > 1 {
                let origin = alignment == .right ? source.maxX - width
                    : (alignment == .center ? source.midX - width / 2 : source.minX)
                let x = min(max(origin, left), right - width)
                let height = max(source.height, text.wrappedHeight(at: width))
                let rise = height - source.height
                guard prose || rise <= font * 1.7 else { continue }
                let bottom = min(bounds.maxY, max(source.maxY, nextTop - 1))
                let previous = other.filter { $0.frame.maxY <= source.minY && $0.frame.maxX > x && $0.frame.minX < x + width }
                    .map(\.frame.maxY).max().map { $0 + 1 } ?? bounds.minY
                // A two-line control remains aligned to its original center when
                // a neighboring icon limits width and the row below limits height.
                let centered = max(previous, min(source.midY - height / 2, bottom - height))
                let origins = prose || abs(centered - source.minY) < 0.1 ? [source.minY] : [source.minY, centered]
                for y in origins where y >= bounds.minY && y + height <= bottom + 0.001 {
                    let candidate = CGRect(x: x, y: y, width: width, height: height)
                    if fits(candidate, around: sourceFrames, peers: other, color: input.style.background, clear: clear) {
                        return (candidate, text)
                    }
                }
            }
        }
        return nil
    }

    private mutating func placeOutlined(_ input: Input, outline: Outline, left: CGFloat, right: CGFloat, nextTop: CGFloat,
                                        bounds: CGRect, other: [TextRegion], clear: (CGRect, TextInk) -> Bool) -> Bool {
        let source = input.source
        // Discard implausible detections instead of covering neighboring controls.
        guard outline.frame.contains(source), outline.frame.width < size.width * 0.65,
              outline.frame.height < source.height * 2.7 else { return false }
        let pad = max(3, input.minimumFont * 0.22)
        let original = outline.frame.insetBy(dx: -1, dy: -1).intersection(bounds)
        let trailing = source.midX >= size.width / 2
        for font in input.sizes {
            let text = input.text(at: font, alignment: .center)
            let maxWidth = min(right, bounds.maxX) - max(left, bounds.minX)
            let widths = [outline.frame.width, min(maxWidth, max(outline.frame.width, text.singleLineWidth + pad * 2))]
            for width in widths where width >= outline.frame.width - 0.001 && width > pad * 2 {
                let height = max(outline.frame.height, text.wrappedHeight(at: width - pad * 2) + pad * 2)
                guard height <= outline.frame.height + source.height * 1.25 else { continue }
                let x = trailing ? outline.frame.maxX - width : outline.frame.minX
                let frame = CGRect(x: x, y: outline.frame.midY - height / 2, width: width, height: height)
                guard bounds.contains(frame), frame.maxY < max(nextTop, outline.frame.maxY + 1),
                      fits(frame, around: [original], peers: other,
                           color: outline.surrounding ?? input.style.background, clear: clear) else { continue }
                masks.append(.init(frame: original.offsetBy(dx: 0, dy: offset(at: source.minY)),
                                   color: outline.surrounding ?? input.style.background, labelIDs: [input.region.id]))
                addLabel(input, frame: frame, text: text, padding: pad, radius: height * 0.5, stroke: outline.stroke)
                return true
            }
        }
        return false
    }

    private mutating func placeSelector(_ inputs: [Input], row: [TextRegion], regions: [TextRegion],
                                        margin: CGFloat, pictureInPicture: Bool, filledButtons: Bool, probes: Probes,
                                        isClear: (CGRect, TextInk) -> Bool) -> Bool {
        let memberIDs = Set(inputs.map(\.region.id))
        let peers = regions.filter { !memberIDs.contains($0.id) }
        let scale = inputs.map(\.source.height).max() ?? 1
        let source = inputs.reduce(CGRect.null) { $0.union($1.source) }
        guard source.width >= size.width * 0.42, inputs.allSatisfy({ $0.source.height > 0 && $0.source.height <= scale }),
              !row.contains(where: { !memberIDs.contains($0.id) && $0.frame.intersects(source) }) else { return false }
        let leftEdge = row.filter { !memberIDs.contains($0.id) && $0.frame.maxX <= source.minX }.map(\.frame.maxX).max() ?? 0
        let rightEdge = row.filter { !memberIDs.contains($0.id) && $0.frame.minX >= source.maxX }.map(\.frame.minX).min() ?? size.width
        let available = rightEdge - leftEdge - 2 * margin
        guard available > inputs[0].minimumFont * 8 else { return false }
        let surfaces = inputs.map { probes.outline($0.source, $0.style) }
        let fills = surfaces.compactMap { surface in surface.flatMap { $0.stroke == nil ? $0.surrounding : nil } }
        let surrounding = fills.first
        let filledRow = filledButtons && fills.count == inputs.count && zip(surfaces, inputs).allSatisfy { surface, input in
            guard let surface, let outside = surface.surrounding, let surrounding,
                  outside.distanceSquared(to: surrounding) <= 24 * 24,
                  surface.frame.width < available * 0.6,
                  surface.frame.height <= input.source.height * 2.7,
                  !inputs.contains(where: { $0.region.id != input.region.id && surface.frame.intersects($0.source) }) else { return false }
            return probes.clearFilledControl(surface, input.source, input.style.background)
        }
        let commonBackground = inputs.map(\.style.background).max { a, b in
            inputs.filter { $0.style.background == a }.count < inputs.filter { $0.style.background == b }.count
        } ?? Self.blackOnWhite.background
        let background = filledRow ? surrounding ?? commonBackground : commonBackground
        let icons = inputs.enumerated().map { index, input -> CGRect? in
            guard !filledRow else { return nil }
            let box = input.source
            let previous = index > 0 ? inputs[index - 1].source.maxX : leftEdge
            let start = max(previous + 1, box.minX - scale * 2.6)
            let height = min(scale * 2, size.height - max(0, box.midY - scale))
            let left = CGRect(x: start, y: max(0, box.midY - scale), width: box.minX - start - 1, height: height)
            let above = CGRect(x: box.midX - scale, y: max(0, box.minY - scale * 2.3),
                               width: 2 * scale, height: min(box.minY, scale * 2.3) - 1)
            for area in [left, above] where area.width >= 5 && area.height >= 5 &&
                !regions.contains(where: { $0.frame.intersects(area) }) {
                if let icon = probes.mark(area, background) { return icon.insetBy(dx: -1, dy: -1) }
            }
            return nil
        }
        let dense = inputs.count >= 4
        guard filledRow || dense || icons.allSatisfy({ $0 != nil }) else { return false }
        // Rebuild only when at least one label needs the extra space.
        if inputs.allSatisfy({ $0.text(at: $0.minimumFont, alignment: .center).singleLineWidth <= $0.source.width }) {
            return false
        }
        let decoration = icons.compactMap { $0 } + surfaces.compactMap { $0?.frame }
        let groupBounds = decoration.reduce(source) { $0.union($1) }
        let original = groupBounds.insetBy(dx: -scale * 0.30, dy: -scale * 0.26)
            .intersection(CGRect(origin: .zero, size: size))
        let knownInk = inputs.map { $0.source.insetBy(dx: -scale * 0.24, dy: -scale * 0.2) } + decoration
        guard !peers.contains(where: { $0.frame.intersects(original) }),
              Self.subtract(knownInk, from: original).allSatisfy({ isClear($0, background) }) else { return false }

        let minimum = inputs.map { filledRow ? $0.compactFont ?? $0.minimumFont : $0.minimumFont }.max() ?? scale
        let spacing = max(3, minimum * 0.33)
        let iconSide = icons.contains { $0 != nil } ? minimum * 1.20 : 0
        let texts = inputs.map { $0.text(at: minimum, alignment: .center) }
        let maxColumns = min(inputs.count, max(2, Int(available / (minimum * 4.5))))
        let columns = (2...maxColumns).reversed().first { cols in
            let width = (available - CGFloat(cols - 1) * spacing) / CGFloat(cols) - 2 * spacing - iconSide
            return width > minimum * 3 && texts.allSatisfy { $0.wrappedHeight(at: width) <= minimum * 2.65 + 2 }
        } ?? 2
        let cellWidth = (available - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let textWidth = cellWidth - 2 * spacing - iconSide
        guard textWidth > minimum * 3 else { return false }
        let cellHeight = ceil(max(iconSide, texts.map { $0.wrappedHeight(at: textWidth) }.max() ?? minimum) + 2 * spacing)
        let count = (inputs.count + columns - 1) / columns
        let totalHeight = CGFloat(count) * cellHeight + CGFloat(count - 1) * spacing + 2 * spacing
        let top = original.minY
        let next = peers.filter { $0.frame.minY >= original.maxY - 1 && $0.frame.maxX > leftEdge && $0.frame.minX < rightEdge }
            .map(\.frame.minY).min() ?? size.height
        let target = CGRect(x: leftEdge + margin, y: top, width: available, height: totalHeight)
        let addedHeight: CGFloat
        var strip: CGRect?
        if target.maxY > next - 1 {
            strip = seam(after: original.maxY, before: next, regions: peers, probes: probes)
            guard let strip else { return false }
            addedHeight = ceil(target.maxY - strip.midY + spacing)
        } else {
            addedHeight = 0
        }
        let sourcePart = CGRect(x: target.minX, y: top, width: target.width,
                                height: max(1, min(target.maxY, strip?.midY ?? target.maxY) - top))
        guard fits(sourcePart, around: [original], peers: peers, color: background, clear: isClear) else { return false }
        let shift = offset(at: top)
        if let strip { expand(at: strip, amount: addedHeight) }
        masks.append(Mask(frame: original.offsetBy(dx: 0, dy: shift), color: background, labelIDs: memberIDs))
        masks.append(Mask(frame: target.offsetBy(dx: 0, dy: shift), color: background, labelIDs: memberIDs))
        for (index, input) in inputs.enumerated() {
            let x = target.minX + CGFloat(index % columns) * (cellWidth + spacing)
            let y = top + shift + spacing + CGFloat(index / columns) * (cellHeight + spacing)
            let frame = CGRect(x: x, y: y, width: cellWidth, height: cellHeight)
            if let icon = icons[index] {
                let scale = min((iconSide - 3) / icon.width, (iconSide - 3) / icon.height)
                let iconSize = CGSize(width: icon.width * scale, height: icon.height * scale)
                artwork.append(Artwork(regionID: input.region.id, source: icon, destination: CGRect(x: frame.minX + spacing, y: frame.midY - iconSize.height / 2,
                                                                          width: iconSize.width, height: iconSize.height)))
            }
            let textFrame = CGRect(x: x + spacing + iconSide, y: y + spacing, width: textWidth, height: cellHeight - 2 * spacing)
            labels[input.region.id] = Label(frame: frame, textFrame: textFrame, text: texts[index], appearance: input.style,
                                             radius: spacing, stroke: surfaces[index]?.stroke, detailsOnly: false)
        }
        if pictureInPicture { focus.append((target.offsetBy(dx: 0, dy: shift), inputs.count)) }
        return true
    }

    private mutating func addDetailsMarker(_ input: Input, right: CGFloat, bounds: CGRect, peers: [TextRegion],
                                           clear: (CGRect, TextInk) -> Bool) {
        let frame = input.source
        let font = input.minimumFont
        let mark = CGRect(x: frame.maxX + 3, y: frame.midY - font * 0.69, width: font * 2.1, height: font * 1.38)
        guard mark.maxX <= right, bounds.contains(mark),
              fits(mark, around: [], peers: peers, color: Self.blackOnWhite.background, clear: clear) else { return }
        let paint = mark.offsetBy(dx: 0, dy: offset(at: frame.minY))
        let text = OverlayTextLabel.text(.init(source: nil, translation: "EN"), font: .systemFont(ofSize: font, weight: .semibold),
                                         foreground: Self.blackOnWhite.foreground)
        labels[input.region.id] = Label(frame: paint, textFrame: paint, text: text, appearance: Self.blackOnWhite,
                                         radius: 3, stroke: .init(red: 150, green: 150, blue: 150), detailsOnly: true)
    }

    private mutating func addLabel(_ input: Input, frame: CGRect, text: NSAttributedString, padding: CGFloat = 0,
                                   radius: CGFloat = 0, stroke: TextInk? = nil) {
        erase(input)
        let paint = frame.offsetBy(dx: 0, dy: offset(at: input.source.minY))
        labels[input.region.id] = Label(frame: paint, textFrame: paint.insetBy(dx: padding, dy: padding), text: text,
                                         appearance: input.style, radius: radius, stroke: stroke, detailsOnly: false)
    }

    private mutating func erase(_ input: Input) {
        for region in input.members {
            masks.append(Mask(frame: sourceFrame(region), color: region.appearance?.background ?? input.style.background,
                              labelIDs: [input.region.id]))
        }
    }

    private func seam(after bottom: CGFloat, before next: CGFloat, regions: [TextRegion], probes: Probes) -> CGRect? {
        let start = max(2, Int(ceil(bottom + 2)))
        let end = min(Int(size.height) - 2, Int(floor(next - 2)), start + max(14, Int(size.width * 0.095)))
        guard end >= start else { return nil }
        for y in stride(from: start, through: end, by: 2) {
            let strip = CGRect(x: 0, y: CGFloat(y - 2), width: size.width, height: 4)
            if !regions.contains(where: { $0.frame.intersects(strip) }), probes.stretchable(strip) {
                return CGRect(x: 0, y: CGFloat(y), width: size.width, height: 1)
            }
        }
        return nil
    }

    private mutating func expand(at strip: CGRect, amount: CGFloat) {
        guard amount > 0 else { return }
        let index = expansions.firstIndex(where: { $0.after == strip.minY })
        if let index {
            let previous = expansions[index]
            expansions[index] = Expansion(after: previous.after, height: previous.height + amount, strip: previous.strip)
        } else {
            expansions.append(Expansion(after: strip.minY, height: amount, strip: strip))
            expansions.sort { $0.after < $1.after }
        }
    }

    private func offset(at y: CGFloat) -> CGFloat {
        expansions.prefix { $0.after <= y }.reduce(0) { $0 + $1.height }
    }

    private mutating func buildSlices() {
        var y: CGFloat = 0
        var shift: CGFloat = 0
        for expansion in expansions {
            if y < expansion.after {
                let rect = CGRect(x: 0, y: y, width: size.width, height: expansion.after - y)
                slices.append(Slice(source: rect, destination: rect.offsetBy(dx: 0, dy: shift)))
            }
            let filler = CGRect(x: 0, y: expansion.after + shift, width: size.width, height: expansion.height)
            slices.append(Slice(source: expansion.strip, destination: filler))
            y = expansion.after
            shift += expansion.height
        }
        if y < size.height {
            let rect = CGRect(x: 0, y: y, width: size.width, height: size.height - y)
            slices.append(Slice(source: rect, destination: rect.offsetBy(dx: 0, dy: shift)))
        }
    }

    private func fits(_ frame: CGRect, around sources: [CGRect], peers: [TextRegion], color: TextInk,
                      clear: (CGRect, TextInk) -> Bool) -> Bool {
        guard !peers.contains(where: { !$0.frame.intersection(frame).isEmpty }) else { return false }
        return Self.subtract(sources, from: frame).allSatisfy { clear($0, color) }
    }

    private static func subtract(_ masks: [CGRect], from frame: CGRect) -> [CGRect] {
        masks.reduce([frame]) { parts, mask in
            parts.flatMap { part -> [CGRect] in
                let intersect = part.intersection(mask)
                guard !intersect.isEmpty else { return [part] }
                return [
                    CGRect(x: part.minX, y: part.minY, width: part.width, height: intersect.minY - part.minY),
                    CGRect(x: part.minX, y: intersect.maxY, width: part.width, height: part.maxY - intersect.maxY),
                    CGRect(x: part.minX, y: intersect.minY, width: intersect.minX - part.minX, height: intersect.height),
                    CGRect(x: intersect.maxX, y: intersect.minY, width: part.maxX - intersect.maxX, height: intersect.height),
                ].filter { $0.width >= 0.75 && $0.height >= 0.75 }
            }
        }
    }

    @MainActor private struct Input {
        let region: TextRegion
        let members: [TextRegion]
        let result: RegionTranslation
        let style: TextAppearance
        let minimumFont: CGFloat
        let compactFont: CGFloat?

        var source: CGRect { members.reduce(CGRect.null) { $0.union($1.frame) } }
        func isBodyText(in width: CGFloat) -> Bool {
            result.kind == .paragraph || (compactFont != nil && source.width >= width * 0.62 && region.rawText.count >= 14)
        }

        var sizes: [CGFloat] {
            let reference = UIFont.systemFont(ofSize: 20, weight: .medium)
            let preferred = max(minimumFont, 20 * max(1, region.frame.height - 2) / reference.lineHeight * 0.93)
            var sizes = preferred > minimumFont + 0.5 ? [preferred, minimumFont] : [minimumFont]
            if let compactFont, compactFont < minimumFont { sizes.append(compactFont) }
            return sizes
        }

        func text(at size: CGFloat, alignment: NSTextAlignment) -> NSAttributedString {
            OverlayTextLabel.text(result, font: .systemFont(ofSize: size, weight: result.kind == .paragraph ? .regular : .medium),
                                  foreground: style.foreground, background: style.background, alignment: alignment)
        }
    }

    private static let blackOnWhite = TextAppearance(background: .init(red: 255, green: 255, blue: 255),
                                                     foreground: .init(red: 25, green: 25, blue: 25))

    private static func rows(_ regions: [TextRegion]) -> [[TextRegion]] {
        let ordered = regions.sorted { ($0.frame.midY, $0.frame.minX, $0.id) < ($1.frame.midY, $1.frame.minX, $1.id) }
        var rows: [[TextRegion]] = []
        for region in ordered {
            if let first = rows.last?.first,
               abs(first.frame.midY - region.frame.midY) <= min(first.frame.height, region.frame.height) * 0.52 {
                rows[rows.count - 1].append(region)
            } else {
                rows.append([region])
            }
        }
        return rows.map { $0.sorted { ($0.frame.minX, $0.id) < ($1.frame.minX, $1.id) } }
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
