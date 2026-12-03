import Foundation
import ImageIO
import UIKit
import TapLateCore

enum ImageImportError: LocalizedError, Equatable {
    case invalid, tooLarge

    var errorDescription: String? {
        switch self {
        case .invalid: "This image could not be opened. Choose a PNG, JPEG or HEIC screenshot and try again."
        case .tooLarge: "This image is too large. Choose a screenshot under 25 megapixels."
        }
    }
}

enum ImageImport {
    static let maximumBytes = 40_000_000

    static func validateComplete(_ data: Data) throws {
        guard data.count <= maximumBytes else { throw ImageImportError.tooLarge }
        guard let image = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(image) == 1,
              CGImageSourceGetStatusAtIndex(image, 0) == .statusComplete,
              CGImageSourceCreateThumbnailAtIndex(image, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 64
              ] as CFDictionary) != nil else {
            throw ImageImportError.invalid
        }
        if let type = CGImageSourceGetType(image), type as String == "public.png" {
            // ImageIO can report a nonincremental PNG source as complete after
            // reading the header. Require the complete PNG end chunk as well.
            let iend: [UInt8] = [0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130]
            guard data.suffix(iend.count).elementsEqual(iend) else { throw ImageImportError.invalid }
        }
    }

    @concurrent static func normalize(_ data: Data) async throws -> CapturedImage {
        guard data.count <= maximumBytes else { throw ImageImportError.tooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw ImageImportError.invalid }
        guard width <= 25_000_000 / height else { throw ImageImportError.tooLarge }
        guard let image = UIImage(data: data) else { throw ImageImportError.invalid }
        let rotated = [.left, .right, .leftMirrored, .rightMirrored].contains(image.imageOrientation)
        let size = CGSize(width: rotated ? height : width, height: rotated ? width : height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let normalized = UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return CapturedImage(data: normalized, width: Int(size.width), height: Int(size.height))
    }
}
