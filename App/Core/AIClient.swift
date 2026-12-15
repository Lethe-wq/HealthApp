import Foundation
import Security

enum KeyVault {
    private static let entry: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrAccount as String: "zhipu-standard-api",
        kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "FoodJournal") + ".credentials"
    ]

    static func read() throws -> String? {
        var query = entry
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = value as? Data else { throw failure(status) }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func set(_ key: String) throws {
        let value: [String: Any] = [kSecValueData as String: Data(key.utf8),
                                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(entry as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(entry.merging(value) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw failure(status) }
    }

    static func remove() throws {
        let status = SecItemDelete(entry as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure(status) }
    }

    private static func failure(_ status: OSStatus) -> NSError {
        NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [NSLocalizedDescriptionKey: "无法访问系统钥匙串（\(status)）。"])
    }
}

enum AIClient {
    static func complete(prompt: String, image: Data? = nil, model: String) async throws -> AIResponse {
        guard let stored = try KeyVault.read() else { throw AIError.missingKey }
        let key = try AIWire.normalizedKey(stored)
        let request = try AIWire.request(prompt: prompt, image: image, model: model, key: key)
        let (data, status) = try await AITransport.send(request)
        try Task.checkCancellation()
        return try AIWire.response(data: data, status: status, requestedModel: model, redacting: key)
    }
}
