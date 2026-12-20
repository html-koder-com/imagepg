import Foundation
import Security

enum TinyPNGKey {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "cz.imagepg.app.tinypng",
         kSecAttrAccount as String: "api"]
    }

    static func load() -> String? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &value) == errSecSuccess, let bytes = value as? Data else { return nil }
        return String(data: bytes, encoding: .utf8)
    }

    static func store(_ key: String) -> Bool {
        let data = [kSecValueData as String: Data(key.utf8)]
        let result = SecItemUpdate(query as CFDictionary, data as CFDictionary)
        if result == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = Data(key.utf8)
            item[kSecAttrLabel as String] = "ImagePG – TinyPNG"
            return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        }
        return result == errSecSuccess
    }

    static func forget() -> Bool {
        let result = SecItemDelete(query as CFDictionary)
        return result == errSecSuccess || result == errSecItemNotFound
    }

    // Only read the file explicitly selected by the user in the import panel.
    static func imported(from url: URL) throws -> String {
        struct Settings: Decodable { let api: String }
        let key = try JSONDecoder().decode(Settings.self, from: Data(contentsOf: url)).api
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw TinyPNG.Failure.key }
        return key
    }
}
