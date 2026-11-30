import UIKit

enum ImageUtils {
    /// A renderer that produces images at exactly `size` pixels, with transparency.
    static func renderer(_ size: CGSize) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format)
    }

    /// Bounding box (in pixels) of the non-transparent area of an image.
    static func alphaBounds(_ image: UIImage, threshold: UInt8 = 12) -> CGRect? {
        guard let cg = image.cgImage else { return nil }
        let width = cg.width, height = cg.height
        guard width > 0, height > 0 else { return nil }

        // Scan a downsampled copy for speed.
        let factor = min(1.0, 256.0 / Double(max(width, height)))
        let sw = max(1, Int(Double(width) * factor))
        let sh = max(1, Int(Double(height) * factor))
        let bytesPerRow = sw * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * sh)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: sw, height: sh,
                                      bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: sw, height: sh))
            return true
        }
        guard drawn else { return nil }

        var minX = sw, minY = sh, maxX = -1, maxY = -1
        for y in 0..<sh {            // row 0 in memory is the top of the image
            let row = y * bytesPerRow
            for x in 0..<sw where pixels[row + x * 4 + 3] > threshold {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }

        let inv = 1.0 / factor
        let rect = CGRect(x: Double(minX) * inv, y: Double(minY) * inv,
                          width: Double(maxX - minX + 1) * inv, height: Double(maxY - minY + 1) * inv)
        return rect.insetBy(dx: -2, dy: -2)
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
            .integral
    }

    static func unionAlphaBounds(_ images: [UIImage]) -> CGRect? {
        images.compactMap { alphaBounds($0) }.reduce(CGRect?.none) { acc, r in acc.map { $0.union(r) } ?? r }
    }

    /// Classic sticker look: a solid outline around the silhouette of a transparent image.
    static func outlined(_ image: UIImage, width w: CGFloat, color: UIColor = .white) -> UIImage {
        let size = image.size
        let silhouette = renderer(size).image { ctx in
            image.draw(at: .zero)
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size), blendMode: .sourceIn)
        }
        let outSize = CGSize(width: size.width + 2 * w, height: size.height + 2 * w)
        return renderer(outSize).image { _ in
            let steps = 24
            for radius in [w, w * 0.55] {
                for i in 0..<steps {
                    let angle = Double(i) / Double(steps) * 2 * Double.pi
                    let p = CGPoint(x: w + CGFloat(cos(angle)) * radius, y: w + CGFloat(sin(angle)) * radius)
                    silhouette.draw(at: p)
                }
            }
            silhouette.draw(at: CGPoint(x: w, y: w))
            image.draw(at: CGPoint(x: w, y: w))
        }
    }
}

extension UIImage {
    /// Pixel size (UIImage.size is in points).
    var pixelSize: CGSize { CGSize(width: size.width * scale, height: size.height * scale) }

    /// Upright orientation, scale 1, longest side ≤ maxDimension pixels.
    func normalized(maxDimension: CGFloat) -> UIImage {
        let px = pixelSize
        let factor = min(1, maxDimension / max(px.width, px.height, 1))
        let target = CGSize(width: max(1, (px.width * factor).rounded()), height: max(1, (px.height * factor).rounded()))
        return ImageUtils.renderer(target).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }

    func resized(to target: CGSize) -> UIImage {
        ImageUtils.renderer(target).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// Crops using pixel coordinates. Expects an upright (normalized) image.
    func cropped(to rect: CGRect) -> UIImage {
        guard let cg = cgImage?.cropping(to: rect) else { return self }
        return UIImage(cgImage: cg)
    }

    func roundedCorners(fraction: CGFloat) -> UIImage {
        let px = pixelSize
        return ImageUtils.renderer(px).image { _ in
            let rect = CGRect(origin: .zero, size: px)
            UIBezierPath(roundedRect: rect, cornerRadius: min(px.width, px.height) * fraction).addClip()
            draw(in: rect)
        }
    }
}

extension UIColor {
    /// Parses "#RRGGBB" or "RRGGBB".
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let value = UInt32(s, radix: 16) else { return nil }
        self.init(red: CGFloat((value >> 16) & 0xFF) / 255,
                  green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255,
                  alpha: 1)
    }
}
