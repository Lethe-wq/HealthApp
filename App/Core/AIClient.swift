import Foundation
import Security

enum KeyVault {
    private static func entry(_ provider: AIProvider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: provider.account,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "FoodJournal") + ".credentials"
        ]
    }

    static func read(_ provider: AIProvider) throws -> String? {
        var query = entry(provider)
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = value as? Data else { throw failure(status) }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func set(_ key: String, for provider: AIProvider) throws {
        let entry = entry(provider)
        let value: [String: Any] = [kSecValueData as String: Data(key.utf8),
                                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(entry as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(entry.merging(value) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw failure(status) }
    }

    static func remove(_ provider: AIProvider) throws {
        let status = SecItemDelete(entry(provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure(status) }
    }

    private static func failure(_ status: OSStatus) -> NSError {
        NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [NSLocalizedDescriptionKey: "无法访问系统钥匙串（\(status)）。"])
    }
}

enum AIClient {
    static func complete(prompt: AIPrompt, image: Data? = nil, after: Data? = nil, model: String) async throws -> AIResponse {
        guard let provider = AIProvider.provider(for: model) else { throw AIError.unsupportedModel }
        guard let stored = try KeyVault.read(provider) else {
            throw provider == .openAI ? AIError.openAIKey : AIError.missingKey
        }
        let key = try AIWire.normalizedKey(stored, for: provider)
        let request = try AIWire.request(prompt: prompt, image: image, after: after, model: model, key: key)
        let (data, status) = try await AITransport.send(request)
        try Task.checkCancellation()
        return try AIWire.response(data: data, status: status, requestedModel: model, redacting: key)
    }
}
