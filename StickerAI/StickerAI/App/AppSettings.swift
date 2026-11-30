import Foundation
import Security

/// User preferences. The API key lives in the Keychain; everything else in UserDefaults.
@MainActor
final class AppSettings: ObservableObject {
    private enum Key {
        static let model = "settings.model"
        static let baseURL = "settings.baseURL"
        static let effort = "settings.effort"
        static let publisher = "settings.publisher"
        static let apiKey = "anthropic_api_key"
    }

    static let defaultModel = "claude-opus-5-5"
    static let defaultBaseURL = "https://api.anthropic.com"

    @Published var apiKey: String {
        didSet { Keychain.set(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), for: Key.apiKey) }
    }
    @Published var model: String {
        didSet { UserDefaults.standard.set(model, forKey: Key.model) }
    }
    /// Point this at your own proxy server for production builds (so the key never ships in the app).
    @Published var baseURL: String {
        didSet { UserDefaults.standard.set(baseURL, forKey: Key.baseURL) }
    }
    @Published var effort: String {
        didSet { UserDefaults.standard.set(effort, forKey: Key.effort) }
    }
    @Published var publisher: String {
        didSet { UserDefaults.standard.set(publisher, forKey: Key.publisher) }
    }

    init() {
        let d = UserDefaults.standard
        apiKey = Keychain.get(Key.apiKey) ?? ""
        model = d.string(forKey: Key.model) ?? Self.defaultModel
        baseURL = d.string(forKey: Key.baseURL) ?? Self.defaultBaseURL
        effort = d.string(forKey: Key.effort) ?? "medium"
        publisher = d.string(forKey: Key.publisher) ?? "AI Sticker"
    }

    var claudeConfig: ClaudeConfig {
        ClaudeConfig(
            apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            model: model.trimmingCharacters(in: .whitespacesAndNewlines),
            effort: effort
        )
    }
}

enum Keychain {
    private static let service = "StickerAI"

    static func set(_ value: String, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
