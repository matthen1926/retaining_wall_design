import SwiftUI

struct PacksView: View {
    @EnvironmentObject private var store: StickerStore
    @State private var showNewPack = false

    var body: some View {
        NavigationStack {
            List {
                if store.packs.isEmpty {
                    ContentUnavailableView("未有貼圖包", systemImage: "square.grid.2x2",
                                           description: Text("喺「創作」整好貼圖之後，撳貼圖就可以加入貼圖包。"))
                }
                ForEach(store.packs) { pack in
                    NavigationLink(value: pack.id) { PackRow(pack: pack) }
                }
                .onDelete { offsets in
                    offsets.map { store.packs[$0].id }.forEach(store.deletePack)
                }

                if !store.stickers.isEmpty {
                    Section("所有貼圖（\(store.stickers.count)）") {
                        LibraryGrid()
                    }
                }
            }
            .navigationTitle("貼圖包")
            .navigationDestination(for: UUID.self) { PackDetailView(packID: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showNewPack = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showNewPack) { NewPackSheet() }
        }
    }
}

private struct PackRow: View {
    @EnvironmentObject private var store: StickerStore
    let pack: StickerPack

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let id = pack.trayStickerID ?? pack.stickerIDs.first, let item = store.sticker(id) {
                    StickerThumb(item: item, forceStatic: true)
                } else {
                    RoundedRectangle(cornerRadius: 12).fill(Color(.tertiarySystemFill))
                        .overlay(Image(systemName: "face.smiling").foregroundStyle(.secondary))
                }
            }
            .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 2) {
                Text(pack.name).font(.headline)
                Text("\(pack.isAnimated ? "動態" : "靜態") · \(pack.stickerIDs.count) 張 · \(pack.publisher)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct LibraryGrid: View {
    @EnvironmentObject private var store: StickerStore
    @State private var selected: StickerItem?
    private let columns = [GridItem(.adaptive(minimum: 72), spacing: 8)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(store.stickers) { item in
                Button { selected = item } label: { StickerThumb(item: item) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .sheet(item: $selected) { AddToPackSheet(sticker: $0) }
    }
}

struct NewPackSheet: View {
    @EnvironmentObject private var store: StickerStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var publisher = ""
    @State private var isAnimated = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("貼圖包名稱", text: $name)
                TextField("作者", text: $publisher)
                Picker("類型", selection: $isAnimated) {
                    Text("靜態").tag(false)
                    Text("動態").tag(true)
                }
                .pickerStyle(.segmented)
                Text("WhatsApp 規定每個貼圖包只可以全部係靜態或者全部係動態，每包 3–30 張。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("新增貼圖包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("建立") {
                        store.createPack(name: name.isEmpty ? "我的貼圖" : name,
                                         publisher: publisher.isEmpty ? settings.publisher : publisher,
                                         isAnimated: isAnimated)
                        dismiss()
                    }
                }
            }
            .onAppear { publisher = settings.publisher }
        }
        .presentationDetents([.medium])
    }
}

struct PackDetailView: View {
    @EnvironmentObject private var store: StickerStore
    let packID: UUID

    @State private var showLibrary = false
    @State private var exportError: String?
    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 10)]

    var body: some View {
        if let pack = store.pack(packID) {
            let problems = WhatsAppExporter.problems(for: pack, store: store)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("貼圖包名稱", text: binding(pack, \.name))
                            .font(.title2.bold())
                        TextField("作者", text: binding(pack, \.publisher))
                            .foregroundStyle(.secondary)
                        Text("\(pack.isAnimated ? "動態" : "靜態")貼圖包 · \(pack.stickerIDs.count)/\(StickerPack.maxStickers) 張 · 長撳貼圖可以設為封面或移除")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(pack.stickerIDs, id: \.self) { id in
                            if let item = store.sticker(id) {
                                StickerThumb(item: item, forceStatic: !pack.isAnimated)
                                    .overlay(alignment: .topLeading) {
                                        if (pack.trayStickerID ?? pack.stickerIDs.first) == id {
                                            Image(systemName: "star.fill")
                                                .font(.caption)
                                                .foregroundStyle(.yellow)
                                                .padding(5)
                                        }
                                    }
                                    .contextMenu {
                                        Button("設為封面", systemImage: "star") {
                                            var p = pack; p.trayStickerID = id; store.updatePack(p)
                                        }
                                        Button("移出貼圖包", systemImage: "minus.circle", role: .destructive) {
                                            store.remove(stickerID: id, fromPack: pack.id)
                                        }
                                    }
                            }
                        }
                        Button { showLibrary = true } label: {
                            RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6]))
                                .foregroundStyle(.secondary)
                                .aspectRatio(1, contentMode: .fit)
                                .overlay(Image(systemName: "plus").font(.title2))
                        }
                        .buttonStyle(.plain)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(problems, id: \.self) { problem in
                            Label(problem, systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                        Button {
                            do {
                                try WhatsAppExporter.send(pack, store: store)
                            } catch {
                                exportError = error.localizedDescription
                            }
                        } label: {
                            Label("加到 WhatsApp", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .disabled(!problems.isEmpty)
                    }
                }
                .padding()
            }
            .navigationTitle(pack.name)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showLibrary) { LibraryPickerSheet(packID: pack.id) }
            .alert("匯出失敗", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(exportError ?? "")
            }
        } else {
            ContentUnavailableView("貼圖包已刪除", systemImage: "trash")
        }
    }

    private func binding(_ pack: StickerPack, _ keyPath: WritableKeyPath<StickerPack, String>) -> Binding<String> {
        Binding(
            get: { store.pack(pack.id)?[keyPath: keyPath] ?? "" },
            set: { newValue in
                guard var p = store.pack(pack.id) else { return }
                p[keyPath: keyPath] = String(newValue.prefix(128))
                store.updatePack(p)
            }
        )
    }
}

private struct LibraryPickerSheet: View {
    @EnvironmentObject private var store: StickerStore
    @Environment(\.dismiss) private var dismiss
    let packID: UUID
    @State private var selection: Set<UUID> = []
    private let columns = [GridItem(.adaptive(minimum: 88), spacing: 10)]

    var body: some View {
        NavigationStack {
            let inPack = Set(store.pack(packID)?.stickerIDs ?? [])
            let candidates = store.stickers.filter { !inPack.contains($0.id) }
            ScrollView {
                if candidates.isEmpty {
                    ContentUnavailableView("冇其他貼圖", systemImage: "sparkles",
                                           description: Text("去「創作」整多啲貼圖先啦！"))
                }
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(candidates) { item in
                        Button {
                            if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
                        } label: {
                            StickerThumb(item: item)
                                .overlay(alignment: .topLeading) {
                                    Image(systemName: selection.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selection.contains(item.id) ? Color.accentColor : Color.secondary)
                                        .padding(5)
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
            .navigationTitle("從貼圖庫加入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入 (\(selection.count))") {
                        let ordered = store.stickers.map(\.id).filter(selection.contains)
                        for id in ordered { store.add(stickerID: id, toPack: packID) }
                        dismiss()
                    }
                    .disabled(selection.isEmpty)
                }
            }
        }
    }
}
