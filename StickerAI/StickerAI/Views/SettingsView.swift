import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("sk-ant-…", text: $settings.apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("模型", text: $settings.model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker("思考深度", selection: $settings.effort) {
                        Text("快").tag("low")
                        Text("標準").tag("medium")
                        Text("精細").tag("high")
                    }
                    TextField("Base URL", text: $settings.baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Claude API")
                } footer: {
                    Text("API Key 只會儲存喺本機 Keychain。如果要上架 App Store，請將 Base URL 指向你自己嘅伺服器（代理），唔好將 Key 放喺 App 入面。")
                }

                Section("貼圖包") {
                    TextField("預設作者名稱", text: $settings.publisher)
                }

                Section("私隱") {
                    Text("你嘅文字、相片同影片關鍵畫面會傳送去 Claude API 作分析。去背、加字、動畫同 WebP 壓縮全部喺手機本地完成。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("設定")
        }
    }
}
