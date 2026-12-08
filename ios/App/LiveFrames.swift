import AVFoundation
import CoreImage
import OSLog
import UIKit
import TapLateCore

struct SampledLiveFrame {
    let image: CGImage
    let signature: [UInt8]
    let area: NearbyArea?
    let screenSize: CGSize
    let orientation: CGImagePropertyOrientation
}

/// The stream output owns this object and calls it on its serial queue.
final class LiveFrameSampler {
    // The capture stream continues when JD owns the foreground. Avoid submitting background GPU work.
    private let context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
    let scope: LiveReadingScope
    private var thumbnailWindow: CGRect?
    private var lastEdge: ReadingEdge?
    private var lastExtent: CGRect?
    private var lastOrientation: CGImagePropertyOrientation?

    init(scope: LiveReadingScope) { self.scope = scope }

    func frame(_ buffer: CMSampleBuffer, orientation: CGImagePropertyOrientation) -> SampledLiveFrame? {
        guard let pixels = buffer.imageBuffer else { return nil }
        let image = CIImage(cvPixelBuffer: pixels).oriented(orientation)
        let extent = image.extent.integral
        if lastExtent != extent || lastOrientation != orientation { lastEdge = nil; thumbnailWindow = nil }
        lastExtent = extent
        lastOrientation = orientation
        var area: NearbyArea?
        var bounds = extent
        if scope == .near {
            guard let window = locate(in: image),
                  let nearby = NearbyArea(window: window, screen: extent.size, previous: lastEdge) else {
                return nil
            }
            lastEdge = nearby.edge
            area = nearby
            bounds = CGRect(x: extent.minX + nearby.crop.minX, y: extent.maxY - nearby.crop.maxY,
                            width: nearby.crop.width, height: nearby.crop.height)
        }
        guard let snapshot = context.createCGImage(image, from: bounds) else { return nil }
        let width = 96, height = 96
        var signature = [UInt8](repeating: 0, count: width * height)
        let sampled = signature.withUnsafeMutableBytes { bytes -> Bool in
            guard let gray = CGContext(data: bytes.baseAddress, width: width, height: height,
                                       bitsPerComponent: 8, bytesPerRow: width,
                                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            gray.interpolationQuality = .medium
            gray.draw(snapshot, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard sampled else { return nil }
        return SampledLiveFrame(image: snapshot, signature: signature, area: area,
                                         screenSize: extent.size, orientation: orientation)
    }

    private func locate(in image: CIImage) -> CGRect? {
        let size = image.extent.size
        let scale = min(1, 960 / max(size.width, size.height))
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let thumbnail = context.createCGImage(small, from: small.extent.integral) else { return nil }
        let w = thumbnail.width, h = thumbnail.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let rgb = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue |
                                        CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            rgb.draw(thumbnail, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard rendered, let window = ScopeBorderDetector(rgba: pixels, width: w, height: h).window(previous: thumbnailWindow) else { return nil }
        thumbnailWindow = window
        return window.applying(CGAffineTransform(scaleX: size.width / CGFloat(w), y: size.height / CGFloat(h)))
    }
}

@MainActor enum LiveVideo {
    private static let nearbySize = CGSize(width: 480, height: 300)
    private static let nearbyContent = CGRect(origin: .zero, size: nearbySize)
        .insetBy(dx: (nearbySize.width * ScopeBorder.inset).rounded(), dy: (nearbySize.width * ScopeBorder.inset).rounded())
    private static let coverage = Logger(subsystem: "com.jeemzy.taplate", category: "live-coverage")

    static func sample(image: CGImage, regions: [TextRegion], results: [String: RegionTranslation], nearby: Bool = false,
                       edge: ReadingEdge? = nil, updating: Bool = false,
                       reportCoverage: Bool = false) -> CMReadySampleBuffer<CVReadOnlyPixelBuffer>? {
        let attributes = CVPixelBufferCreationAttributes(
            pixelFormatType: CVPixelFormatType(rawValue: kCVPixelFormatType_32BGRA),
            size: CVImageSize(width: nearby ? Int(nearbySize.width) : image.width, height: nearby ? Int(nearbySize.height) : image.height),
            compatibility: [.cgBitmapContext, .ioSurfaceCoreAnimation])
        guard let writable = try? CVMutablePixelBuffer(attributes) else { return nil }
        let rendered = writable.withUnsafeBuffer { pixels in
            guard CVPixelBufferLockBaseAddress(pixels, []) == kCVReturnSuccess else { return false }
            defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
            return draw(image, regions, results, nearby: nearby, edge: edge, updating: updating,
                        reportCoverage: reportCoverage, into: pixels)
        }
        guard rendered else { return nil }
        let frame = CVReadOnlyPixelBuffer(writable)
        return CMReadySampleBuffer(pixelBuffer: frame, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()))
    }

    static func nearbyLayout(image: CGImage, regions: [TextRegion], results: [String: RegionTranslation]) -> TranslationOverlay {
        layout(image: image, regions: regions, results: results, content: nearbyContent, nearby: true)
    }

    private static func layout(image: CGImage, regions: [TextRegion], results: [String: RegionTranslation],
                               content: CGRect, nearby: Bool) -> TranslationOverlay {
        let size = CGSize(width: image.width, height: image.height)
        let scale = min(content.width / size.width, content.height / size.height)
        return TranslationOverlay(size: size, regions: regions, results: results,
                                  minimumFont: max(14, content.width * 0.063) / scale,
                                  pictureInPicture: true, compactFont: nearby ? 18 / scale : nil,
                                  appearance: { $0.appearance },
                                  probes: .init(outline: { rect, colors in
            ScreenshotInk.outline(image, around: rect, background: colors.background, foreground: colors.foreground,
                                  allowsPaleFill: nearby)
        }, mark: { ScreenshotInk.mark(image, in: $0, background: $1) },
           stretchable: { ScreenshotInk.stretchable(image, in: $0) },
           clearFilledControl: { ScreenshotInk.clearFilledControl(image, surface: $0, except: $1, fill: $2) }),
                                  isClear: { ScreenshotInk.isClear(image, in: $0, background: $1) })
    }

    private static func draw(_ image: CGImage, _ regions: [TextRegion], _ results: [String: RegionTranslation],
                             nearby: Bool, edge: ReadingEdge?, updating: Bool, reportCoverage: Bool,
                             into pixels: CVPixelBuffer) -> Bool {
        let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels),
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: flags) else { return false }
        let canvas = CGSize(width: ctx.width, height: ctx.height)
        let content = nearby ? nearbyContent : CGRect(origin: .zero, size: canvas)
        let scale = min(content.width / CGFloat(image.width), content.height / CGFloat(image.height))
        if nearby {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: canvas.height)
            ctx.scaleBy(x: 1, y: -1)
            ScopeBorder.draw(in: ctx, size: canvas, edge: edge)
            ctx.restoreGState()
        }
        let original = UIImage(cgImage: image)
        let layout = nearby ? nearbyLayout(image: image, regions: regions, results: results)
            : Self.layout(image: image, regions: regions, results: results, content: content, nearby: false)
        let viewportHeight = min(content.height / scale, layout.height)
        let top = layout.focusOffset(viewportHeight: viewportHeight, keepAllVisible: nearby)
        ctx.saveGState()
        ctx.clip(to: content)
        ctx.translateBy(x: content.midX - original.size.width * scale / 2,
                        y: content.midY + viewportHeight * scale / 2)
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: 0, y: -top)
        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }
        UIColor.systemBackground.setFill()
        ctx.fill(CGRect(x: 0, y: top, width: original.size.width, height: viewportHeight))
        let viewport = CGRect(x: 0, y: top, width: original.size.width, height: viewportHeight)
        let visible = nearby ? layout.visibleLabels(in: viewport) : Set(layout.labels.keys)
        for slice in layout.slices where slice.destination.intersects(viewport) {
            ctx.saveGState()
            ctx.clip(to: slice.destination)
            let scaleY = slice.destination.height / slice.source.height
            original.draw(in: CGRect(x: 0, y: slice.destination.minY - slice.source.minY * scaleY,
                                     width: original.size.width, height: original.size.height * scaleY))
            ctx.restoreGState()
        }
        for mask in layout.masks where mask.labelIDs.isSubset(of: visible) && mask.frame.intersects(viewport) {
            ctx.setFillColor(mask.color.uiColor.cgColor)
            ctx.fill(mask.frame)
        }
        for (id, label) in layout.labels where visible.contains(id) && label.frame.intersects(viewport) {
            ctx.setFillColor(label.appearance.background.uiColor.cgColor)
            let shape = CGPath(roundedRect: label.frame.insetBy(dx: 0.5, dy: 0.5),
                               cornerWidth: label.radius, cornerHeight: label.radius, transform: nil)
            ctx.addPath(shape)
            if let stroke = label.stroke {
                ctx.setStrokeColor(stroke.uiColor.cgColor)
                ctx.setLineWidth(max(1, label.frame.height * 0.045))
                ctx.drawPath(using: .fillStroke)
            } else { ctx.fillPath() }
            label.text.draw(with: label.textFrame, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        for artwork in layout.artwork where visible.contains(artwork.regionID) && artwork.destination.intersects(viewport) {
            if let icon = image.cropping(to: artwork.source.integral) { UIImage(cgImage: icon).draw(in: artwork.destination) }
        }
        ctx.restoreGState()
        if nearby, updating { drawUpdating(in: ctx, canvas: canvas, content: content) }
        if nearby, reportCoverage {
            let han = regions.count { $0.rawText.range(of: "\\p{Han}", options: .regularExpression) != nil }
            let translated = results.values.count {
                guard let text = $0.translation else { return false }
                return !text.isEmpty && text != $0.source && $0.kind != .verbatim
            }
            coverage.debug("Nearby OCR regions: \(regions.count), Chinese regions: \(han), translated units: \(translated), placed: \(layout.labels.count), fully visible: \(visible.count)")
        }
        return true
    }

    private static func drawUpdating(in ctx: CGContext, canvas: CGSize, content: CGRect) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: 0, y: canvas.height)
        ctx.scaleBy(x: 1, y: -1)
        let text = NSAttributedString(string: "Updating…", attributes: [
            .font: UIFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: UIColor.white,
        ])
        let size = text.size()
        let frame = CGRect(x: content.maxX - size.width - 26, y: content.minY + 8,
                           width: size.width + 18, height: size.height + 8)
        UIColor(white: 0.10, alpha: 0.90).setFill()
        UIBezierPath(roundedRect: frame, cornerRadius: frame.height / 2).fill()
        text.draw(at: CGPoint(x: frame.minX + 9, y: frame.minY + 4))
    }
}
