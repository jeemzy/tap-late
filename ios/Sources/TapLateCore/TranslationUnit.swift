import Foundation

/// A request uses whole-page reading order. Its constituent OCR Regions remain unchanged.
public struct TranslationUnit: Equatable, Sendable {
    public enum Kind: String, Codable, Sendable, Hashable {
        case label, paragraph, processingTime, verbatim
    }

    public let regions: [TextRegion]
    public let kind: Kind
    public var id: String { regions[0].id }
    public var regionIDs: [String] { regions.map(\.id) }

    public var source: String {
        regions.map { $0.rawText.trimmingCharacters(in: .whitespacesAndNewlines) }
            .reduce("") { text, line in
                guard let last = text.last, let first = line.first else { return text + line }
                return text + (last.isASCII && first.isASCII && last.isLetter && first.isLetter ? " " : "") + line
            }
    }

    public var requestRegion: TextRegion {
        let first = regions[0]
        if regions.count == 1 { return first }
        let style = first.appearance.map { TextAppearance(background: $0.background, foreground: $0.foreground) }
        return TextRegion(id: first.id, rawText: source, confidence: first.confidence,
                          rect: first.rect, appearance: style)
    }

    public init(_ region: TextRegion) { self.init(regions: [region], kind: .label) }

    private init(regions: [TextRegion], kind: Kind) {
        self.regions = regions
        self.kind = kind
    }

    public var fixedTranslation: String? {
        if kind == .verbatim { return regions[0].rawText }
        if kind == .processingTime,
           let expression = try? NSRegularExpression(pattern: Self.workingHours),
           let match = expression.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
           let first = Range(match.range(at: 1), in: source), let last = Range(match.range(at: 2), in: source) {
            return "Standard processing time: \(source[first])–\(source[last]) working hours"
        }
        let label = source.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.interfaceTerms[label]
    }

    public static func grouped(_ regions: [TextRegion], width: Double, height: Double, includesStatusBar: Bool = true) -> [Self] {
        let ordered = regions.sorted { ($0.rect.y, $0.rect.x, $0.id) < ($1.rect.y, $1.rect.x, $1.id) }
        let chrome = includesStatusBar ? statusIDs(ordered, width: width, height: height) : []
        var consumed: Set<String> = []
        var units: [Self] = []
        for (index, current) in ordered.enumerated() where !consumed.contains(current.id) {
            if chrome.contains(current.id) || protected(current.rawText) {
                units.append(Self(regions: [current], kind: .verbatim))
                continue
            }
            if current.rawText.range(of: #"(处理时长|处理时间)"#, options: .regularExpression) != nil,
               let next = ordered.dropFirst(index + 1).first(where: {
                   !consumed.contains($0.id) && closeBelow(current, $0, center: true) &&
                   $0.rawText.range(of: workingHours, options: .regularExpression) != nil
               }) {
                consumed.insert(next.id)
                units.append(Self(regions: [current, next], kind: .processingTime))
                continue
            }
            if current.rawText.range(of: #"(处理时长|处理时间)"#, options: .regularExpression) != nil,
               current.rawText.range(of: workingHours, options: .regularExpression) != nil {
                units.append(Self(regions: [current], kind: .processingTime))
                continue
            }
            var paragraph = [current]
            var line = current
            var start = index + 1
            while paragraph.count < 12, prose(line, continuation: paragraph.count > 1),
                  let last = line.rawText.trimmingCharacters(in: .whitespacesAndNewlines).last,
                  !"。！？!?；;：:".contains(last) {
                let possible = ordered.indices.dropFirst(start).prefix(while: {
                    ordered[$0].rect.y <= line.rect.y + 2.1 * line.rect.height
                })
                let candidates = possible.filter { idx in
                    let next = ordered[idx]
                    guard !consumed.contains(next.id), !chrome.contains(next.id),
                          closeBelow(line, next, center: false), sameInk(line.appearance, next.appearance) else { return false }
                    return prose(next, continuation: true) ||
                        (paragraph.count > 1 && shortSentenceEnding(next))
                }
                guard candidates.count == 1, let nextIndex = candidates.first else { break }
                let next = ordered[nextIndex]
                consumed.insert(next.id)
                paragraph.append(next)
                line = next
                start = nextIndex + 1
            }
            units.append(Self(regions: paragraph, kind: paragraph.count > 1 ? .paragraph : .label))
        }
        return units
    }

    private static let workingHours = #"([0-9]+)\s*[-–—－至到]\s*([0-9]+)\s*(?:个)?(?:工作小时|工时|小时)(?:内)?"#

    private static let interfaceTerms: [String: String] = [
        "官方资讯": "Official updates", "官方信息": "Official updates", "新手指引": "Getting started",
        "限制物品": "Restricted items", "首选渠道": "Preferred shipping method", "请选择发货渠道": "Choose a shipping method",
        "打包要求/备注": "Packing instructions / notes", "打包要求／备注": "Packing instructions / notes",
        "提交打包": "Submit packing request", "温馨提示": "Packing reminder", "默认": "Default",
        "海运": "Sea transport", "空运": "Air transport", "铁路运输": "Railway shipping",
        "卡塔尔航空": "Qatar Airways", "回中国": "Back to China"
    ]

    private static func closeBelow(_ a: TextRegion, _ b: TextRegion, center: Bool) -> Bool {
        let first = a.rect, second = b.rect
        let scale = min(first.height, second.height)
        let gap = second.y - first.y - first.height
        guard scale > 0, second.y - first.y >= first.height * 0.71,
              gap <= scale * 0.84, max(first.height, second.height) <= scale * 1.4 else { return false }
        if center {
            return abs(first.x + first.width / 2 - second.x - second.width / 2) <= scale
        }
        return abs(first.x - second.x) <= scale * 0.52 && second.width <= first.width + scale * 1.1
    }

    private static func prose(_ region: TextRegion, continuation: Bool = false) -> Bool {
        let text = region.rawText
        let han = text.unicodeScalars.count { (0x3400...0x9fff).contains($0.value) }
        return han >= (continuation ? 7 : 9) && region.rect.width >= region.rect.height * (continuation ? 5 : 8) &&
            !protected(text) && interfaceTerms[text] == nil && !PriceAmount.candidates(in: text).contains { $0.detected != nil }
    }

    private static func shortSentenceEnding(_ region: TextRegion) -> Bool {
        let text = region.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        return region.rect.width <= region.rect.height * 7 &&
            text.range(of: #"\A\p{Han}{1,6}[。！？!?.]\z"#, options: .regularExpression) != nil
    }

    private static func protected(_ text: String) -> Bool {
        text.range(of: #"(?:\+\d[\d ()-]{7,}|https?://|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]+|(?:订单号|运单号|包裹号|邮编)\s*[:：]?\s*[A-Z0-9-]{4,}|(?:街|路|号).{0,14}\d+(?:室|楼|栋)|(?:波兰|省|市).{0,8}\b[A-Z][a-z]+\s+[A-Z][a-z]+)"#,
                   options: .regularExpression) != nil
    }

    private static func sameInk(_ a: TextAppearance?, _ b: TextAppearance?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        func close(_ a: TextInk, _ b: TextInk) -> Bool {
            max(abs(Int(a.red) - Int(b.red)), abs(Int(a.green) - Int(b.green)), abs(Int(a.blue) - Int(b.blue))) <= 37
        }
        return close(a.foreground, b.foreground) && close(a.background, b.background)
    }

    private static func statusIDs(_ regions: [TextRegion], width: Double, height: Double) -> Set<String> {
        guard height > width * 1.2, let time = regions.first(where: {
            $0.rect.y < min(height * 0.075, width * 0.17) && $0.rect.x < width * 0.35 &&
            $0.rawText.range(of: #"\A[0-2]?\d[:：][0-5]\d(?:\s*(?:元|日元))?\z"#, options: .regularExpression) != nil
        }) else { return [] }
        let sameBaseline = regions.filter { abs($0.rect.y + $0.rect.height / 2 - time.rect.y - time.rect.height / 2) <= time.rect.height * 0.48 }
        guard sameBaseline.contains(where: {
            $0.rect.x >= width * 0.78 && $0.rect.width < width * 0.16 &&
            $0.rawText.range(of: #"^\d{1,3}%?$"#, options: .regularExpression) != nil
        }) else { return [] }
        return Set(sameBaseline.filter { $0.rect.width < width * 0.22 }.map(\.id))
    }
}
