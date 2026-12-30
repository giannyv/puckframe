import Foundation
import Security

enum ScanEngine: String, CaseIterable, Identifiable {
    case local = "En el iPhone"
    case api = "API de IA (opcional)"
    var id: String { rawValue }
}

struct APIPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let baseURL: String
    let model: String

    static let all: [APIPreset] = [
        APIPreset(id: "neurothread", name: "NeuroThread",
                  baseURL: "https://api.neurothread.ai/v1", model: "claude-sonnet-5-6"),
        APIPreset(id: "openai", name: "OpenAI",
                  baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini"),
        APIPreset(id: "openrouter", name: "OpenRouter",
                  baseURL: "https://openrouter.ai/api/v1", model: "anthropic/claude-sonnet-4.5"),
        APIPreset(id: "custom", name: "Personalizado", baseURL: "", model: "")
    ]
}

/// Ajustes del motor de escaneo. URL/modelo en UserDefaults;
/// la clave API SOLO en Keychain, nunca en UserDefaults ni en logs.
final class ScanSettings: ObservableObject {
    @Published var engine: ScanEngine {
        didSet { UserDefaults.standard.set(engine.rawValue, forKey: "scanEngine") }
    }
    @Published var presetID: String {
        didSet { UserDefaults.standard.set(presetID, forKey: "scanPresetID") }
    }
    @Published var baseURL: String {
        didSet { UserDefaults.standard.set(baseURL, forKey: "scanBaseURL") }
    }
    @Published var model: String {
        didSet { UserDefaults.standard.set(model, forKey: "scanModel") }
    }
    @Published private(set) var hasAPIKey: Bool

    init() {
        let defaults = UserDefaults.standard
        engine = ScanEngine(rawValue: defaults.string(forKey: "scanEngine") ?? "") ?? .local
        presetID = defaults.string(forKey: "scanPresetID") ?? APIPreset.all[0].id
        baseURL = defaults.string(forKey: "scanBaseURL") ?? APIPreset.all[0].baseURL
        model = defaults.string(forKey: "scanModel") ?? APIPreset.all[0].model
        hasAPIKey = KeychainHelper.read() != nil
    }

    func applyPreset(_ preset: APIPreset) {
        presetID = preset.id
        if preset.id != "custom" {
            baseURL = preset.baseURL
            model = preset.model
        }
    }

    func saveAPIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            KeychainHelper.delete()
            hasAPIKey = false
        } else {
            KeychainHelper.save(trimmed)
            hasAPIKey = true
        }
    }

    func deleteAPIKey() {
        KeychainHelper.delete()
        hasAPIKey = false
    }

    var apiKey: String? { KeychainHelper.read() }

    /// URL base sin barra final.
    var normalizedBaseURL: String {
        var value = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }
}

enum KeychainHelper {
    private static let service = "com.gianny.puckframe.apikey"
    private static let account = "scanAPIKey"

    static func save(_ value: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    static func read() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
