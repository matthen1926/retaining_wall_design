import AVFoundation
import CoreImage
import CoreTransferable
import UIKit
import UniformTypeIdentifiers
import Vision
import WebKit

// MARK: - Subject cut-out (on-device, Vision)

enum SubjectLifter {
    private static let ciContext = CIContext()

    /// Returns the image with everything except the foreground subject(s) made transparent,
    /// at the original size. `nil` when no subject is found (or on the Simulator, where the
    /// request is not supported).
    static func lift(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        do {
            try handler.perform([request])
            guard let observation = request.results?.first, !observation.allInstances.isEmpty else { return nil }
            let buffer = try observation.generateMaskedImage(
                ofInstances: observation.allInstances, from: handler, croppedToInstancesExtent: false)
            let ci = CIImage(cvPixelBuffer: buffer)
            guard let out = ciContext.createCGImage(ci, from: ci.extent) else { return nil }
            return UIImage(cgImage: out)
        } catch {
            return nil
        }
    }
}

// MARK: - Video frames

enum VideoFrameExtractor {
    static func duration(of url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url)
        return try await asset.load(.duration).seconds
    }

    static func frames(url: URL, times: [Double], maxDimension: CGFloat) async throws -> [UIImage] {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxDimension, height: maxDimension)
        let tolerance = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        var images: [UIImage] = []
        for t in times {
            let (cg, _) = try await generator.image(at: CMTime(seconds: t, preferredTimescale: 600))
            images.append(UIImage(cgImage: cg))
        }
        return images
    }
}

/// Lets PhotosPicker hand us a video file.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(ext)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return PickedMovie(url: dest)
        }
    }
}

// MARK: - SVG → image (for Claude-drawn illustrations)

@MainActor
final class SVGRenderer: NSObject, WKNavigationDelegate {
    private var loadContinuation: CheckedContinuation<Void, Error>?

    static func render(svg: String, size: CGFloat = 512) async throws -> UIImage {
        try await SVGRenderer().render(svg: svg, size: size)
    }

    private func render(svg: String, size: CGFloat) async throws -> UIImage {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: size, height: size), configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.navigationDelegate = self

        // WebKit only paints views that are in a window; park it behind the app's UI.
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first
        window?.insertSubview(webView, at: 0)
        defer { webView.removeFromSuperview() }

        // No network, no scripts: the SVG is model output and is treated as untrusted.
        let cleaned = svg.replacingOccurrences(of: "<script", with: "<noscript", options: .caseInsensitive)
        let html = """
        <!doctype html><html><head>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:;">
        <meta name="viewport" content="width=\(Int(size)), initial-scale=1">
        <style>html,body{margin:0;padding:0;background:transparent;overflow:hidden}
        svg{display:block;width:\(Int(size))px;height:\(Int(size))px}</style>
        </head><body>\(cleaned)</body></html>
        """

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            loadContinuation = continuation
            webView.loadHTMLString(html, baseURL: nil)
        }
        try await Task.sleep(nanoseconds: 150_000_000)

        let snapshotConfig = WKSnapshotConfiguration()
        snapshotConfig.rect = CGRect(x: 0, y: 0, width: size, height: size)
        snapshotConfig.afterScreenUpdates = true
        let snapshot: UIImage = try await withCheckedThrowingContinuation { continuation in
            webView.takeSnapshot(with: snapshotConfig) { image, error in
                if let image {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: error ?? StickerError.renderFailed)
                }
            }
        }
        return snapshot.resized(to: CGSize(width: size, height: size))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadContinuation?.resume()
        loadContinuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadContinuation?.resume(throwing: error)
        loadContinuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadContinuation?.resume(throwing: error)
        loadContinuation = nil
    }
}
