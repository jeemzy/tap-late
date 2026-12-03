import ImageIO
import SwiftUI
import TapLateCore

struct ScreenshotCanvas: UIViewRepresentable {
    let page: ScreenshotPage
    let regions: [TextRegion]
    let results: [String: RegionTranslation]
    let translated: Bool
    let selectedID: String?
    let coveredHeight: CGFloat
    let coveredTopHeight: CGFloat
    let onSelect: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> CanvasScrollView {
        let scroll = CanvasScrollView()
        scroll.delegate = context.coordinator
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.accessibilityIdentifier = "screenshot-canvas"
        scroll.alwaysBounceVertical = true
        context.coordinator.scroll = scroll
        let canvas = UIView(frame: CGRect(origin: .zero, size: page.size))
        let backdrop = ScreenshotBackdrop(page: page)
        canvas.addSubview(backdrop)
        scroll.addSubview(canvas)
        scroll.contentSize = page.size
        context.coordinator.canvas = canvas
        context.coordinator.backdrop = backdrop
        context.coordinator.fitWidth = page.stitched
        context.coordinator.sourceHeight = page.size.height
        scroll.onLayout = { [weak coordinator = context.coordinator] in
            coordinator?.fitIfNeeded()
            coordinator?.refreshBackdrop()
        }
        return scroll
    }

    func updateUIView(_ scroll: CanvasScrollView, context: Context) {
        let c = context.coordinator
        c.onSelect = onSelect
        c.coveredHeight = coveredHeight
        c.coveredTopHeight = coveredTopHeight
        c.updateLayout(page: page, regions: regions, results: results, translated: translated)
        let ids = Set(regions.map(\.id))
        for id in Array(c.buttons.keys) where !ids.contains(id) {
            c.buttons.removeValue(forKey: id)?.removeFromSuperview()
        }
        for region in regions {
            let button: OverlayButton
            if let existing = c.buttons[region.id] { button = existing }
            else {
                button = OverlayButton()
                button.isAccessibilityElement = true
                button.accessibilityIdentifier = "region-" + region.id
                button.addAction(UIAction { [weak c] _ in c?.onSelect?(region.id) }, for: .touchUpInside)
                c.canvas?.addSubview(button)
                c.buttons[region.id] = button
            }
            let anchor = c.anchors[region.id] ?? region.id
            let label = c.layout?.labels[region.id]
            let source = c.layout?.sourceFrame(region) ?? region.frame
            button.isHidden = translated && anchor != region.id && c.layout?.labels[anchor]?.detailsOnly == false
            button.frame = label.map { $0.detailsOnly ? $0.frame.union(source) : $0.frame } ?? source
            if let label {
                button.decoration.frame = label.frame.offsetBy(dx: -button.frame.minX, dy: -button.frame.minY)
                button.decoration.backgroundColor = label.appearance.background.uiColor
                button.decoration.layer.cornerRadius = label.radius
                button.decoration.layer.borderWidth = label.stroke == nil ? 0 : max(1, label.frame.height * 0.045)
                button.decoration.layer.borderColor = label.stroke?.uiColor.cgColor
                button.overlay.frame = label.textFrame.offsetBy(dx: -button.frame.minX, dy: -button.frame.minY)
            }
            button.decoration.isHidden = label == nil
            button.overlay.display(label?.text)
            if let (icon, frame) = c.artwork[region.id] {
                button.artwork.image = icon
                button.artwork.frame = frame.offsetBy(dx: -button.frame.minX, dy: -button.frame.minY)
            } else {
                button.artwork.image = nil
            }
            let selected = translated ? selectedID.map { c.anchors[$0] ?? $0 } == region.id : selectedID == region.id
            button.layer.borderWidth = selected ? 3 : 0
            button.layer.borderColor = UIColor.systemBlue.cgColor
            button.layer.cornerRadius = label?.radius ?? 0
            button.isSelected = selected
            let text = results[anchor]?.translation
            button.accessibilityLabel = region.rawText + (text.map { ", " + $0 } ?? ", not translated")
            button.accessibilityHint = "Shows selectable original text and full translation"
        }
        c.fitIfNeeded()
        c.refreshBackdrop()
        if c.selection != selectedID || c.previousCoveredHeight != coveredHeight || c.previousTopHeight != coveredTopHeight {
            let formerSelection = c.selection
            let topObstructionShrank = coveredTopHeight < c.previousTopHeight
            c.selection = selectedID
            c.previousCoveredHeight = coveredHeight
            c.previousTopHeight = coveredTopHeight
            c.refreshInsets(preservingOffset: true, constrainTop: topObstructionShrank)
            if let selectedID, let button = c.buttons[translated ? c.anchors[selectedID] ?? selectedID : selectedID] { c.reveal(button, announce: formerSelection != selectedID) }
            else if let formerSelection, let button = c.buttons[formerSelection] {
                UIAccessibility.post(notification: .layoutChanged, argument: button)
            }
        }
    }

    @MainActor final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var scroll: CanvasScrollView?
        var canvas: UIView?
        var backdrop: ScreenshotBackdrop?
        var fitWidth = false
        var sourceHeight: CGFloat = 0
        var layout: TranslationOverlay?
        var anchors: [String: String] = [:]
        var artwork: [String: (UIImage, CGRect)] = [:]
        private var lastRegions: [TextRegion] = []
        private var lastResults: [String: RegionTranslation] = [:]
        private var lastTranslated: Bool?
        private var eraseViews: [UIView] = []
        private var whitespaceTiles: [Int: CGImage] = [:]
        var buttons: [String: OverlayButton] = [:]
        var onSelect: ((String) -> Void)?
        var selection: String?
        var coveredHeight: CGFloat = 0
        var coveredTopHeight: CGFloat = 0
        var previousCoveredHeight: CGFloat = 0
        var previousTopHeight: CGFloat = 0
        private var viewport: CGSize = .zero
        private var safeInsets: UIEdgeInsets = .zero

        func updateLayout(page: ScreenshotPage, regions: [TextRegion], results: [String: RegionTranslation],
                          translated: Bool) {
            guard let canvas, let scroll, let backdrop,
                  lastRegions != regions || lastResults != results || lastTranslated != translated else { return }
            lastRegions = regions
            lastResults = results
            lastTranslated = translated
            anchors = RegionTranslation.anchorIDs(in: results)
            func raster(_ rect: CGRect) -> (CGImage, CGAffineTransform)? {
                guard let index = page.tiles.firstIndex(where: { $0.frame.contains(rect) }) else { return nil }
                let tile = page.tiles[index]
                if tile.image == nil, whitespaceTiles[index] == nil, let url = tile.url,
                   let file = CGImageSourceCreateWithURL(url as CFURL, nil) {
                    whitespaceTiles[index] = CGImageSourceCreateThumbnailAtIndex(file, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: 480
                    ] as CFDictionary)
                }
                guard let pixels = tile.image?.cgImage ?? whitespaceTiles[index] else { return nil }
                let transform = CGAffineTransform(translationX: 0, y: -tile.frame.minY)
                    .concatenating(CGAffineTransform(scaleX: CGFloat(pixels.width) / tile.frame.width,
                                                    y: CGFloat(pixels.height) / tile.frame.height))
                return (pixels, transform)
            }

            let availableWidth = max(1, scroll.bounds.width - scroll.safeAreaInsets.left - scroll.safeAreaInsets.right)
            let availableHeight = max(1, scroll.bounds.height - scroll.safeAreaInsets.top - scroll.safeAreaInsets.bottom)
            let fitted = page.stitched ? availableWidth / page.size.width
                : min(availableWidth / page.size.width, availableHeight / page.size.height)
            let initialScale = scroll.bounds.width > 1 && scroll.bounds.height > 1 ? fitted : 390 / page.size.width
            let originalFrame = CGRect(origin: .zero, size: page.size)
            let probes = TranslationOverlay.Probes(outline: { rect, style in
                let search = rect.insetBy(dx: -rect.height, dy: -rect.height).intersection(originalFrame)
                guard let (image, transform) = raster(search),
                      let outline = ScreenshotInk.outline(image, around: rect.applying(transform), background: style.background,
                                                          foreground: style.foreground) else { return nil }
                return .init(frame: outline.frame.applying(transform.inverted()), stroke: outline.stroke, surrounding: outline.surrounding)
            }, mark: { rect, color in
                guard let (image, transform) = raster(rect) else { return nil }
                return ScreenshotInk.mark(image, in: rect.applying(transform), background: color)?.applying(transform.inverted())
            }, stretchable: { rect in
                guard let (image, transform) = raster(rect) else { return false }
                let local = rect.applying(transform)
                // A downsampled tile still needs multiple pixel rows for the check.
                return ScreenshotInk.stretchable(image, in: local.insetBy(dx: 0, dy: -max(0, (4 - local.height) / 2)))
            })
            layout = translated ? TranslationOverlay(size: page.size, regions: regions, results: results,
                                                     minimumFont: 13 / max(0.001, initialScale), appearance: { region in
                if let appearance = region.appearance { return appearance }
                guard let (image, transform) = raster(region.frame),
                      let colors = ScreenshotInk.sample(image, in: region.frame.applying(transform)) else { return nil }
                return TextAppearance(background: colors.background, foreground: colors.foreground)
            }, probes: probes, isClear: { rect, color in
                guard let (image, transform) = raster(rect) else { return false }
                return ScreenshotInk.isClear(image, in: rect.applying(transform), background: color)
            }) : nil
            backdrop.setSlices(layout?.slices ?? [.init(source: originalFrame, destination: originalFrame)])
            artwork.removeAll(keepingCapacity: true)
            for item in layout?.artwork ?? [] {
                if let image = page.image(in: item.source) { artwork[item.regionID] = (image, item.destination) }
            }
            eraseViews.forEach { $0.removeFromSuperview() }
            eraseViews = (layout?.masks.map { mask in
                let view = UIView(frame: mask.frame)
                view.isUserInteractionEnabled = false
                view.backgroundColor = mask.color.uiColor
                canvas.insertSubview(view, aboveSubview: backdrop)
                return view
            } ?? [])
            let newSize = CGSize(width: page.size.width, height: layout?.height ?? page.size.height)
            if canvas.bounds.size != newSize {
                let zoom = scroll.zoomScale
                let offset = scroll.contentOffset
                canvas.bounds.size = newSize
                canvas.center = CGPoint(x: newSize.width * zoom / 2, y: newSize.height * zoom / 2)
                scroll.contentSize = CGSize(width: newSize.width * zoom, height: newSize.height * zoom)
                refreshInsets(preservingOffset: true)
                scroll.contentOffset.y = min(max(offset.y, -scroll.contentInset.top),
                                             max(-scroll.contentInset.top, scroll.contentSize.height - scroll.bounds.height + scroll.contentInset.bottom))
            }
        }

        func refreshBackdrop() {
            guard let scroll, let canvas, scroll.bounds.width > 0, scroll.bounds.height > 0 else { return }
            let scale = scroll.zoomScale
            let visible = CGRect(x: (scroll.contentOffset.x - canvas.frame.minX) / scale,
                                 y: (scroll.contentOffset.y - canvas.frame.minY) / scale,
                                 width: scroll.bounds.width / scale, height: scroll.bounds.height / scale)
            backdrop?.show(visible)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { canvas }

        func fitIfNeeded() {
            guard let scroll, let canvas, scroll.bounds.width > 0, scroll.bounds.height > 0,
                  viewport != scroll.bounds.size || safeInsets != scroll.safeAreaInsets else { return }
            viewport = scroll.bounds.size
            safeInsets = scroll.safeAreaInsets
            let availableWidth = max(1, scroll.bounds.width - safeInsets.left - safeInsets.right)
            let availableHeight = max(1, scroll.bounds.height - safeInsets.top - safeInsets.bottom)
            let widthScale = availableWidth / canvas.bounds.width
            let scale = fitWidth ? widthScale : min(widthScale, availableHeight / sourceHeight)
            scroll.minimumZoomScale = scale
            scroll.maximumZoomScale = max(scale * 8, 2)
            scroll.setZoomScale(scale, animated: false)
            refreshInsets(preservingOffset: false)
            scroll.contentOffset = CGPoint(x: -scroll.contentInset.left, y: -scroll.contentInset.top)
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            refreshInsets(preservingOffset: false)
            refreshBackdrop()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) { refreshBackdrop() }

        func refreshInsets(preservingOffset: Bool, constrainTop: Bool = false) {
            guard let scroll else { return }
            var offset = scroll.contentOffset
            let safe = scroll.safeAreaInsets
            let vertical = max(0, (scroll.bounds.height - safe.top - safe.bottom - scroll.contentSize.height) / 2)
            let horizontal = max(0, (scroll.bounds.width - safe.left - safe.right - scroll.contentSize.width) / 2)
            scroll.contentInset = UIEdgeInsets(top: safe.top + vertical + coveredTopHeight,
                                               left: safe.left + horizontal,
                                               bottom: safe.bottom + vertical + coveredHeight,
                                               right: safe.right + horizontal)
            if preservingOffset {
                // The former status banner may have left the canvas above its new scroll limit.
                if constrainTop { offset.y = max(offset.y, -scroll.contentInset.top) }
                scroll.setContentOffset(offset, animated: false)
            }
        }

        func reveal(_ button: UIButton, announce: Bool) {
            guard let scroll, let canvas else { return }
            refreshInsets(preservingOffset: true)
            let rect = canvas.convert(button.frame, to: scroll)
            let top = scroll.contentOffset.y + scroll.safeAreaInsets.top + coveredTopHeight + 12
            let bottom = scroll.contentOffset.y + scroll.bounds.height - coveredHeight - scroll.safeAreaInsets.bottom - 12
            var target = scroll.contentOffset
            if rect.maxY > bottom { target.y += rect.maxY - bottom }
            if rect.minY < top { target.y -= top - rect.minY }
            let left = scroll.contentOffset.x + scroll.safeAreaInsets.left + 8
            let right = scroll.contentOffset.x + scroll.bounds.width - scroll.safeAreaInsets.right - 8
            if rect.maxX > right { target.x += rect.maxX - right }
            if rect.minX < left { target.x -= left - rect.minX }
            target.y = min(max(target.y, -scroll.contentInset.top), max(-scroll.contentInset.top, scroll.contentSize.height - scroll.bounds.height + scroll.contentInset.bottom))
            target.x = min(max(target.x, -scroll.contentInset.left), max(-scroll.contentInset.left, scroll.contentSize.width - scroll.bounds.width + scroll.contentInset.right))
            scroll.setContentOffset(target, animated: false)
            if announce { UIAccessibility.post(notification: .layoutChanged, argument: button) }
        }
    }
}

final class CanvasScrollView: UIScrollView {
    var onLayout: (() -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            accessibilityValue = "viewport=\(bounds.size), content=\(contentSize), offset=\(contentOffset), inset=\(contentInset), safe=\(safeAreaInsets), zoom=\(zoomScale)"
        }
        #endif
    }
}

final class OverlayButton: UIButton {
    let decoration = UIView()
    let artwork = UIImageView()
    let overlay = OverlayTextLabel()

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        decoration.isUserInteractionEnabled = false
        artwork.isUserInteractionEnabled = false
        artwork.contentMode = .scaleAspectFit
        overlay.isUserInteractionEnabled = false
        addSubview(decoration)
        addSubview(artwork)
        addSubview(overlay)
    }

    required init?(coder: NSCoder) { nil }
}
