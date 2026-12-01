// One-time move from the app's old name (Fixer) to Fixtone: the downloaded models folder and the saved
// Claude API key follow the new name, so nothing is downloaded or entered again. Silent and idempotent:
// it runs at every launch and does nothing once the new locations exist.
//
// Dev hook: PE_BRAND_MIGRATION_ROOT=<dir> runs it against <dir> instead of ~/Library/Application Support,
// with Keychain services "Fixer-test" / "Fixtone-test", so it can be exercised without touching real data.

import Foundation
import Security

enum BrandMigration {
    static let oldName = "Fixer", newName = "Fixtone"

    private static var testRoot: URL? {
        ProcessInfo.processInfo.environment["PE_BRAND_MIGRATION_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// ~/Library/Application Support, or the dev hook's folder.
    static var supportRoot: URL {
        testRoot ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static func run() {
        let suffix = testRoot == nil ? "" : "-test"
        moveSupportFolder(in: supportRoot)
        moveKeychainItem(from: oldName + suffix, to: newName + suffix, account: ClaudeKey.account)
    }

    /// Renames Application Support/Fixer to …/Fixtone when only the old folder exists.
    static func moveSupportFolder(in root: URL) {
        let fm = FileManager.default
        let old = root.appendingPathComponent(oldName, isDirectory: true)
        let new = root.appendingPathComponent(newName, isDirectory: true)
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return }
        do { try fm.moveItem(at: old, to: new) }
        catch { NSLog("Fixtone: could not move \(old.path) to \(new.path): \(error.localizedDescription)") }
    }

    /// Copies the generic-password item under the new service name, then deletes the old one. The old
    /// item is deleted only after the copy succeeds, so a failure leaves the key where it was.
    static func moveKeychainItem(from oldService: String, to newService: String, account: String) {
        func query(_ service: String) -> [String: Any] {
            [kSecClass as String: kSecClassGenericPassword,
             kSecAttrService as String: service,
             kSecAttrAccount as String: account]
        }
        guard SecItemCopyMatching(query(newService) as CFDictionary, nil) == errSecItemNotFound else { return }
        var read = query(oldService)
        read[kSecReturnData as String] = true
        read[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(read as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return }
        var add = query(newService)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return }
        let deleted = SecItemDelete(query(oldService) as CFDictionary)
        if deleted != errSecSuccess { NSLog("Fixtone: copied the API key but could not remove the old Keychain item (\(deleted))") }
    }
}
