import Testing
@testable import TapLateCore

struct StitchMatchingTests {
    private func signature(_ content: [Int], header: Int = 0, footer: Int = 0) -> StitchSignature {
        let rows = Array(repeating: -1, count: header) + content + Array(repeating: -2, count: footer)
        return StitchSignature(columns: 16, pixels: rows.flatMap { row in
            (0..<16).map { x in UInt8(truncatingIfNeeded: row * row * 17 + x * row * 13 + x * x * 5) }
        })
    }

    @Test func reversedPicksAreProposedInVisualOrderAndStickyBarsAreCut() throws {
        let first = signature(Array(0..<93), header: 9, footer: 8)
        let second = signature(Array(53..<146), header: 9, footer: 8)
        let third = signature(Array(111..<204), header: 9, footer: 8)
        let results = try StitchAnalysis([third, second, first])
        #expect(results.proposedOrder == [2, 1, 0])
        let firstJoin = try #require(results.match(from: 2, to: 1))
        #expect(firstJoin.isReliable)
        #expect(firstJoin.overlap == 40)
        #expect(firstJoin.previousEnd < first.rows - 8)
        #expect(firstJoin.nextStart > 9)
        #expect(firstJoin.previousEnd - firstJoin.nextStart == 53)
        let secondJoin = try #require(results.match(from: 1, to: 0))
        #expect(secondJoin.isReliable)
        #expect(secondJoin.previousEnd - secondJoin.nextStart == 58)
    }

    @Test func repeatedProductsAndBlankPagesDoNotSilentlyChooseAJoin() throws {
        let repeated = Array(0..<14)
        let content = Array(repeating: repeated, count: 6).flatMap { $0 }
        let analysis = try StitchAnalysis([signature(content), signature(content)])
        #expect(analysis.match(from: 0, to: 1)?.isReliable != true)
        #expect(analysis.proposedOrder == [0, 1])
        let flat = StitchSignature(columns: 16, pixels: Array(repeating: 255, count: 16 * 85))
        #expect(try StitchAnalysis([flat, flat]).match(from: 0, to: 1)?.isReliable != true)
    }
}
