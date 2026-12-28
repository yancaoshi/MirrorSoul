import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// A photo on its way to the mirror (PRD C7). What is sent lives in memory; the conversation keeps
/// a smaller copy until it is cleared (`ChatPhotos`).
struct TalkPhoto: Equatable, Sendable {
    /// Large enough to read a receipt, small enough to send.
    static let maxSide = 1280

    let jpeg: Data

    /// The copy the conversation keeps: enough to look at, about 100 KB.
    var small: Data {
        guard let image = UIImage(data: jpeg) else { return jpeg }
        let scale = min(1, 900 / max(image.size.width, image.size.height))
        return image.preparingThumbnail(of: CGSize(width: image.size.width * scale, height: image.size.height * scale))?
            .jpegData(compressionQuality: 0.65) ?? jpeg
    }

    /// Redrawn small, so nothing of the original comes along: no location, no camera details, no date.
    init?(_ original: Data) {
        guard let source = CGImageSourceCreateWithData(original as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true, // upright
                kCGImageSourceThumbnailMaxPixelSize: Self.maxSide
              ] as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, small, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { return nil }
        jpeg = data as Data
    }
}
