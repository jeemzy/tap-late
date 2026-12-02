import CoreTransferable
import Foundation
import ImageIO
import UniformTypeIdentifiers
import UIKit
import TapLateCore

struct StitchSelectionImage: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let local = URL.temporaryDirectory.appendingPathComponent("stitch-input-" + UUID().uuidString)
            try FileManager.default.copyItem(at: received.file, to: local)
            return StitchSelectionImage(url: local)
        }
    }
}

struct StitchPhoto: Identifiable, Sendable {
    let id: UUID
    let url: URL
    let preview: URL
    let width: Int
    let height: Int
    let signature: StitchSignature
    let alignment: StitchSignature
}

struct StitchCrop: Sendable {
    let top: Double
    let bottom: Double
}

enum StitchFailure: LocalizedError {
    case needTwo, invalidCrop, tooLarge
    var errorDescription: String? {
        switch self {
        case .needTwo: "Choose at least two screenshots to stitch."
        case .invalidCrop: "Two joins crop away the same screenshot. Adjust the join above or below it."
        case .tooLarge: "This page is too large to stitch on this device. Choose fewer screenshots."
        }
    }
}

enum StitchRaster {
    static let tileHeight = 768
    static let maxSelection = 12

    @concurrent static func prepare(_ file: URL, in directory: URL) async throws -> StitchPhoto {
        try autoreleasepool {
            try Task.checkCancellation()
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= ImageImport.maximumBytes else { throw ImageImportError.tooLarge }
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0 else { throw ImageImportError.invalid }
            guard width <= 25_000_000 / height else { throw ImageImportError.tooLarge }
            let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
            let turned = (5...8).contains(orientation)
            let scale = min(1, 1_440 / Double(turned ? height : width), 6_000 / Double(turned ? width : height))
            let limit = max(1, Int((Double(max(width, height)) * scale).rounded()))
            guard let image = thumbnail(source, maxSize: limit) else { throw ImageImportError.invalid }
            let id = UUID()
            let url = directory.appendingPathComponent(id.uuidString + ".png")
            let preview = directory.appendingPathComponent(id.uuidString + "-preview.png")
            try write(image, to: url)
            guard let normalized = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let small = thumbnail(normalized, maxSize: min(1_200, max(180, 180 * image.height / image.width))) else {
                throw ImageImportError.invalid
            }
            try write(small, to: preview)
            return StitchPhoto(id: id, url: url, preview: preview, width: image.width, height: image.height,
                               signature: try signature(image, scale: 120), alignment: try signature(image, scale: 1_440))
        }
    }

    @concurrent static func analyze(_ photos: [StitchPhoto]) async throws -> StitchAnalysis {
        try StitchAnalysis(photos.map(\.signature))
    }

    @concurrent static func assemble(_ photos: [StitchPhoto], crops: [StitchCrop], in directory: URL) async throws -> CapturedPage {
        guard photos.count >= 2, photos.count == crops.count, let width = photos.map(\.width).min(), width > 0 else {
            throw StitchFailure.needTwo
        }
        var spans: [Span] = []
        var cursor = 0
        for (photo, crop) in zip(photos, crops) {
            guard 0 <= crop.top, crop.top < crop.bottom, crop.bottom <= 1 else { throw StitchFailure.invalidCrop }
            let resizedHeight = Int((Double(photo.height) * Double(width) / Double(photo.width)).rounded())
            let top = Int((Double(resizedHeight) * crop.top).rounded())
            let bottom = Int((Double(resizedHeight) * crop.bottom).rounded())
            guard bottom - top >= 1 else { throw StitchFailure.invalidCrop }
            spans.append(Span(url: photo.url, from: cursor, to: cursor + bottom - top, crop: top, height: resizedHeight))
            cursor += bottom - top
        }
        guard cursor <= 120_000_000 / width else { throw StitchFailure.tooLarge }
        let output = directory.appendingPathComponent("stitched-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        do {
            var heights: [Int] = []
            var cachedImage: UIImage?
            var cachedIndex = -1
            for top in stride(from: 0, to: cursor, by: tileHeight) {
                try Task.checkCancellation()
                let height = min(tileHeight, cursor - top)
                let bottom = top + height
                try autoreleasepool {
                    let tile = try render(width: width, height: height) { context in
                        for (index, span) in spans.enumerated() where span.from < bottom && top < span.to {
                            if index != cachedIndex {
                                cachedImage = nil
                                cachedImage = UIImage(contentsOfFile: span.url.path)
                                cachedIndex = index
                            }
                            guard let cachedImage else { throw ImageImportError.invalid }
                            let start = max(top, span.from)
                            let end = min(bottom, span.to)
                            context.saveGState()
                            context.clip(to: CGRect(x: 0, y: start - top, width: width, height: end - start))
                            cachedImage.draw(in: CGRect(x: 0, y: span.from - span.crop - top, width: width, height: span.height))
                            context.restoreGState()
                        }
                    }
                    try write(tile, to: output.appendingPathComponent("\(heights.count).png"))
                }
                heights.append(height)
            }
            return CapturedPage(directory: output, width: width, tileHeights: heights)
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }

    static func ocrWindow(width: Int, heights: [Int], urls: [URL], index: Int, padding: Int) throws -> CGImage {
        let header = index > 0 ? min(padding, heights[index - 1]) : 0
        let footer = index + 1 < heights.count ? min(padding, heights[index + 1]) : 0
        let height = header + heights[index] + footer
        return try render(width: width, height: height) { context in
            var y = header
            if header > 0 { y -= heights[index - 1] }
            for tile in max(0, index - (header > 0 ? 1 : 0))...min(heights.count - 1, index + (footer > 0 ? 1 : 0)) {
                guard let image = UIImage(contentsOfFile: urls[tile].path) else { throw ImageImportError.invalid }
                image.draw(in: CGRect(x: 0, y: y, width: width, height: heights[tile]))
                y += heights[tile]
            }
        }
    }

    private struct Span {
        let url: URL
        let from: Int
        let to: Int
        let crop: Int
        let height: Int
    }

    private static func thumbnail(_ source: CGImageSource, maxSize: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    private static func signature(_ image: CGImage, scale: Double) throws -> StitchSignature {
        let width = 48
        let height = max(1, Int(min(scale == 120 ? 1_000 : 9_000, (scale * Double(image.height) / Double(image.width)).rounded())))
        var pixels = [UInt8](repeating: 0, count: width * height)
        let success = pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard success else { throw ImageImportError.invalid }
        return StitchSignature(columns: width, pixels: pixels)
    }

    private static func render(width: Int, height: Int, draw: (CGContext) throws -> Void) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        var issue: (any Error)?
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image {
            do {
                UIColor.white.setFill()
                $0.fill(CGRect(x: 0, y: 0, width: width, height: height))
                try draw($0.cgContext)
            } catch { issue = error }
        }
        if let issue { throw issue }
        guard let output = image.cgImage else { throw ImageImportError.invalid }
        return output
    }

    private static func write(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteOutOfSpace) }
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    }
}
