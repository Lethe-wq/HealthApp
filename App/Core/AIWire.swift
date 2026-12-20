import Foundation

enum AIProvider: String, CaseIterable {
    case zhipu = "智谱"
    case openAI = "OpenAI"

    var models: [String] {
        switch self {
        case .zhipu: ["glm-5.4", "glm-5.3-flash"]
        case .openAI: ["gpt-6.2-sol", "gpt-5.4-mini", "gpt-5.4"]
        }
    }

    var account: String { self == .zhipu ? "zhipu-standard-api" : "openai-api" }
    var summaryKey: String { self == .zhipu ? "shareHealthSummary" : "shareHealthSummary.openai" }
    var endpoint: URL {
        switch self {
        case .zhipu: URL(string: "https://open.bigmodel.cn/api/paas/v4/chat/completions")!
        case .openAI: URL(string: "https://api.openai.com/v1/responses")!
        }
    }

    static func provider(for model: String) -> Self? {
        allCases.first { $0.models.contains(model) }
    }
}

enum AIError: LocalizedError {
    case missingKey, malformedKey, rejected(http: Int, code: Int?), invalidResponse, unsupportedModel, invalidImage

    case wrongProvider, openAIKey, openAIRejected(http: Int, quota: Bool), refused

    var errorDescription: String? {
        switch self {
        case .wrongProvider: "密钥与服务不匹配，请先选择对应的 AI 服务。"
        case .openAIKey: "请在「今天 → 设置 → AI 服务」选择 OpenAI，填写完整的 OpenAI API Key。"
        case let .openAIRejected(http, quota): Self.openAIReason(http, quota: quota) + "（HTTP \(http)）"
        case .refused: "模型未能提供这次结果，请调整输入或手动记录。"
        case .missingKey: "请先在「设置 → AI 服务 → API Key」中保存智谱密钥。"
        case .malformedKey: "密钥格式异常。请在「设置 → AI 服务 → API Key」中重新粘贴完整的智谱标准 API Key，保留中间的英文句点，不要使用打码后的内容。"
        case let .rejected(http, code):
            Self.reason(http: http, code: code) + "（HTTP \(http)" + (code.map { "，智谱 \($0)" } ?? "") + "）"
        case .invalidResponse: "AI 返回的内容不完整，请重试或手动记录。"
        case .unsupportedModel: "请选择设置中支持的模型。"
        case .invalidImage: "图片无法读取，请重新选取或拍照。"
        }
    }

    private static func openAIReason(_ http: Int, quota: Bool) -> String {
        if quota { return "OpenAI API 额度不足，请检查项目用量和 API 计费。" }
        switch http {
        case 401: return "OpenAI 身份验证失败，请检查密钥是否有效。"
        case 403: return "OpenAI 拒绝访问，请检查项目权限和服务可用地区。"
        case 404: return "当前 OpenAI 模型不可用，请检查模型权限或切换模型。"
        case 429: return "OpenAI 请求过于频繁，请稍后重试。"
        case 400, 413: return "OpenAI 未接受本次输入，请精简文字或重新选择图片。"
        default: return "OpenAI 请求未完成，请稍后重试。"
        }
    }

    private static func reason(http: Int, code: Int?) -> String {
        switch code {
        case 1005: return "智谱要求二次认证，请登录开放平台检查账号。"
        case 1000, 1001, 1003, 401: return authenticationHint
        case 1113: return "智谱账户已欠费，请检查账户余额。"
        case 1211, 1212: return "当前模型不可用，请在设置中更换模型。"
        case 1220, 1311: return "当前账号没有该接口或模型的权限，请检查权限或切换模型。"
        case 1261: return "输入过长，请精简补充说明。"
        case 1301: return "智谱内容审核未通过，请检查图片或输入内容。"
        case 1302, 1313: return "智谱已限制请求频率，请稍后重试。"
        case 1305: return "模型繁忙，请稍后重试或切换模型。"
        case 1308, 1310, 1316, 1317, 1318, 1319, 1320, 1321: return "智谱使用额度已达上限，请检查额度或等待重置。"
        case 1309, 1314, 1315: return "当前套餐或密钥不适用于此接口，请检查智谱标准 API Key。"
        default: break
        }
        switch http {
        case 401: return authenticationHint
        case 402: return "智谱要求付费，请检查账户计费状态。"
        case 403: return "智谱拒绝访问，请检查接口权限和网络访问限制。"
        case 413: return "图片过大，请缩小后重试。"
        case 429: return "智谱暂时限制了请求，请稍后重试或检查额度。"
        default: return "智谱请求未完成，请稍后重试。"
        }
    }

    private static let authenticationHint = "智谱身份验证失败。请在「设置 → AI 服务 → API Key」中重新粘贴完整的标准 API Key 并测试。"
}

struct AIResponse {
    let model: String
    let message: String
    let body: String

    // Only normalize the copy used by structured decoders. The detail view keeps the original text.
    var content: String {
        get throws {
            var text = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("```"), text.hasSuffix("```"), let newline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: newline)...].dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !text.isEmpty else { throw AIError.invalidResponse }
            return text
        }
    }
}

enum AIWire {
    static let models = AIProvider.allCases.flatMap(\.models)

    // Use the same normalization for pasted input and older Keychain entries.
    static func normalizedKey(_ raw: String, for provider: AIProvider = .zhipu) throws -> String {
        var key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.lowercased().hasPrefix("bearer ") { key.removeFirst(7) }
        key = key.filter { !$0.isWhitespace && !$0.isNewline && !["\u{200B}", "\u{FEFF}"].contains($0) }
        if key.count >= 2, let first = key.first, first == key.last, ["\"", "'"].contains(first) {
            key = String(key.dropFirst().dropLast())
        }
        if provider == .openAI {
            guard key.range(of: #"^sk-[a-zA-Z0-9_-]+$"#, options: .regularExpression) != nil else {
                throw AIError.openAIKey
            }
            return key
        }
        guard !key.hasPrefix("sk-") else { throw AIError.wrongProvider }
        guard !key.isEmpty else { throw AIError.missingKey }
        guard key.range(of: #"^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*$"#, options: .regularExpression) != nil else {
            throw AIError.malformedKey
        }
        return key
    }

    static func request(prompt: AIPrompt, image: Data?, after: Data? = nil, model: String, key: String) throws -> URLRequest {
        guard let provider = AIProvider.provider(for: model) else { throw AIError.unsupportedModel }
        let key = try normalizedKey(key, for: provider)
        let openAI = provider == .openAI
        var content: [[String: Any]] = [["type": openAI ? "input_text" : "text", "text": prompt.input]]
        if after != nil && image == nil { throw AIError.invalidImage }
        for image in [image, after].compactMap({ $0 }) {
            let type: String
            if image.starts(with: [0xff, 0xd8, 0xff]) { type = "jpeg" }
            else if image.starts(with: [0x89, 0x50, 0x4e, 0x47]) { type = "png" }
            else { throw AIError.invalidImage }
            let url = "data:image/\(type);base64," + image.base64EncodedString()
            if openAI { content.append(["type": "input_image", "image_url": url]) }
            else { content.append(["type": "image_url", "image_url": ["url": url]]) }
        }
        var request = URLRequest(url: provider.endpoint, timeoutInterval: 110)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var payload: [String: Any] = ["model": model, "stream": false]
        let user: [String: Any] = ["role": "user", "content": content]
        if openAI {
            payload["store"] = false
            payload["instructions"] = prompt.instructions
            payload["input"] = [user]
            payload["text"] = ["format": [
                "type": "json_schema", "name": prompt.output.rawValue,
                "strict": true, "schema": prompt.output.schema
            ] as [String: Any]]
        } else {
            payload["messages"] = [["role": "system", "content": prompt.instructions], user]
            payload["response_format"] = ["type": "json_object"]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return request
    }

    static func content(data: Data, status: Int) throws -> String {
        try response(data: data, status: status).content
    }

    static func response(data: Data, status: Int, requestedModel: String = "", redacting secret: String? = nil) throws -> AIResponse {
        func scrub(_ string: String) -> String {
            guard let secret, !secret.isEmpty else { return string }
            return string.replacingOccurrences(of: secret, with: "[已隐藏密钥]")
        }
        if AIProvider.provider(for: requestedModel) == .openAI {
            struct Response: Decodable {
                struct Failure: Decodable { let code: String?; let type: String? }
                struct Output: Decodable {
                    struct Part: Decodable { let type: String; let text: String? }
                    let type: String
                    let content: [Part]?
                }
                let status: String?
                let output: [Output]?
                let model: String?
                let error: Failure?
            }
            let reply = try? JSONDecoder().decode(Response.self, from: data)
            if !(200..<300).contains(status) || reply?.error != nil {
                let quota = reply?.error?.code == "insufficient_quota" || reply?.error?.type == "insufficient_quota"
                throw AIError.openAIRejected(http: status, quota: quota)
            }
            guard let reply, reply.status == "completed", let output = reply.output,
                  let body = String(data: data, encoding: .utf8) else { throw AIError.invalidResponse }
            let parts = output.filter { $0.type == "message" }.flatMap { $0.content ?? [] }
            if parts.contains(where: { $0.type == "refusal" }) { throw AIError.refused }
            let text = parts.filter { $0.type == "output_text" }.compactMap(\.text).joined()
            guard !text.isEmpty else { throw AIError.invalidResponse }
            return AIResponse(model: scrub(reply.model ?? requestedModel), message: scrub(text), body: scrub(body))
        }
        struct Reply: Decodable {
            struct Failure: Decodable {
                let code: Int?

                enum CodingKeys: CodingKey { case code }

                init(from decoder: Decoder) throws {
                    let box = try decoder.container(keyedBy: CodingKeys.self)
                    let number = (try? box.decode(Int.self, forKey: .code))
                        ?? (try? box.decode(String.self, forKey: .code)).flatMap(Int.init)
                    code = number.flatMap { (100...999999).contains($0) ? $0 : nil }
                }
            }
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message
            }
            let choices: [Choice]?
            let model: String?
            let error: Failure?
        }
        // Only numeric codes are safe to display. Server text may echo user input.
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        if !(200..<300).contains(status) || reply?.error != nil {
            throw AIError.rejected(http: status, code: reply?.error?.code)
        }
        guard let reply, reply.choices != nil, let body = String(data: data, encoding: .utf8) else {
            throw AIError.invalidResponse
        }
        return AIResponse(model: scrub(reply.model ?? requestedModel),
                          message: scrub(reply.choices?.first?.message.content ?? ""), body: scrub(body))
    }
}
