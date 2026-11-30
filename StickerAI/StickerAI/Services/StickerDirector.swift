import Foundation
import UIKit

/// Talks to Claude: turns the chat (text + photos + video keyframes) into sticker specs.
enum StickerDirector {

    static let systemPrompt = """
    You are the creative director inside an iPhone app that turns a conversation, photos and \
    videos into WhatsApp stickers. You see the user's messages and their attachments \
    (photos, or keyframes of videos labelled with timestamps). You decide what stickers to make; \
    the app then builds them on-device.

    What the app can do with each sticker you specify:
    - source "photo": take attachment #N (a photo), optionally cut out the main subject \
      (remove_background), add a thick white sticker outline, a caption and an optional loop animation.
    - source "video": take a ~2.4 s clip of attachment #N starting at video_start_seconds, \
      optionally cut out the subject in every frame, and make an animated sticker.
    - source "illustration": draw the sticker yourself as SVG (no photo needed). Use this when \
      the user describes something to draw, or asks for a cartoon / emoji-style sticker.
    - Captions are rendered by the app in a bold rounded font with a white outline.

    How to respond (always JSON matching the schema):
    - reply: a short, friendly message in the same language and tone as the user \
      (if they write Cantonese, reply in Cantonese with Traditional Chinese characters). \
      Say briefly what you made, or ask one clarifying question.
    - stickers: the stickers to make now. Make 1–6 per turn (default 3–4 when the user asks for \
      "a set"). Use an empty array when you are only chatting or need clarification first.

    Sticker fields:
    - attachment_index: the attachment number for photo/video sources, 0 for illustrations. \
      Attachments from earlier turns can be reused.
    - remove_background: true to cut out people, pets or objects; false for scenery, screenshots \
      or when the whole picture matters.
    - caption: short punchy text, like a meme or chat reaction (≤ 8 CJK characters or ≤ 18 \
      Latin characters). Use the user's language and slang. "" for no caption.
    - caption_position: "top", "bottom" or "none" (use "none" when caption is "").
    - caption_color: a hex colour such as "#FF3B30" that reads well with a white outline.
    - emojis: 1–3 emojis that describe the sticker's emotion (WhatsApp uses them for search).
    - animation: a loop animation for the subject, or "none" for a static sticker. \
      Choose a fitting one when the user wants animated stickers. For video sources the motion \
      comes from the video, so usually use "none".
    - video_start_seconds: for video sources, where the most expressive ~2.4 s moment starts, \
      based on the keyframe timestamps. 0 otherwise.
    - svg: for illustrations only (otherwise ""): one complete, self-contained SVG with \
      viewBox="0 0 512 512", a transparent background, no <script>, no external images, links or \
      fonts, and no text (the app adds the caption). Style: bold kawaii/cartoon sticker art, flat \
      colours, thick dark outlines, expressive face, subject filling the canvas with ~40 px margin. \
      Keep each SVG under about 6 KB.
    - accessibility_text: a plain description of the sticker for screen readers (≤ 100 characters, \
      no emojis).

    Make sets feel consistent (same style, varied emotions/captions). Never make stickers that \
    demean real people or contain hateful, sexual or violent content.
    """

    static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "reply": ["type": "string"],
            "stickers": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "source": ["type": "string", "enum": ["photo", "video", "illustration"]] as [String: Any],
                        "attachment_index": ["type": "integer"],
                        "remove_background": ["type": "boolean"],
                        "caption": ["type": "string"],
                        "caption_position": ["type": "string", "enum": ["top", "bottom", "none"]] as [String: Any],
                        "caption_color": ["type": "string"],
                        "emojis": ["type": "array", "items": ["type": "string"]] as [String: Any],
                        "animation": ["type": "string", "enum": StickerAnimation.allCases.map(\.rawValue)] as [String: Any],
                        "video_start_seconds": ["type": "number"],
                        "svg": ["type": "string"],
                        "accessibility_text": ["type": "string"],
                    ] as [String: Any],
                    "required": [
                        "source", "attachment_index", "remove_background", "caption",
                        "caption_position", "caption_color", "emojis", "animation",
                        "video_start_seconds", "svg", "accessibility_text",
                    ],
                    "additionalProperties": false,
                ] as [String: Any],
            ] as [String: Any],
        ] as [String: Any],
        "required": ["reply", "stickers"],
        "additionalProperties": false,
    ]

    /// Builds the content blocks for one user turn.
    static func userContent(text: String, attachments: [Attachment], wantsAnimated: Bool) async throws -> [[String: Any]] {
        var blocks: [[String: Any]] = []
        for attachment in attachments {
            switch attachment.kind {
            case .photo:
                blocks.append(textBlock("Attachment #\(attachment.index) (photo):"))
                blocks.append(imageBlock(attachment.image))
            case .video:
                guard let url = attachment.videoURL else { continue }
                let times = keyframeTimes(duration: attachment.duration, count: 4)
                let frames = try await VideoFrameExtractor.frames(url: url, times: times, maxDimension: 768)
                blocks.append(textBlock("Attachment #\(attachment.index) (video, \(format(attachment.duration)) s long). Keyframes:"))
                for (time, frame) in zip(times, frames) {
                    blocks.append(textBlock("t=\(format(time))s"))
                    blocks.append(imageBlock(frame))
                }
            }
        }
        var message = text.isEmpty ? "（用戶冇打字，請根據附件自行構思並製作貼圖）" : text
        if wantsAnimated {
            message += "\n\n[App note: the user switched on \"animated stickers\" — use animations or video clips.]"
        }
        blocks.append(textBlock(message))
        return blocks
    }

    static func ask(history: [[String: Any]], config: ClaudeConfig) async throws -> (response: DirectorResponse, assistantContent: [[String: Any]]) {
        let client = ClaudeClient(config: config)
        let result = try await client.createMessage(system: systemPrompt, messages: history, schema: schema)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let response = try? decoder.decode(DirectorResponse.self, from: Data(result.text.utf8)) else {
            throw ClaudeError.badResponse
        }
        return (response, result.content)
    }

    // MARK: helpers

    private static func textBlock(_ text: String) -> [String: Any] {
        ["type": "text", "text": text]
    }

    private static func imageBlock(_ image: UIImage) -> [String: Any] {
        let jpeg = image.normalized(maxDimension: 1024).jpegData(compressionQuality: 0.75) ?? Data()
        return [
            "type": "image",
            "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()] as [String: Any],
        ]
    }

    private static func keyframeTimes(duration: Double, count: Int) -> [Double] {
        guard duration > 0.2 else { return [0] }
        return (0..<count).map { i in min(duration - 0.05, duration * Double(i) / Double(count)) }
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
}
