import SDWebImage
import SwiftUI

/// Plays static or animated WebP files.
struct StickerImageView: UIViewRepresentable {
    let url: URL

    final class Coordinator { var url: URL? }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SDAnimatedImageView {
        let view = SDAnimatedImageView()
        view.contentMode = .scaleAspectFit
        view.clipsToBounds = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        return view
    }

    func updateUIView(_ view: SDAnimatedImageView, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        view.image = SDAnimatedImage(contentsOfFile: url.path)
    }
}

struct StickerThumb: View {
    @EnvironmentObject private var store: StickerStore
    let item: StickerItem
    var forceStatic = false

    var body: some View {
        let url = forceStatic ? store.staticURL(item.id) : store.displayURL(item)
        StickerImageView(url: url)
            .aspectRatio(1, contentMode: .fit)
            .padding(6)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14))
            .overlay(alignment: .topTrailing) {
                if item.isAnimated && !forceStatic {
                    Image(systemName: "play.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(5)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if !item.emojis.isEmpty {
                    Text(item.emojis.joined())
                        .font(.caption2)
                        .padding(4)
                }
            }
            .accessibilityLabel(item.accessibilityText)
    }
}

/// Shown after tapping a freshly generated sticker.
struct AddToPackSheet: View {
    @EnvironmentObject private var store: StickerStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    let sticker: StickerItem

    @State private var newPackName = ""
    @State private var note: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Spacer()
                        StickerThumb(item: sticker).frame(width: 180, height: 180)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                    if let note {
                        Text(note).font(.footnote).foregroundStyle(.secondary)
                    }
                }

                if !store.packs.isEmpty {
                    Section("加入現有貼圖包") {
                        ForEach(store.packs) { pack in
                            Button { add(to: pack) } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(pack.name).foregroundStyle(.primary)
                                        Text("\(pack.isAnimated ? "動態" : "靜態") · \(pack.stickerIDs.count)/\(StickerPack.maxStickers) 張")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if pack.stickerIDs.contains(sticker.id) {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("新增貼圖包（\(sticker.isAnimated ? "動態" : "靜態")）") {
                    TextField("貼圖包名稱", text: $newPackName)
                    Button("建立並加入") {
                        let pack = store.createPack(name: newPackName.isEmpty ? "我的貼圖" : newPackName,
                                                    publisher: settings.publisher,
                                                    isAnimated: sticker.isAnimated)
                        add(to: pack)
                        newPackName = ""
                    }
                }

                Section {
                    Button("刪除呢張貼圖", role: .destructive) {
                        store.deleteSticker(sticker.id)
                        dismiss()
                    }
                }
            }
            .navigationTitle("加入貼圖包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func add(to pack: StickerPack) {
        switch store.add(stickerID: sticker.id, toPack: pack.id) {
        case .added:
            if sticker.isAnimated && !pack.isAnimated {
                note = "已加入「\(pack.name)」。呢個係靜態貼圖包，所以會用第一格畫面。"
            } else {
                note = "已加入「\(pack.name)」✅"
            }
        case .alreadyInPack:
            note = "「\(pack.name)」已經有呢張貼圖。"
        case .packFull:
            note = "「\(pack.name)」已經滿 \(StickerPack.maxStickers) 張。"
        }
    }
}
