import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

// A manifest is local-only. Reference values and labels are never in the prompt.
private struct Sample: Decodable {
    let image: String
    let reference: NutritionValues?
    let correction: String?
}

private struct Result: Encodable {
    let sample: Int
    let model: String
    let stage: String
    var seconds: Double
    var items: [String]?
    var unrecognized: Bool?
    var total: NutritionValues?
    var absoluteError: NutritionValues?
    var inputTokens: Int?
    var cachedInputTokens: Int?
    var outputTokens: Int?
    var estimatedYuan: Double?
    var httpStatus: Int?
    var serviceCode: String?
    var error: String?
}

@main private struct CompareMeals {
    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    private static func run() async throws {
        guard CommandLine.arguments.count == 2 else {
            throw NSError(domain: "CompareMeals", code: 1, userInfo: [NSLocalizedDescriptionKey: "使用方式：compare-meals <本地照片清单.json>"])
        }
        let manifest = URL(fileURLWithPath: CommandLine.arguments[1])
        let samples = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: manifest))
        guard !samples.isEmpty else { throw AIError.invalidImage }
        let key: String
        if let value = ProcessInfo.processInfo.environment["ZHIPU_API_KEY"], !value.isEmpty { key = value }
        else {
            FileHandle.standardError.write(Data("智谱 API Key（输入隐藏）\n".utf8))
            var buffer = [CChar](repeating: 0, count: 4096)
            key = try buffer.withUnsafeMutableBufferPointer { pointer in
                guard let address = pointer.baseAddress else { throw AIError.missingKey }
                defer { memset_s(address, pointer.count, 0, pointer.count) }
                guard readpassphrase("Key: ", address, pointer.count, 0) != nil else { throw AIError.missingKey }
                return String(cString: address)
            }
        }
        guard !key.isEmpty else { throw AIError.missingKey }

        let output = JSONEncoder()
        output.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var failed = false
        var unavailable: Set<String> = []
        for (idx, sample) in samples.enumerated() {
            let url = URL(fileURLWithPath: sample.image, relativeTo: manifest.deletingLastPathComponent())
            let image = try jpeg(at: url)
            let stages = [("", "initial")] + (sample.correction.flatMap { $0.isEmpty ? nil : [($0, "corrected")] } ?? [])
            for model in AIProvider.zhipu.models where !unavailable.contains(model) {
                for (note, stage) in stages {
                    let start = Date()
                    var result = Result(sample: idx + 1, model: model, stage: stage, seconds: 0)
                    do {
                        let request = try AIWire.request(prompt: MealEstimate.prompt(correction: note), image: image, model: model, key: key)
                        let (data, status) = try await AITransport.send(request)
                        result.httpStatus = status
                        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                        if let code = (json?["error"] as? [String: Any])?["code"] {
                            let sanitized = String(describing: code)
                            if sanitized.count <= 12, sanitized.allSatisfy(\.isNumber) { result.serviceCode = sanitized }
                        }
                        if let usage = json?["usage"] as? [String: Any] {
                            result.inputTokens = usage["prompt_tokens"] as? Int
                            result.outputTokens = usage["completion_tokens"] as? Int
                            result.cachedInputTokens = (usage["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int
                            if let p = result.inputTokens, let o = result.outputTokens {
                                let cache = min(p, max(0, result.cachedInputTokens ?? 0))
                                // Published CNY per million tokens, 2026-12-10. Excludes promotions.
                                let rates = model == "glm-5.4" ? (8.0, 2.0, 28.0) : (0.8, 0.23, 2.8)
                                result.estimatedYuan = (Double(p-cache)*rates.0 + Double(cache)*rates.1 + Double(o)*rates.2) / 1_000_000
                            }
                        }
                        let text = try AIWire.content(data: data, status: status)
                        let portions = try MealEstimate.decode(text)
                        result.items = portions.map(\.name)
                        if portions.isEmpty {
                            // No estimate is not a zero-calorie meal.
                            result.unrecognized = true
                        } else {
                            let n = portions.map(\.total)
                            let totals = NutritionValues(energyKcal: n.compactMap(\.energyKcal).reduce(0,+),
                                                        protein: n.compactMap(\.protein).reduce(0,+),
                                                        carbs: n.compactMap(\.carbs).reduce(0,+),
                                                        fat: n.compactMap(\.fat).reduce(0,+))
                            result.total = totals
                            if let ref = sample.reference {
                                func delta(_ value: Double?, _ expected: Double?) -> Double? {
                                    guard let value, let expected else { return nil }; return abs(value-expected)
                                }
                                result.absoluteError = NutritionValues(energyKcal: delta(totals.energyKcal, ref.energyKcal),
                                                                       protein: delta(totals.protein, ref.protein),
                                                                       carbs: delta(totals.carbs, ref.carbs), fat: delta(totals.fat, ref.fat))
                            }
                        }
                    } catch {
                        failed = true
                        result.error = error.localizedDescription
                        if let status = result.httpStatus, [401,402,403,404,429].contains(status) { unavailable.insert(model) }
                    }
                    result.seconds = Date().timeIntervalSince(start)
                    FileHandle.standardOutput.write(try output.encode(result))
                    FileHandle.standardOutput.write(Data([10]))
                    if unavailable.contains(model) { break }
                }
            }
            if unavailable.count == AIProvider.zhipu.models.count { break }
        }
        if failed { exit(1) }
    }
    static func jpeg(at url: URL) throws -> Data {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1920
              ] as CFDictionary) else { throw AIError.invalidImage }
        let bytes = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else { throw AIError.invalidImage }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.84] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw AIError.invalidImage }
        return bytes as Data
    }
}
