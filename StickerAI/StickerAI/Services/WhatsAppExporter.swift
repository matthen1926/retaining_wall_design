import UIKit

/// Sends a sticker pack to WhatsApp using WhatsApp's official third-party mechanism:
/// put the pack JSON on the pasteboard under a private type, then open `whatsapp://stickerPack`.
/// (Same as WhatsApp's iOS sample app, `Interoperability.swift`.)
@MainActor
enum WhatsAppExporter {
    private static let pasteboardType = "net.whatsapp.third-party.sticker-pack"
    private static let openURL = URL(string: "whatsapp://stickerPack")!

    static var isWhatsAppInstalled: Bool {
        UIApplication.shared.canOpenURL(URL(string: "whatsapp://")!)
    }

    /// Human-readable reasons why the pack cannot be sent yet. Empty = ready.
    static func problems(for pack: StickerPack, store: StickerStore) -> [String] {
        var problems: [String] = []
        let count = pack.stickerIDs.count
        if count < StickerPack.minStickers {
            problems.append("最少要 \(StickerPack.minStickers) 張貼圖（仲差 \(StickerPack.minStickers - count) 張）")
        }
        if count > StickerPack.maxStickers {
            problems.append("最多只可以有 \(StickerPack.maxStickers) 張貼圖")
        }
        if pack.name.trimmingCharacters(in: .whitespaces).isEmpty { problems.append("貼圖包要有名") }
        if pack.name.count > 128 { problems.append("名稱太長（最多 128 字）") }
        if pack.publisher.count > 128 { problems.append("作者名太長（最多 128 字）") }
        let limit = pack.isAnimated ? WebPEncoder.maxAnimatedBytes : WebPEncoder.maxStaticBytes
        for id in pack.stickerIDs {
            guard let item = store.sticker(id), let data = store.data(for: item, animated: pack.isAnimated) else {
                problems.append("有貼圖檔案唔見咗")
                continue
            }
            if data.count > limit { problems.append("有貼圖超過 \(limit / 1024)KB") }
        }
        if let tray = store.trayPNG(for: pack), tray.count > 50 * 1024 {
            problems.append("封面圖超過 50KB")
        }
        return problems
    }

    enum ExportError: LocalizedError {
        case notInstalled
        case invalid([String])
        case encodingFailed

        var errorDescription: String? {
            switch self {
            case .notInstalled: return "部機未裝 WhatsApp。"
            case .invalid(let p): return p.joined(separator: "\n")
            case .encodingFailed: return "準備貼圖包失敗。"
            }
        }
    }

    static func send(_ pack: StickerPack, store: StickerStore) throws {
        guard isWhatsAppInstalled else { throw ExportError.notInstalled }
        let issues = problems(for: pack, store: store)
        guard issues.isEmpty else { throw ExportError.invalid(issues) }
        guard let tray = store.trayPNG(for: pack) else { throw ExportError.encodingFailed }

        var stickers: [[String: Any]] = []
        for id in pack.stickerIDs {
            guard let item = store.sticker(id), let data = store.data(for: item, animated: pack.isAnimated) else {
                throw ExportError.encodingFailed
            }
            var entry: [String: Any] = ["image_data": data.base64EncodedString()]
            if !item.emojis.isEmpty { entry["emojis"] = Array(item.emojis.prefix(3)) }
            if !item.accessibilityText.isEmpty {
                entry["accessibility_text"] = String(item.accessibilityText.prefix(pack.isAnimated ? 255 : 125))
            }
            stickers.append(entry)
        }

        let json: [String: Any] = [
            "identifier": pack.whatsAppIdentifier,
            "name": pack.name,
            "publisher": pack.publisher,
            "tray_image": tray.base64EncodedString(),
            "animated_sticker_pack": pack.isAnimated,
            "stickers": stickers,
        ]
        let payload = try JSONSerialization.data(withJSONObject: json)

        UIPasteboard.general.setItems(
            [[pasteboardType: payload]],
            options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 60)]
        )
        UIApplication.shared.open(openURL)
    }
}
