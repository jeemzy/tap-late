import Foundation

/// Low-resolution luma rows sampled at a common scale across all screenshots.
public struct StitchSignature: Sendable {
    let columns: Int
    let pixels: [UInt8]
    let detail: [Int]
    public var rows: Int { detail.count }

    public init(columns: Int, pixels: [UInt8]) {
        self.columns = max(1, columns)
        self.pixels = pixels
        detail = stride(from: 0, to: pixels.count - pixels.count % self.columns, by: self.columns).map { start in
            let row = pixels[start..<(start + max(1, columns))]
            return Int(row.max() ?? 0) - Int(row.min() ?? 0)
        }
    }

    /// Refine the offset near a coarse match at the scale of the output image.
    public func refinedNextEdge(near firstEdge: Double, in next: Self, near secondEdge: Double, radius: Int) -> Double {
        guard columns == next.columns, rows > 0, next.rows > 0 else { return secondEdge }
        let first = Int((Double(rows) * firstEdge).rounded())
        let second = Int((Double(next.rows) * secondEdge).rounded())
        var best = Double.infinity
        var offset = 0
        for delta in -radius...radius {
            var cost = 0
            var support = 0
            for y in stride(from: -100, through: 100, by: 4) {
                let a = first + y
                let b = second + y + delta
                guard (0..<rows).contains(a), (0..<next.rows).contains(b),
                      max(detail[a], next.detail[b]) >= 22 else { continue }
                cost += distance(a, to: next, b)
                support += 1
            }
            guard support >= 7 else { continue }
            let score = Double(cost) / Double(support)
            if (score, abs(delta)) < (best, abs(offset)) {
                best = score
                offset = delta
            }
        }
        let adjusted = second + offset
        return (0..<next.rows).contains(adjusted) ? Double(adjusted) / Double(next.rows) : secondEdge
    }

    private func value(row: Int, column: Int) -> Int { Int(pixels[row * columns + column]) }

    fileprivate func distance(_ y: Int, to other: Self, _ otherY: Int) -> Int {
        var difference = 0
        let inset = columns / 10
        for x in inset..<(columns - inset) {
            difference += abs(value(row: y, column: x) - other.value(row: otherY, column: x))
        }
        return difference / (columns - 2 * inset)
    }
}

public struct VerticalStitchMatch: Sendable, Equatable {
    public let previousEnd: Int
    public let nextStart: Int
    public let overlap: Int
    public let isReliable: Bool
    fileprivate let weight: Int
}

public struct StitchAnalysis: Sendable {
    private let matches: [[VerticalStitchMatch?]]
    public let proposedOrder: [Int]

    public init(_ signatures: [StitchSignature]) throws {
        // The review picker shares this limit. Exact dynamic programming keeps
        // small sets in order even when a greedy choice would strand a screenshot.
        guard (2...12).contains(signatures.count) else {
            matches = []
            proposedOrder = Array(signatures.indices)
            return
        }
        var matches: [[VerticalStitchMatch?]] = []
        for (index, first) in signatures.enumerated() {
            try Task.checkCancellation()
            matches.append(signatures.enumerated().map { index == $0.offset ? nil : Self.match(first, $0.element) })
        }
        self.matches = matches
        proposedOrder = Self.order(matches)
    }

    public func match(from previous: Int, to next: Int) -> VerticalStitchMatch? {
        guard matches.indices.contains(previous), matches[previous].indices.contains(next) else { return nil }
        return matches[previous][next]
    }

    public func proposedOrder(in selection: [Int]) -> [Int] {
        guard selection.count >= 2, selection.allSatisfy({ matches.indices.contains($0) }) else { return selection }
        let subset = selection.map { previous in selection.map { matches[previous][$0] } }
        return Self.order(subset).map { selection[$0] }
    }

    private struct Alignment {
        let overlap: Int
        let error: Double
        var score: Double { error + 3 / sqrt(Double(overlap)) }
    }

    private static func match(_ first: StitchSignature, _ second: StitchSignature) -> VerticalStitchMatch? {
        guard first.columns == second.columns, min(first.rows, second.rows) >= 24 else { return nil }
        let prefix = chrome(first, second, trailing: false)
        let suffix = chrome(first, second, trailing: true)
        let end = first.rows - suffix
        let smaller = min(end - prefix, second.rows - prefix - suffix)
        let maximum = smaller - max(4, smaller / 15)
        guard maximum >= 12 else { return nil }
        var candidates: [Alignment] = []
        for overlap in 12...maximum {
            var error = 0.0
            var weight = 0.0
            var distinctRows = 0
            let step = max(1, overlap / 35)
            for i in stride(from: 0, to: overlap, by: step) {
                let a = end - overlap + i
                let b = prefix + i
                let contrast = max(first.detail[a], second.detail[b])
                if contrast > 22 { distinctRows += 1 }
                let rowWeight = 0.25 + min(1.0, Double(contrast) / 96)
                error += Double(first.distance(a, to: second, b)) * rowWeight
                weight += rowWeight
            }
            if distinctRows >= 5 { candidates.append(Alignment(overlap: overlap, error: error / weight)) }
        }
        guard let best = candidates.min(by: { $0.score < $1.score }), best.error <= 17 else { return nil }
        let rival = candidates.filter { abs($0.overlap - best.overlap) > 2 }.min { $0.score < $1.score }
        let reliable = best.error <= 12 && (rival?.score ?? .infinity) - best.score >= 2.4
        let half = best.overlap / 2
        let radius = best.overlap / 4
        // Prefer whitespace in the overlap, keeping away from both chrome boundaries.
        let seam = (half - radius...half + radius).min { a, b in
            func cost(_ offset: Int) -> Int {
                let row = prefix + offset
                return second.detail[row - 1] + second.detail[row] + second.detail[row + 1] + abs(offset - half)
            }
            return cost(a) < cost(b)
        } ?? half
        return VerticalStitchMatch(previousEnd: end - best.overlap + seam, nextStart: prefix + seam,
                                   overlap: best.overlap, isReliable: reliable,
                                   weight: reliable ? 1_000 + best.overlap - Int(best.error * 16) : 0)
    }

    private static func chrome(_ first: StitchSignature, _ second: StitchSignature, trailing: Bool) -> Int {
        let limit = min(first.rows, second.rows) / 5
        var lastGood = 0
        var textured = 0
        var misses = 0
        for i in 0..<limit {
            let a = trailing ? first.rows - 1 - i : i
            let b = trailing ? second.rows - 1 - i : i
            if first.distance(a, to: second, b) <= 5 {
                lastGood = i + 1
                misses = 0
                if max(first.detail[a], second.detail[b]) > 25 { textured += 1 }
            } else {
                misses += 1
                if misses >= 3 { break }
            }
        }
        // Identical content all the way through the search window is ambiguous.
        // Leave those rows in play so repeated products compete as alternative joins.
        return textured >= 3 && lastGood < limit - 1 ? lastGood : 0
    }

    private static func order(_ matches: [[VerticalStitchMatch?]]) -> [Int] {
        let n = matches.count
        let states = 1 << n
        var scores = Array(repeating: Int.min, count: states * n)
        var paths = Array(repeating: UInt64.max, count: states * n)
        for i in 0..<n {
            scores[(1 << i) * n + i] = 0
            paths[(1 << i) * n + i] = UInt64(i)
        }
        for mask in 1..<states {
            for tail in 0..<n {
                let position = mask * n + tail
                guard scores[position] != Int.min else { continue }
                for next in 0..<n where mask & (1 << next) == 0 {
                    let destination = (mask | (1 << next)) * n + next
                    let score = scores[position] + (matches[tail][next]?.weight ?? 0)
                    let path = paths[position] << 4 | UInt64(next)
                    if score > scores[destination] || (score == scores[destination] && path < paths[destination]) {
                        scores[destination] = score
                        paths[destination] = path
                    }
                }
            }
        }
        let end = (states - 1) * n
        let best = (end..<(end + n)).max { (scores[$0], UInt64.max - paths[$0]) < (scores[$1], UInt64.max - paths[$1]) } ?? end
        let path = paths[best]
        return (0..<n).reversed().map { Int((path >> ($0 * 4)) & 15) }
    }
}
