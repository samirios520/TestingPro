import UIKit
import ImageIO

enum PhotoError: LocalizedError {
    case encodingFailed
    var errorDescription: String? { "The photo couldn't be processed." }
}

/// Stores shop-front photos as downscaled JPEGs in Application Support.
/// Visits reference them by file name only, so the store file stays small.
final class PhotoStore: @unchecked Sendable {
    private let directory: URL
    private let cache = NSCache<NSString, UIImage>()

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    static func defaultDirectory() -> URL {
        let base = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("FieldVisits/Photos", isDirectory: true)
    }

    func save(_ image: UIImage) async throws -> String {
        let dir = directory
        return try await Task.detached(priority: .userInitiated) {
            let scaled = PhotoStore.scaled(image, maxDimension: 1600)
            guard let data = scaled.jpegData(compressionQuality: 0.7) else { throw PhotoError.encodingFailed }
            let name = UUID().uuidString + ".jpg"
            try data.write(to: dir.appendingPathComponent(name), options: .atomic)
            return name
        }.value
    }

    func delete(_ fileName: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(fileName))
    }

    func thumbnail(named fileName: String, maxPixel: Int) async -> UIImage? {
        if let cached = cache.object(forKey: fileName as NSString) { return cached }
        let url = directory.appendingPathComponent(fileName)
        let image = await Task.detached(priority: .utility) { () -> UIImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }.value
        if let image { cache.setObject(image, forKey: fileName as NSString) }
        return image
    }

    /// Redraws the image upright and no larger than `maxDimension` on its longest side.
    private static func scaled(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        let ratio = min(1, maxDimension / max(longest, 1))
        let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
