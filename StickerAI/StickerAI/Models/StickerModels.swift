import Foundation
import UIKit

// MARK: - Persisted library

/// A finished sticker. Every sticker is stored in two encodings so it can go into
/// either kind of WhatsApp pack (packs must be all-static or all-animated).
struct StickerItem: Codable, Identifiable, Hashable {
    let id: UUID
    var emojis: [String]
    var accessibilityText: String
    /// True when the sticker has motion (video source or a procedural animation).
    var isAnimated: Bool
    let createdAt: Date
}

struct StickerPack: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var publisher: String
    var isAnimated: Bool
    var stickerIDs: [UUID]
    var trayStickerID: UUID?

    /// WhatsApp identifier: ≤128 chars, letters/digits/underscore only to be safe.
    var whatsAppIdentifier: String {
        "stickerai_" + id.uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    }

    static let minStickers = 3
    static let maxStickers = 30
}

// MARK: - Chat

struct Attachment: Identifiable {
    enum Kind { case photo, video }

    let id = UUID()
    /// 1-based number shown to Claude as "Attachment #N". Unique within a chat session.
    let index: Int
    let kind: Kind
    /// The photo itself, or the first frame of the video (used as a thumbnail).
    let image: UIImage
    let videoURL: URL?
    let duration: Double
}

struct ChatMessage: Identifiable {
    enum Role { case user, assistant }

    let id = UUID()
    let role: Role
    var text: String
    var attachments: [Attachment] = []
    var stickerIDs: [UUID] = []
    var failures: [String] = []
    var isError = false
}

// MARK: - Claude "director" output

/// One sticker Claude wants the app to make. Mirrors `StickerDirector.schema`.
struct StickerSpec: Decodable {
    enum Source: String { case photo, video, illustration }

    let source: String
    let attachmentIndex: Int
    let removeBackground: Bool
    let caption: String
    let captionPosition: String
    let captionColor: String
    let emojis: [String]
    let animation: String
    let videoStartSeconds: Double
    let svg: String
    let accessibilityText: String

    var sourceKind: Source { Source(rawValue: source) ?? .illustration }
    var animationKind: StickerAnimation { StickerAnimation(rawValue: animation) ?? .none }

    /// WhatsApp allows up to 3 emojis per sticker.
    var cleanEmojis: [String] {
        let valid = emojis
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { s in
                guard let first = s.unicodeScalars.first else { return false }
                return first.properties.isEmojiPresentation
                    || (first.properties.isEmoji && first.value > 0x238C)
            }
        return Array(valid.prefix(3))
    }
}

struct DirectorResponse: Decodable {
    let reply: String
    let stickers: [StickerSpec]
}
