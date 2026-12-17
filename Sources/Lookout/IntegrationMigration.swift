import Foundation
import Security
import LocalAuthentication

enum IntegrationMigration {
    static func removePreferences(from defaults: UserDefaults) {
        let keys = ["github.settings", "issueBranchNaming", "branchIssues", "NSWindow Frame LookoutGitHub"]
        for key in defaults.dictionaryRepresentation().keys
            where keys.contains(key) || key.hasPrefix("github.history.") || key.hasPrefix("github.activity.") {
            defaults.removeObject(forKey: key)
        }
        // Filter the retired raw kind before decoding the typed history.
        if let data = defaults.data(forKey: "notificationHistory"),
           let rows = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]] {
            let kept = rows.filter { $0["kind"] as? String != "github" }
            if kept.count != rows.count,
               let encoded = try? PropertyListSerialization.data(fromPropertyList: kept, format: .binary, options: 0) {
                defaults.set(encoded, forKey: "notificationHistory")
            }
        }
    }

    static func removeCredential(bundleID: String, defaults: UserDefaults) {
        guard !defaults.bool(forKey: "retiredGitHubCredentialRemoved") else { return }
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword,
                                     kSecAttrService: bundleID + ".github", kSecAttrAccount: "github.com",
                                     kSecAttrSynchronizable: false, kSecUseAuthenticationContext: context]
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            defaults.set(true, forKey: "retiredGitHubCredentialRemoved")
        }
    }
}
