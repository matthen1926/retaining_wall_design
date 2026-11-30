import SwiftUI
import SDWebImage
import SDWebImageWebPCoder

@main
struct StickerAIApp: App {
    @StateObject private var store = StickerStore()
    @StateObject private var settings = AppSettings()

    init() {
        // Use libwebp for both decoding (previews) and encoding (WhatsApp export).
        SDImageCodersManager.shared.addCoder(SDImageWebPCoder.shared)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(settings)
        }
    }
}

struct ContentView: View {
    var body: some View {
        TabView {
            CreateView()
                .tabItem { Label("創作", systemImage: "sparkles") }
            PacksView()
                .tabItem { Label("貼圖包", systemImage: "square.grid.2x2") }
            SettingsView()
                .tabItem { Label("設定", systemImage: "gearshape") }
        }
    }
}
