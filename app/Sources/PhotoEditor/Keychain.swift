// The Claude API key, kept in the login Keychain (never in UserDefaults or the catalog).
// During development, ANTHROPIC_API_KEY in the environment is used when no key is saved.

import Foundation
import Security

enum ClaudeKey {
    private static let service = BrandMigration.newName
    static let account = "anthropic-api-key"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    /// The saved key, else the development environment's.
    static var current: String? { saved ?? ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"].flatMap { $0.isEmpty ? nil : $0 } }

    /// Whether the key in use comes from the environment rather than the Keychain.
    static var fromEnvironment: Bool { saved == nil && current != nil }

    static var saved: String? {
        // PE_NO_KEYCHAIN=1 (demo capture): never read the Keychain, so a fresh build can't raise an access
        // dialog and no saved key can reach a recording.
        if ProcessInfo.processInfo.environment["PE_NO_KEYCHAIN"] != nil { return nil }
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult static func save(_ key: String) -> Bool {
        let data = Data(key.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
            return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func remove() { SecItemDelete(query as CFDictionary) }

    /// "sk-ant-…a1F3": enough to recognise the key, never enough to use it.
    static func masked(_ key: String) -> String {
        guard key.count > 12 else { return "…" }
        return "\(key.prefix(7))…\(key.suffix(4))"
    }
}

/// The Claude models offered in Settings, with a rough cost per Ask request (a 1024 px preview plus
/// settings, about 6k tokens in and 1k out, at list prices).
enum ClaudeModel: String, CaseIterable, Identifiable {
    case opus = "claude-opus-5-5", sonnet = "claude-sonnet-5-5", haiku = "claude-haiku-5-5"
    var id: String { rawValue }
    var name: String { switch self { case .opus: "Opus 5.5"; case .sonnet: "Sonnet 5.5"; case .haiku: "Haiku 5.5" } }
    var note: String { switch self { case .opus: "best results"; case .sonnet: "balanced"; case .haiku: "cheapest" } }
    var estimate: String { switch self { case .opus: "~$0.05"; case .sonnet: "~$0.02"; case .haiku: "<$0.01" } }

    static var selected: ClaudeModel {
        get { ClaudeModel(rawValue: UserDefaults.standard.string(forKey: "claudeModel") ?? "") ?? .opus }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "claudeModel") }
    }
}

/// What Claude requests have cost this calendar month, from each response's token usage. Kept on
/// this Mac only; the Anthropic Console is the authority (and where a spending limit is set).
enum ClaudeSpend {
    private static var month: String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: Date())
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }
    static var dollars: Double { UserDefaults.standard.double(forKey: "claudeSpend-\(month)") }
    static var requests: Int { UserDefaults.standard.integer(forKey: "claudeRequests-\(month)") }

    static func record(dollars d: Double) {
        UserDefaults.standard.set(dollars + d, forKey: "claudeSpend-\(month)")
        UserDefaults.standard.set(requests + 1, forKey: "claudeRequests-\(month)")
    }

    /// "$0.37", "<$0.01" for a tiny non-zero amount, "$0.00" for none.
    static func format(_ d: Double) -> String {
        if d > 0 && d < 0.005 { return "<$0.01" }
        // Anthropic bills in US dollars; "$0.37" reads better than the locale's "US$0.37".
        return String(format: "$%.2f", d)
    }
}
