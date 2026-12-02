import UIKit

@MainActor struct ScreenshotPage {
    struct Tile {
        let frame: CGRect
        let image: UIImage?
        let url: URL?
    }

    let size: CGSize
    let tiles: [Tile]
    var stitched: Bool { tiles.first?.url != nil }

    init(image: UIImage) {
        size = image.size
        tiles = [Tile(frame: CGRect(origin: .zero, size: size), image: image, url: nil)]
    }

    init(width: Int, heights: [Int], urls: [URL]) {
        var top = 0
        tiles = zip(heights, urls).map { height, url in
            defer { top += height }
            return Tile(frame: CGRect(x: 0, y: top, width: width, height: height), image: nil, url: url)
        }
        size = CGSize(width: width, height: top)
    }

    func tileImage(_ index: Int) -> UIImage? {
        let tile = tiles[index]
        return tile.image ?? tile.url.flatMap { UIImage(contentsOfFile: $0.path) }
    }
}

@MainActor final class ScreenshotBackdrop: UIView {
    struct Piece {
        let tile: Int
        let source: CGRect
        let destination: CGRect
    }

    private let page: ScreenshotPage
    private var pieces: [Piece] = []
    private var visibleLayers: [Int: CALayer] = [:]
    private var visibleImages: [Int: UIImage] = [:]

    init(page: ScreenshotPage) {
        self.page = page
        super.init(frame: CGRect(origin: .zero, size: page.size))
        isUserInteractionEnabled = false
        backgroundColor = .systemBackground
        setSlices([.init(source: bounds, destination: bounds)])
    }

    required init?(coder: NSCoder) { nil }

    func setSlices(_ slices: [TranslationOverlay.Slice]) {
        for layer in visibleLayers.values { layer.removeFromSuperlayer() }
        visibleLayers.removeAll()
        pieces = []
        var firstTile = 0
        for slice in slices {
            while firstTile < page.tiles.count, page.tiles[firstTile].frame.maxY <= slice.source.minY { firstTile += 1 }
            for index in firstTile..<page.tiles.count {
                let tile = page.tiles[index]
                if tile.frame.minY >= slice.source.maxY { break }
                let rect = tile.frame.intersection(slice.source)
                guard !rect.isEmpty else { continue }
                pieces.append(Piece(tile: index, source: rect.offsetBy(dx: 0, dy: -tile.frame.minY),
                                    destination: rect.offsetBy(dx: 0, dy: slice.destination.minY - slice.source.minY)))
            }
        }
    }

    func show(_ rect: CGRect) {
        let visible = rect.insetBy(dx: 0, dy: min(750, rect.height))
        var lower = 0
        var upper = pieces.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if pieces[middle].destination.maxY <= visible.minY { lower = middle + 1 }
            else { upper = middle }
        }
        let wanted = Set(pieces.indices.dropFirst(lower).prefix { pieces[$0].destination.minY < visible.maxY })
        let tiles = Set(wanted.map { pieces[$0].tile })
        visibleImages = visibleImages.filter { tiles.contains($0.key) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for index in Array(visibleLayers.keys) where !wanted.contains(index) {
            visibleLayers.removeValue(forKey: index)?.removeFromSuperlayer()
        }
        for index in wanted where visibleLayers[index] == nil {
            let piece = pieces[index]
            guard let image = visibleImages[piece.tile] ?? page.tileImage(piece.tile),
                  let pixels = image.cgImage else { continue }
            visibleImages[piece.tile] = image
            let tile = page.tiles[piece.tile].frame
            let part = CALayer()
            part.contents = pixels
            part.contentsRect = CGRect(x: 0, y: piece.source.minY / tile.height,
                                       width: 1, height: piece.source.height / tile.height)
            part.frame = piece.destination
            part.contentsGravity = .resize
            layer.addSublayer(part)
            visibleLayers[index] = part
        }
    }
}
