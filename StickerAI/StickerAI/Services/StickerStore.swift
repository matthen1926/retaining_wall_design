import Foundation
import UIKit

/// Sticker library + packs, persisted in Application Support.
@MainActor
final class StickerStore: ObservableObject {
    @Published private(set) var stickers: [StickerItem] = []
    @Published private(set) var packs: [StickerPack] = []

    private struct LibraryFile: Codable {
        var stickers: [StickerItem]
        var packs: [StickerPack]
    }

    private let root: URL
    private var libraryURL: URL { root.appendingPathComponent("library.json") }

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = support.appendingPathComponent("StickerAI", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: libraryURL),
           let file = try? JSONDecoder().decode(LibraryFile.self, from: data) {
            stickers = file.stickers
            packs = file.packs
        }
    }

    // MARK: files

    func staticURL(_ id: UUID) -> URL { root.appendingPathComponent("\(id.uuidString).static.webp") }
    func animatedURL(_ id: UUID) -> URL { root.appendingPathComponent("\(id.uuidString).anim.webp") }
    func previewURL(_ id: UUID) -> URL { root.appendingPathComponent("\(id.uuidString).preview.png") }

    /// The file to show in the UI.
    func displayURL(_ item: StickerItem) -> URL {
        item.isAnimated ? animatedURL(item.id) : staticURL(item.id)
    }

    func data(for item: StickerItem, animated: Bool) -> Data? {
        try? Data(contentsOf: animated ? animatedURL(item.id) : staticURL(item.id))
    }

    func sticker(_ id: UUID) -> StickerItem? { stickers.first { $0.id == id } }
    func pack(_ id: UUID) -> StickerPack? { packs.first { $0.id == id } }

    // MARK: stickers

    @discardableResult
    func add(rendered: RenderedSticker, emojis: [String], accessibilityText: String) throws -> StickerItem {
        let item = StickerItem(id: UUID(), emojis: emojis, accessibilityText: String(accessibilityText.prefix(120)),
                               isAnimated: rendered.isAnimated, createdAt: Date())
        try rendered.staticWebP.write(to: staticURL(item.id), options: .atomic)
        try rendered.animatedWebP.write(to: animatedURL(item.id), options: .atomic)
        try rendered.preview.pngData()?.write(to: previewURL(item.id), options: .atomic)
        stickers.insert(item, at: 0)
        save()
        return item
    }

    func updateEmojis(_ id: UUID, emojis: [String]) {
        guard let i = stickers.firstIndex(where: { $0.id == id }) else { return }
        stickers[i].emojis = Array(emojis.prefix(3))
        save()
    }

    func deleteSticker(_ id: UUID) {
        stickers.removeAll { $0.id == id }
        for i in packs.indices {
            packs[i].stickerIDs.removeAll { $0 == id }
            if packs[i].trayStickerID == id { packs[i].trayStickerID = nil }
        }
        for url in [staticURL(id), animatedURL(id), previewURL(id)] {
            try? FileManager.default.removeItem(at: url)
        }
        save()
    }

    // MARK: packs

    @discardableResult
    func createPack(name: String, publisher: String, isAnimated: Bool) -> StickerPack {
        let pack = StickerPack(id: UUID(), name: name, publisher: publisher, isAnimated: isAnimated,
                               stickerIDs: [], trayStickerID: nil)
        packs.insert(pack, at: 0)
        save()
        return pack
    }

    func updatePack(_ pack: StickerPack) {
        guard let i = packs.firstIndex(where: { $0.id == pack.id }) else { return }
        packs[i] = pack
        save()
    }

    func deletePack(_ id: UUID) {
        packs.removeAll { $0.id == id }
        save()
    }

    enum AddResult { case added, alreadyInPack, packFull }

    @discardableResult
    func add(stickerID: UUID, toPack packID: UUID) -> AddResult {
        guard let i = packs.firstIndex(where: { $0.id == packID }) else { return .packFull }
        if packs[i].stickerIDs.contains(stickerID) { return .alreadyInPack }
        if packs[i].stickerIDs.count >= StickerPack.maxStickers { return .packFull }
        packs[i].stickerIDs.append(stickerID)
        save()
        return .added
    }

    func remove(stickerID: UUID, fromPack packID: UUID) {
        guard let i = packs.firstIndex(where: { $0.id == packID }) else { return }
        packs[i].stickerIDs.removeAll { $0 == stickerID }
        if packs[i].trayStickerID == stickerID { packs[i].trayStickerID = nil }
        save()
    }

    /// 96×96 PNG tray icon (WhatsApp limit: 50 KB).
    func trayPNG(for pack: StickerPack) -> Data? {
        guard let id = pack.trayStickerID ?? pack.stickerIDs.first,
              let data = try? Data(contentsOf: previewURL(id)),
              let image = UIImage(data: data) else { return nil }
        return image.resized(to: CGSize(width: 96, height: 96)).pngData()
    }

    private func save() {
        let file = LibraryFile(stickers: stickers, packs: packs)
        if let data = try? JSONEncoder().encode(file) {
            try? data.write(to: libraryURL, options: .atomic)
        }
    }
}
