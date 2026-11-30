import UIKit
import SDWebImage
import SDWebImageWebPCoder

enum StickerError: LocalizedError {
    case missingAttachment(Int)
    case emptySVG
    case renderFailed
    case encodeFailed

    var errorDescription: String? {
        switch self {
        case .missingAttachment(let i): return "搵唔到附件 #\(i)"
        case .emptySVG: return "AI 冇畫到圖"
        case .renderFailed: return "繪製貼圖失敗"
        case .encodeFailed: return "壓縮唔到 WhatsApp 要求嘅檔案大小"
        }
    }
}

/// Output of the pipeline. Both encodings are kept so the sticker fits either pack type.
struct RenderedSticker {
    let staticWebP: Data      // 512×512, ≤ 100 KB
    let animatedWebP: Data    // 512×512, ≤ 500 KB
    let preview: UIImage      // first frame
    let isAnimated: Bool
}

/// Turns a `StickerSpec` into WhatsApp-ready WebP files, entirely on-device.
struct StickerFactory {
    static let videoClipLength = 2.4
    static let videoFPS = 10.0

    func make(spec: StickerSpec, attachments: [Int: Attachment]) async throws -> RenderedSticker {
        let animation = spec.animationKind

        // 1. Subject frames (transparent background where possible).
        let subjects: [UIImage]
        switch spec.sourceKind {
        case .illustration:
            guard !spec.svg.isEmpty else { throw StickerError.emptySVG }
            let drawing = try await SVGRenderer.render(svg: spec.svg)
            let bounds = ImageUtils.alphaBounds(drawing) ?? CGRect(x: 0, y: 0, width: 512, height: 512)
            subjects = [drawing.cropped(to: bounds)]

        case .photo, .video:
            let attachment = try resolve(spec: spec, attachments: attachments)
            let frames: [UIImage]
            if attachment.kind == .video, let url = attachment.videoURL {
                let times = clipTimes(start: spec.videoStartSeconds, duration: attachment.duration,
                                      single: spec.sourceKind == .photo)
                frames = try await VideoFrameExtractor.frames(url: url, times: times, maxDimension: 720)
            } else {
                frames = [attachment.image.normalized(maxDimension: 1536)]
            }
            subjects = cutOut(frames, removeBackground: spec.removeBackground)
        }
        guard !subjects.isEmpty else { throw StickerError.renderFailed }

        // 2. Caption.
        let hasCaption = !spec.caption.trimmingCharacters(in: .whitespaces).isEmpty && spec.captionPosition != "none"
        let caption = hasCaption
            ? CaptionRenderer.render(spec.caption, color: UIColor(hex: spec.captionColor) ?? .systemYellow,
                                     maxSize: CGSize(width: 480, height: 150))
            : nil

        // 3. Layout + compose frames.
        let layout = StickerComposer.layout(subjectAspect: subjects[0].pixelSize, caption: caption,
                                            position: spec.captionPosition, animation: animation)
        let prepared = subjects.map { StickerComposer.prepare($0, in: layout.subjectBox) }

        var frames: [UIImage] = []
        let frameDuration: Double
        if prepared.count > 1 {
            frameDuration = 1 / Self.videoFPS
            for (i, subject) in prepared.enumerated() {
                let t = Double(i) / Double(prepared.count)
                frames.append(StickerComposer.compose(subject: subject, layout: layout,
                                                      transform: animation.transform(at: t), caption: caption))
            }
        } else {
            frameDuration = animation.frameDuration
            for i in 0..<animation.frameCount {
                let t = Double(i) / Double(animation.frameCount)
                frames.append(StickerComposer.compose(subject: prepared[0], layout: layout,
                                                      transform: animation.transform(at: t), caption: caption))
            }
        }

        // 4. Encode.
        guard let staticData = WebPEncoder.encodeStatic(frames[0]),
              let animatedData = WebPEncoder.encodeAnimated(frames, frameDuration: frameDuration)
        else { throw StickerError.encodeFailed }

        return RenderedSticker(staticWebP: staticData, animatedWebP: animatedData,
                               preview: frames[0], isAnimated: frames.count > 1)
    }

    // MARK: steps

    private func resolve(spec: StickerSpec, attachments: [Int: Attachment]) throws -> Attachment {
        if let exact = attachments[spec.attachmentIndex] { return exact }
        // Fall back to the most recent attachment of the right kind.
        let wantVideo = spec.sourceKind == .video
        if let latest = attachments.values
            .filter({ ($0.kind == .video) == wantVideo })
            .max(by: { $0.index < $1.index }) {
            return latest
        }
        if let any = attachments.values.max(by: { $0.index < $1.index }) { return any }
        throw StickerError.missingAttachment(spec.attachmentIndex)
    }

    private func clipTimes(start: Double, duration: Double, single: Bool) -> [Double] {
        let begin = max(0, min(start, max(0, duration - 0.1)))
        if single || duration < 0.3 { return [begin] }
        let end = min(duration - 0.05, begin + Self.videoClipLength)
        let times = Array(stride(from: begin, to: end, by: 1 / Self.videoFPS))
        return times.isEmpty ? [begin] : times
    }

    /// Removes the background from every frame. If that fails for too many frames,
    /// falls back to rounded-corner photos so the sticker is still usable.
    private func cutOut(_ frames: [UIImage], removeBackground: Bool) -> [UIImage] {
        if removeBackground {
            let lifted = frames.map { SubjectLifter.lift($0) }
            let ok = lifted.compactMap { $0 }
            if !ok.isEmpty, Double(ok.count) >= Double(frames.count) * 0.7 {
                let filled: [UIImage] = zip(lifted, frames).map { liftedFrame, original in
                    liftedFrame ?? ImageUtils.renderer(original.pixelSize).image { _ in }
                }
                if let bounds = ImageUtils.unionAlphaBounds(filled) {
                    return filled.map { $0.cropped(to: bounds) }
                }
            }
        }
        return frames.map { $0.roundedCorners(fraction: 0.08) }
    }
}

// MARK: - Composition

enum StickerComposer {
    static let canvas: CGFloat = 512
    static let margin: CGFloat = 16      // WhatsApp recommends a 16 px margin
    static let outline: CGFloat = 10

    struct Layout {
        let subjectBox: CGRect
        let captionRect: CGRect?
    }

    static func layout(subjectAspect: CGSize, caption: UIImage?, position: String, animation: StickerAnimation) -> Layout {
        let inner = CGRect(x: margin, y: margin, width: canvas - 2 * margin, height: canvas - 2 * margin)
        var box = inner
        var captionRect: CGRect?
        if let caption {
            let size = caption.pixelSize
            let x = (canvas - size.width) / 2
            let overlap = size.height * 0.65   // caption may overlap the subject a little, meme style
            if position == "top" {
                captionRect = CGRect(x: x, y: margin, width: size.width, height: size.height)
                box.origin.y += overlap
                box.size.height -= overlap
            } else {
                captionRect = CGRect(x: x, y: canvas - margin - size.height, width: size.width, height: size.height)
                box.size.height -= overlap
            }
        }
        let shrink = animation.safeScale
        box = box.insetBy(dx: box.width * (1 - shrink) / 2, dy: box.height * (1 - shrink) / 2)
        return Layout(subjectBox: box, captionRect: captionRect)
    }

    /// Scales the subject to fit `box` (outline included) and adds the white sticker outline.
    static func prepare(_ subject: UIImage, in box: CGRect) -> UIImage {
        let px = subject.pixelSize
        let avail = CGSize(width: box.width - 2 * outline, height: box.height - 2 * outline)
        let factor = min(avail.width / max(px.width, 1), avail.height / max(px.height, 1))
        let target = CGSize(width: max(1, floor(px.width * factor)), height: max(1, floor(px.height * factor)))
        return ImageUtils.outlined(subject.resized(to: target), width: outline)
    }

    static func compose(subject: UIImage, layout: Layout, transform: AnimTransform, caption: UIImage?) -> UIImage {
        ImageUtils.renderer(CGSize(width: canvas, height: canvas)).image { ctx in
            let cg = ctx.cgContext
            let box = layout.subjectBox
            let size = subject.pixelSize

            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: 4), blur: 8,
                         color: UIColor.black.withAlphaComponent(0.25).cgColor)
            cg.translateBy(x: box.midX + transform.dx, y: box.midY + transform.dy)
            cg.rotate(by: transform.rotation)
            cg.scaleBy(x: transform.sx, y: transform.sy)
            subject.draw(in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
            cg.restoreGState()

            if let caption, let rect = layout.captionRect {
                caption.draw(in: rect)
            }
        }
    }
}

// MARK: - Caption

enum CaptionRenderer {
    static func render(_ text: String, color: UIColor, maxSize: CGSize) -> UIImage? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        let stroke: CGFloat = 9
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping

        func font(_ size: CGFloat) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: .black)
            guard let rounded = base.fontDescriptor.withDesign(.rounded) else { return base }
            return UIFont(descriptor: rounded, size: size)
        }

        // Shrink the font until the text fits in at most two lines.
        var fontSize: CGFloat = 84
        var textSize = CGSize.zero
        let maxTextWidth = maxSize.width - 2 * stroke
        while true {
            let f = font(fontSize)
            let bounds = (text as NSString).boundingRect(
                with: CGSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: f, .paragraphStyle: paragraph], context: nil)
            textSize = CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
            let lines = bounds.height / f.lineHeight
            if (textSize.height + 2 * stroke <= maxSize.height && lines < 2.5) || fontSize <= 24 { break }
            fontSize -= 4
        }

        let f = font(fontSize)
        let imageSize = CGSize(width: min(maxSize.width, textSize.width + 2 * stroke + 4),
                               height: min(maxSize.height, textSize.height + 2 * stroke + 4))
        let textRect = CGRect(x: stroke + 2, y: stroke + 2, width: imageSize.width - 2 * stroke - 4, height: textSize.height)

        // strokeWidth is a percentage of the font size, and the stroke is centred on the glyph edge.
        func strokePercent(_ px: CGFloat) -> CGFloat { px * 2 / fontSize * 100 }

        return ImageUtils.renderer(imageSize).image { ctx in
            ctx.cgContext.setLineJoin(.round)
            let layers: [[NSAttributedString.Key: Any]] = [
                [.font: f, .paragraphStyle: paragraph,
                 .strokeColor: UIColor.black.withAlphaComponent(0.35), .strokeWidth: strokePercent(stroke + 2)],
                [.font: f, .paragraphStyle: paragraph,
                 .strokeColor: UIColor.white, .strokeWidth: strokePercent(stroke)],
                [.font: f, .paragraphStyle: paragraph, .foregroundColor: color],
            ]
            for attributes in layers {
                (text as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading],
                                        attributes: attributes, context: nil)
            }
        }
    }
}

// MARK: - WebP

enum WebPEncoder {
    static let maxStaticBytes = 100 * 1024
    static let maxAnimatedBytes = 500 * 1024
    private static let qualities: [Double] = [0.9, 0.8, 0.7, 0.6, 0.5, 0.4, 0.3, 0.2]

    static func encodeStatic(_ image: UIImage) -> Data? {
        for q in qualities {
            if let data = SDImageWebPCoder.shared.encodedData(with: image, format: .webP,
                                                              options: [.encodeCompressionQuality: q]),
               data.count <= maxStaticBytes {
                return data
            }
        }
        return nil
    }

    /// Lowers quality first, then drops every other frame, until the file fits in 500 KB.
    static func encodeAnimated(_ images: [UIImage], frameDuration: Double) -> Data? {
        var frames = images
        var duration = max(frameDuration, 0.02)
        if frames.count == 1 {          // an "animated" pack still needs animated files
            frames = [images[0], images[0]]
            duration = 0.5
        }
        while true {
            let sdFrames = frames.map { SDImageFrame(image: $0, duration: duration) }
            for q in qualities.dropFirst() {
                if let data = SDImageWebPCoder.shared.encodedData(with: sdFrames, loopCount: 0, format: .webP,
                                                                  options: [.encodeCompressionQuality: q]),
                   data.count <= maxAnimatedBytes {
                    return data
                }
            }
            guard frames.count > 4 else { return nil }
            frames = frames.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
            duration *= 2
        }
    }
}
