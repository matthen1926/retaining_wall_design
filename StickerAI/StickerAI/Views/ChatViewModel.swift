import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ChatViewModel: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var draft = ""
    @Published var pending: [Attachment] = []
    @Published var wantsAnimated = false
    @Published var isBusy = false
    @Published var status = ""

    /// Raw Messages API history (user turns with images, assistant `content` arrays as returned).
    private var apiHistory: [[String: Any]] = []
    private var attachments: [Int: Attachment] = [:]
    private var nextIndex = 1

    var canSend: Bool {
        !isBusy && !(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pending.isEmpty)
    }

    func reset() {
        guard !isBusy else { return }
        messages = []
        pending = []
        draft = ""
        apiHistory = []
        attachments = [:]
        nextIndex = 1
    }

    func removePending(_ attachment: Attachment) {
        pending.removeAll { $0.id == attachment.id }
    }

    func addPicked(_ items: [PhotosPickerItem]) async {
        for item in items {
            do {
                if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                    guard let movie = try await item.loadTransferable(type: PickedMovie.self) else { continue }
                    let duration = try await VideoFrameExtractor.duration(of: movie.url)
                    let thumb = try await VideoFrameExtractor.frames(url: movie.url, times: [0], maxDimension: 512).first
                    pending.append(Attachment(index: nextIndex, kind: .video, image: thumb ?? UIImage(),
                                              videoURL: movie.url, duration: duration))
                } else if let data = try await item.loadTransferable(type: Data.self),
                          let image = UIImage(data: data) {
                    pending.append(Attachment(index: nextIndex, kind: .photo,
                                              image: image.normalized(maxDimension: 2048),
                                              videoURL: nil, duration: 0))
                } else {
                    continue
                }
                nextIndex += 1
            } catch {
                messages.append(ChatMessage(role: .assistant, text: "⚠️ 讀取唔到檔案：\(error.localizedDescription)",
                                            isError: true))
            }
        }
    }

    func send(store: StickerStore, config: ClaudeConfig) async {
        guard canSend else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let newAttachments = pending
        draft = ""
        pending = []
        messages.append(ChatMessage(role: .user, text: text, attachments: newAttachments))
        for a in newAttachments { attachments[a.index] = a }

        isBusy = true
        defer { isBusy = false; status = "" }

        // 1. Ask Claude what to make.
        let response: DirectorResponse
        do {
            status = "整理相片／影片…"
            let content = try await StickerDirector.userContent(text: text, attachments: newAttachments,
                                                                wantsAnimated: wantsAnimated)
            apiHistory.append(["role": "user", "content": content])
            status = "AI 構思緊…"
            let result = try await StickerDirector.ask(history: apiHistory, config: config)
            response = result.response
            apiHistory.append(["role": "assistant", "content": result.assistantContent])
        } catch {
            // Keep the history alternating user/assistant.
            if (apiHistory.last?["role"] as? String) == "user" { apiHistory.removeLast() }
            messages.append(ChatMessage(role: .assistant, text: "⚠️ \(error.localizedDescription)", isError: true))
            return
        }

        messages.append(ChatMessage(role: .assistant, text: response.reply))
        let messageIndex = messages.count - 1

        // 2. Build each sticker on-device.
        let factory = StickerFactory()
        let snapshot = attachments
        for (i, spec) in response.stickers.enumerated() {
            status = "製作貼圖 \(i + 1)/\(response.stickers.count)…"
            do {
                let rendered = try await factory.make(spec: spec, attachments: snapshot)
                let item = try store.add(rendered: rendered, emojis: spec.cleanEmojis,
                                         accessibilityText: spec.accessibilityText)
                messages[messageIndex].stickerIDs.append(item.id)
            } catch {
                messages[messageIndex].failures.append("第 \(i + 1) 張失敗：\(error.localizedDescription)")
            }
        }
    }
}
