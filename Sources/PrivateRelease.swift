import Foundation
import Security

enum PrivateRelease {
    private static var query: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.pmeir99.filter-only.github",
        kSecAttrAccount as String: "private-releases"
    ] }
    static func save(_ token: String) throws {
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains(where: { $0.isWhitespace }) else { throw FilterError.message("Enter a GitHub access token.") }
        let data = Data(value.utf8)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw FilterError.message("Keychain could not save the credential (\(status)).") }
    }
    static func forget() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw FilterError.message("Keychain could not remove the credential.") }
    }
    static func request(_ path: String, accept: String = "application/vnd.github+json") throws -> URLRequest {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        let token: String
        if CommandLine.arguments.contains("--verify-released"), let ci = ProcessInfo.processInfo.environment["FILTER_TEST_GITHUB_TOKEN"] {
            token = ci
        } else {
            guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data, let stored = String(data: data, encoding: .utf8) else {
                throw FilterError.message("Open Settings → Updates and save a GitHub token with Contents read access to Filter-Only.")
            }
            token = stored
        }
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/pmeir99/Filter-Only/" + path)!, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        return request
    }
}
