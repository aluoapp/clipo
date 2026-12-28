import CoreGraphics
import Foundation
import ImageIO
import TinyClipboardCore
import UniformTypeIdentifiers

/// Native ImageIO multi-format exporter supporting PNG, HEIC, and JPEG with configurable quality.
/// Zero external encoder binaries (no cwebp bloat).
public enum ImageExportService {
    public static func encode(
        image: CGImage,
        format: AppSettings.ScreenshotExportFormat,
        quality: Double = 0.88
    ) -> Data? {
        let utType: UTType
        switch format {
        case .png: utType = .png
        case .heic: utType = .heic
        case .jpeg: utType = .jpeg
        }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData,
            utType.identifier as CFString,
            1,
            nil
        ) else {
            // Fallback to PNG if format encoder unavailable
            if format != .png {
                return encode(image: image, format: .png, quality: 1.0)
            }
            return nil
        }

        var options: [CFString: Any] = [:]
        if format != .png {
            options[kCGImageDestinationLossyCompressionQuality] = min(1.0, max(0.3, quality))
        }
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }

    public static func allowedUTTypes(defaultFormat: AppSettings.ScreenshotExportFormat) -> [UTType] {
        switch defaultFormat {
        case .png: return [.png, .heic, .jpeg]
        case .heic: return [.heic, .png, .jpeg]
        case .jpeg: return [.jpeg, .png, .heic]
        }
    }
}
