import CoreGraphics
import Foundation
import TapLateCore

struct ScreenshotInk {
    let background: TextInk
    let foreground: TextInk
    let hasMixedInk: Bool

    static func sample(_ image: CGImage, in rect: CGRect, background knownBackground: TextInk? = nil) -> Self? {
        guard let (pixels, width, height) = Self.pixels(image, in: rect, maxWidth: 192, maxHeight: 40) else { return nil }

        var palette: [Int: Bucket] = [:]
        for offset in stride(from: 0, to: pixels.count, by: 4) where pixels[offset + 3] >= 245 {
            let red = Int(pixels[offset])
            let green = Int(pixels[offset + 1])
            let blue = Int(pixels[offset + 2])
            let key = (red >> 4) * 256 + (green >> 4) * 16 + (blue >> 4)
            palette[key, default: Bucket()].add(red: red, green: green, blue: blue)
        }
        let buckets = palette.sorted { $0.key < $1.key }.map(\.value)
        guard let background = knownBackground ?? buckets.max(by: { $0.count < $1.count })?.ink else { return nil }
        let candidates = buckets.filter { $0.count >= 3 && $0.ink.distanceSquared(to: background) >= 18 * 18 }
        guard let foreground = candidates.max(by: {
            $0.count * $0.ink.distanceSquared(to: background) < $1.count * $1.ink.distanceSquared(to: background)
        })?.ink else { return nil }
        // Antialiasing creates blends along one color ramp. A second ink must
        // contribute visible pixels away from that ramp.
        let mixedPixels = candidates.reduce(0) { count, bucket in
            count + (bucket.ink.distanceFromRamp(background, foreground) >= 34 ? bucket.count : 0)
        }
        return Self(background: background, foreground: foreground,
                    hasMixedInk: mixedPixels >= max(5, width * height / 180))
    }

    static func isClear(_ image: CGImage, in rect: CGRect, background: TextInk) -> Bool {
        guard let (pixels, _, _) = Self.pixels(image, in: rect, maxWidth: 72, maxHeight: 32) else { return false }
        let distinct = stride(from: 0, to: pixels.count, by: 4).count { offset in
            let ink = TextInk(red: pixels[offset], green: pixels[offset + 1], blue: pixels[offset + 2])
            return ink.distanceSquared(to: background) > 24 * 24
        }
        return distinct <= pixels.count / 400
    }

    /// Finds a compact non-background mark using source coordinates.
    static func mark(_ image: CGImage, in rect: CGRect, background: TextInk) -> CGRect? {
        guard let raster = raster(image, in: rect, limit: 72) else { return nil }
        var x0 = raster.width, y0 = raster.height, x1 = -1, y1 = -1, count = 0
        for y in 0..<raster.height {
            for x in 0..<raster.width where raster.ink(x, y).distanceSquared(to: background) > 42 * 42 {
                x0 = min(x0, x); x1 = max(x1, x)
                y0 = min(y0, y); y1 = max(y1, y)
                count += 1
            }
        }
        guard count >= max(5, raster.width * raster.height / 120),
              x0 > 0, y0 > 0, x1 + 1 < raster.width, y1 + 1 < raster.height else { return nil }
        let mark = raster.frame(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
        guard mark.width >= 4, mark.height >= 4, (0.36...2.8).contains(mark.width / mark.height) else { return nil }
        return mark
    }

    /// A compact pill has matching top and bottom colored strokes on either side of the ink.
    static func outline(_ image: CGImage, around source: CGRect, background: TextInk,
                        foreground: TextInk, nearby: Bool = false) -> TranslationOverlay.Outline? {
        let saturation = Int(max(background.red, background.green, background.blue))
            - Int(min(background.red, background.green, background.blue))
        if saturation >= (nearby ? 8 : 13) {
            let filledArea = source.insetBy(dx: -source.height * 3.2, dy: -source.height * 1.15)
            if let raster = raster(image, in: filledArea, limit: 240),
               let filled = filledControl(raster, around: raster.local(source), fill: background) {
                return filled
            }
        }
        let sideRoom: CGFloat = nearby ? 1.35 : 0.86
        let area = source.insetBy(dx: -source.height * sideRoom, dy: -source.height * 0.72).integral
        guard let raster = raster(image, in: area, limit: 160) else { return nil }
        let local = raster.local(source)
        let x0 = max(0, Int(local.minX + local.width * 0.10))
        let x1 = min(raster.width, Int(local.maxX - local.width * 0.10))
        guard x1 - x0 >= 4 else { return nil }
        func stroke(_ y: Int) -> TextInk? {
            guard (0..<raster.height).contains(y) else { return nil }
            let ink = (x0..<x1).map { raster.ink($0, y) }.filter {
                $0.distanceSquared(to: background) > 35 * 35 && $0.isTint(towards: foreground, from: background)
            }
            return ink.count * 2 >= x1 - x0 ? ink.dropFirst(ink.count / 2).first : nil
        }
        let top = stride(from: min(raster.height - 1, Int(local.minY) - 1), through: 0, by: -1).first { stroke($0) != nil }
        let bottom = (max(0, min(raster.height, Int(local.maxY.rounded(.up))))..<raster.height).first { stroke($0) != nil }
        guard let top, let bottom, let edge = stroke(top), bottom - top >= Int(local.height) else { return nil }
        let midpoint = (top + bottom) / 2
        let band = max(top, midpoint - 2)...min(bottom, midpoint + 2)
        func side(_ x: Int) -> Bool {
            band.contains { raster.ink(x, $0).distanceSquared(to: edge) < 70 * 70 }
        }
        let leftBand = 0..<max(0, Int(local.minX))
        let rightBand = min(raster.width, Int(local.maxX.rounded(.up)))..<raster.width
        let left = nearby ? leftBand.last(where: side) : leftBand.first(where: side)
        let right = nearby ? rightBand.first(where: side) : rightBand.last(where: side)
        guard let left, let right,
              left > 0, right < raster.width - 1 else { return nil }
        return .init(frame: raster.frame(x: left, y: top, width: right - left + 1, height: bottom - top + 1), stroke: edge)
    }

    private static func filledControl(_ raster: Raster, around source: CGRect, fill: TextInk) -> TranslationOverlay.Outline? {
        // A saturated fill can be distinguished from the page even when its text
        // is white and the button has no separate outline.
        let saturation = Int(max(fill.red, fill.green, fill.blue)) - Int(min(fill.red, fill.green, fill.blue))
        guard raster.width >= 8, raster.height >= 8 else { return nil }
        let center = min(raster.width - 1, max(0, Int(source.midX)))
        let y0 = max(0, Int(source.minY) - 1)
        let y1 = min(raster.height - 1, Int(source.maxY.rounded(.up)))
        let tolerance = saturation > 35 ? 33 : saturation >= 13 ? 15 : max(9, saturation)
        func isFill(_ x: Int, _ y: Int) -> Bool { raster.ink(x, y).distanceSquared(to: fill) < tolerance * tolerance }
        guard y0 < y1, isFill(center, y0), isFill(center, y1),
              let firstOutside = stride(from: y0, through: 0, by: -1).first(where: { !isFill(center, $0) }),
              let lastOutside = (y1..<raster.height).first(where: { !isFill(center, $0) }) else { return nil }
        let middle = (y0 + y1) / 2
        let leftEdge = max(0, Int(source.minX) - 1)
        let rightEdge = min(raster.width - 1, Int(source.maxX.rounded(.up)))
        guard isFill(leftEdge, middle), isFill(rightEdge, middle),
              let left = stride(from: leftEdge, through: 0, by: -1).first(where: { !isFill($0, middle) }),
              let right = (rightEdge..<raster.width).first(where: { !isFill($0, middle) }) else { return nil }
        let surrounding = raster.ink(center, firstOutside)
        guard surrounding.distanceSquared(to: fill) >= (tolerance + 5) * (tolerance + 5),
              surrounding.distanceSquared(to: raster.ink(center, lastOutside)) <= tolerance * tolerance else { return nil }
        if saturation < 13 {
            guard surrounding.distanceSquared(to: raster.ink(left, middle)) <= tolerance * tolerance,
                  surrounding.distanceSquared(to: raster.ink(right, middle)) <= tolerance * tolerance else { return nil }
        }
        return .init(frame: raster.frame(x: left + 1, y: firstOutside + 1, width: right - left - 1,
                                         height: lastOutside - firstOutside - 1), stroke: nil, surrounding: surrounding)
    }

    static func clearFilledControl(_ image: CGImage, surface: TranslationOverlay.Outline,
                                   except text: CGRect, fill: TextInk) -> Bool {
        guard let surrounding = surface.surrounding, surface.frame.contains(text),
              let raster = raster(image, in: surface.frame, limit: 220) else { return false }
        let label = raster.local(text.insetBy(dx: -1, dy: -1))
        let corner = max(2, raster.height / 4)
        let allowance = max(2, raster.width * raster.height / 800)
        var unusual = 0
        for y in 0..<raster.height {
            for x in 0..<raster.width where !label.contains(CGPoint(x: x, y: y)) {
                let ink = raster.ink(x, y)
                if ink.distanceSquared(to: fill) <= 23 * 23 { continue }
                // Rounded corners can contain antialiasing between the fill and the page.
                let roundedCorner = (x < corner || x >= raster.width - corner) &&
                    (y < corner || y >= raster.height - corner)
                if roundedCorner, ink.distanceFromRamp(fill, surrounding) <= 12 { continue }
                unusual += 1
                if unusual > allowance { return false }
            }
        }
        return true
    }

    /// Repeating a vertically uniform strip preserves card rails and section backgrounds.
    static func stretchable(_ image: CGImage, in rect: CGRect) -> Bool {
        guard let raster = raster(image, in: rect, limit: 220), raster.height >= 3 else { return false }
        for x in 0..<raster.width {
            let first = raster.ink(x, 0)
            for y in 1..<raster.height where first.distanceSquared(to: raster.ink(x, y)) > 22 * 22 { return false }
        }
        return true
    }

    private struct Raster {
        let bytes: [UInt8]
        let width: Int
        let height: Int
        let bounds: CGRect

        func ink(_ x: Int, _ y: Int) -> TextInk {
            let i = (y * width + x) * 4
            return TextInk(red: bytes[i], green: bytes[i + 1], blue: bytes[i + 2])
        }

        func local(_ rect: CGRect) -> CGRect {
            rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
                .applying(CGAffineTransform(scaleX: CGFloat(width) / bounds.width, y: CGFloat(height) / bounds.height))
        }

        func frame(x: Int, y: Int, width w: Int, height h: Int) -> CGRect {
            CGRect(x: x, y: y, width: w, height: h)
                .applying(CGAffineTransform(scaleX: bounds.width / CGFloat(width), y: bounds.height / CGFloat(height)))
                .offsetBy(dx: bounds.minX, dy: bounds.minY)
        }
    }

    private static func raster(_ image: CGImage, in rect: CGRect, limit: Int) -> Raster? {
        let clipped = rect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let (bytes, width, height) = pixels(image, in: clipped, maxWidth: limit, maxHeight: 80) else { return nil }
        return Raster(bytes: bytes, width: width, height: height, bounds: clipped)
    }

    private static func pixels(_ image: CGImage, in rect: CGRect, maxWidth: Int,
                               maxHeight: Int) -> ([UInt8], Int, Int)? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let cropRect = rect.integral.intersection(bounds)
        guard !cropRect.isEmpty, let crop = image.cropping(to: cropRect) else { return nil }
        let width = min(crop.width, maxWidth)
        let height = min(crop.height, maxHeight)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                              CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        return (pixels, width, height)
    }

    private struct Bucket {
        var count = 0
        var red = 0
        var green = 0
        var blue = 0

        mutating func add(red: Int, green: Int, blue: Int) {
            count += 1
            self.red += red
            self.green += green
            self.blue += blue
        }

        var ink: TextInk {
            TextInk(red: UInt8(red / count), green: UInt8(green / count), blue: UInt8(blue / count))
        }
    }
}

extension TextInk {
    func distanceSquared(to other: Self) -> Int {
        let r = Int(red) - Int(other.red)
        let g = Int(green) - Int(other.green)
        let b = Int(blue) - Int(other.blue)
        return r * r + g * g + b * b
    }

    func isTint(towards foreground: Self, from background: Self) -> Bool {
        distanceFromRamp(background, foreground) <= 57
    }

    func readable(on background: Self) -> Self {
        func luminance(_ ink: Self) -> Double {
            func channel(_ v: UInt8) -> Double {
                let x = Double(v) / 255
                return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(ink.red) + 0.7152 * channel(ink.green) + 0.0722 * channel(ink.blue)
        }
        let base = luminance(background)
        let end: Double = base > 0.179 ? 0 : 255
        for step in 0...12 {
            let factor = Double(step) / 12
            func blend(_ value: UInt8) -> UInt8 { UInt8((Double(value) * (1 - factor) + end * factor).rounded()) }
            let ink = TextInk(red: blend(red), green: blend(green), blue: blend(blue))
            let light = luminance(ink)
            if (max(light, base) + 0.05) / (min(light, base) + 0.05) >= 4.5 { return ink }
        }
        return self
    }

    fileprivate func distanceFromRamp(_ background: Self, _ foreground: Self) -> Double {
        let r = Double(red) - Double(background.red)
        let g = Double(green) - Double(background.green)
        let b = Double(blue) - Double(background.blue)
        let dr = Double(foreground.red) - Double(background.red)
        let dg = Double(foreground.green) - Double(background.green)
        let db = Double(foreground.blue) - Double(background.blue)
        let scale = max(0, min(1, (r * dr + g * dg + b * db) / (dr * dr + dg * dg + db * db)))
        let residualR = r - scale * dr
        let residualG = g - scale * dg
        let residualB = b - scale * db
        return sqrt(residualR * residualR + residualG * residualG + residualB * residualB)
    }
}
