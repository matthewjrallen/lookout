import Foundation
import Security
import Testing
@testable import Lookout

struct CredentialMigrationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_KEYCHAIN_TEST"] == "1"))
    func removesOnlyTheRetiredServiceAndAccount() throws {
        let id = "LookoutMigrationTest." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        func key(_ service: String, _ account: String) -> [CFString: Any] {
            [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        }
        let target = key(id + ".github", "github.com")
        let others = [key(id + ".github", "another-account"), key(id + ".other", "github.com")]
        var created = [[CFString: Any]]()
        defer { for query in created { SecItemDelete(query as CFDictionary) } }
        for query in [target] + others {
            let item = query.merging([kSecValueData: Data("fixture".utf8)]) { _, new in new }
            try #require(SecItemAdd(item as CFDictionary, nil) == errSecSuccess)
            created.append(query)
        }
        for _ in 0..<2 { IntegrationMigration.removeCredential(bundleID: id, defaults: defaults) }
        #expect(SecItemCopyMatching(target as CFDictionary, nil) == errSecItemNotFound)
        for query in others { #expect(SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess) }
    }
}
