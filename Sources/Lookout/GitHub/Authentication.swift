import Foundation
import LookoutCore
import Security

enum GitHubMethod: String, Codable, CaseIterable {
    case cli = "GitHub CLI", token = "Personal access token"
}

protocol GitHubCredentials: Sendable {
    func load(_ method: GitHubMethod) async throws -> String
    func replace(_ token: String?) async throws
}

actor GitHubKeychain: GitHubCredentials {
    private let service: String
    init(service: String = (Bundle.main.bundleIdentifier ?? "com.matthewjrallen.lookout") + ".github") {
        self.service = service
    }
    private var key: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "github.com"]
    }

    func load(_ method: GitHubMethod) async throws -> String {
        if method == .cli {
            guard let token = await GitHubCLI.credential() else { throw GitHubError.cli }
            return token
        }
        var query = key
        query[kSecReturnData] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else { throw GitHubError.keychain }
        return value
    }

    func replace(_ token: String?) async throws {
        guard let token else {
            let result = SecItemDelete(key as CFDictionary)
            guard result == errSecSuccess || result == errSecItemNotFound else { throw GitHubError.keychain }
            return
        }
        let values: [CFString: Any] = [kSecValueData: Data(token.utf8),
                                      kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(key as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(key.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw GitHubError.keychain }
    }
}
