import PhotosUI
import SwiftUI

struct CreateView: View {
    @EnvironmentObject private var store: StickerStore
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var vm = ChatViewModel()
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var selectedSticker: StickerItem?
    @FocusState private var inputFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            if vm.messages.isEmpty {
                                WelcomeView { prompt in
                                    vm.draft = prompt
                                    inputFocused = true
                                }
                            }
                            ForEach(vm.messages) { message in
                                MessageRow(message: message) { selectedSticker = $0 }
                                    .id(message.id)
                            }
                            if vm.isBusy {
                                HStack(spacing: 8) {
                                    ProgressView()
                                    Text(vm.status).font(.footnote).foregroundStyle(.secondary)
                                }
                                .id("progress")
                            }
                        }
                        .padding()
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: vm.messages.count) { _, _ in
                        if let id = vm.messages.last?.id { withAnimation { proxy.scrollTo(id, anchor: .bottom) } }
                    }
                    .onChange(of: vm.isBusy) { _, busy in
                        if busy { withAnimation { proxy.scrollTo("progress", anchor: .bottom) } }
                    }
                }
                Divider()
                inputBar
            }
            .navigationTitle("AI 貼圖")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("新對話") { vm.reset() }.disabled(vm.isBusy || vm.messages.isEmpty)
                }
            }
            .sheet(item: $selectedSticker) { sticker in
                AddToPackSheet(sticker: sticker)
            }
            .onChange(of: pickerItems) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    await vm.addPicked(items)
                    pickerItems = []
                }
            }
        }
    }

    private var inputBar: some View {
        VStack(spacing: 8) {
            if !vm.pending.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(vm.pending) { attachment in
                            AttachmentThumb(attachment: attachment, size: 64)
                                .overlay(alignment: .topTrailing) {
                                    Button { vm.removePending(attachment) } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, .black.opacity(0.6))
                                    }
                                    .offset(x: 6, y: -6)
                                }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.top, 8)
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                PhotosPicker(selection: $pickerItems, maxSelectionCount: 4,
                             matching: .any(of: [.images, .videos])) {
                    Image(systemName: "photo.on.rectangle.angled").font(.title2)
                }
                Toggle(isOn: $vm.wantsAnimated) {
                    Label("動態", systemImage: "wand.and.stars")
                        .labelStyle(.iconOnly)
                        .font(.title2)
                }
                .toggleStyle(.button)
                .accessibilityLabel("動態貼圖")

                TextField("講你想要咩貼圖…", text: $vm.draft, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                    .focused($inputFocused)

                Button {
                    inputFocused = false
                    Task { await vm.send(store: store, config: settings.claudeConfig) }
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 30))
                }
                .disabled(!vm.canSend)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }
}

private struct WelcomeView: View {
    let onPick: (String) -> Void
    private let ideas = [
        "幫我畫一套柴犬貼圖：收到、好嘢、唔該、肚餓",
        "用我張相整 4 張搞笑貼圖",
        "將段片變成動態貼圖，配句「我嚟喇！」",
        "整一套會郁嘅貓貓貼圖，用嚟同朋友傾偈",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("👋 想整咩貼圖？").font(.title2.bold())
            Text("打字描述、上載相片或者影片，AI 會幫你構思同製作 WhatsApp 貼圖（靜態或動態），整好之後加入貼圖包就可以一鍵匯出去 WhatsApp。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            ForEach(ideas, id: \.self) { idea in
                Button { onPick(idea) } label: {
                    Text(idea)
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical)
    }
}

private struct MessageRow: View {
    @EnvironmentObject private var store: StickerStore
    let message: ChatMessage
    let onTapSticker: (StickerItem) -> Void

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 8)]

    var body: some View {
        VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 8) {
            if !message.attachments.isEmpty {
                HStack(spacing: 6) {
                    ForEach(message.attachments) { AttachmentThumb(attachment: $0, size: 72) }
                }
            }
            if !message.text.isEmpty {
                Text(message.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .foregroundStyle(message.role == .user ? Color.white : (message.isError ? Color.red : Color.primary))
                    .background(message.role == .user ? Color.accentColor : Color(.secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 16))
            }
            if !message.stickerIDs.isEmpty {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(message.stickerIDs, id: \.self) { id in
                        if let item = store.sticker(id) {
                            Button { onTapSticker(item) } label: {
                                StickerThumb(item: item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Text("撳貼圖加入貼圖包").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(message.failures, id: \.self) { failure in
                Text(failure).font(.caption).foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
    }
}

struct AttachmentThumb: View {
    let attachment: Attachment
    let size: CGFloat

    var body: some View {
        Image(uiImage: attachment.image)
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .bottomLeading) {
                if attachment.kind == .video {
                    Label(String(format: "%.0fs", attachment.duration), systemImage: "video.fill")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .padding(4)
                        .shadow(radius: 2)
                }
            }
            .overlay(alignment: .topLeading) {
                Text("#\(attachment.index)")
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .padding(3)
                    .background(.black.opacity(0.5), in: Capsule())
                    .padding(3)
            }
    }
}
