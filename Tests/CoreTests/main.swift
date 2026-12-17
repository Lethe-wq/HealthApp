import Foundation

func require(_ ok: @autoclosure () -> Bool, _ message: String) {
    guard ok() else { fatalError(message) }
}
let estimate = GoalEstimate.make(age: 30, height: 170, weight: 70, sex: .female, activity: .light, goal: .gradual)
require(estimate != nil, "valid adult profile")
require(estimate!.calories == 1800 && estimate!.protein == 98, "editable initial targets")
require(GoalEstimate.make(age: 16, height: 170, weight: 70, sex: .female, activity: .light, goal: .gradual) == nil, "adult scope")
require(GoalEstimate.make(age: 30, height: 170, weight: 45, sex: .female, activity: .light, goal: .gradual) == nil, "no deficit suggestion for low BMI")
func weekly(_ pace: Double?, weight: Double = 80, target: Double? = nil, goal: GoalDirection = .gradual,
            caps: DeficitLimits? = nil) -> GoalEstimate? {
    GoalEstimate.make(age: 30, height: 180, weight: weight, sex: .male, activity: .moderate,
                      goal: goal, weeklyLossKg: pace, targetWeight: target, customLimits: caps)
}
require(weekly(0.4)?.calories == 2320, "2759 - 440 rounded to 10")
require(weekly(0.4)?.calories ?? 0 < weekly(nil)!.calories, "weekly request replaces the 10% setting")
require(weekly(0.4, goal: .maintain)?.calories == 2760, "maintenance never subtracts a deficit")
for invalid in [0, -0.5, Double.nan, Double.infinity, 10] {
    require(weekly(invalid) == nil, "bad input")
}
let limited = weekly(0.9)!
require(limited.limitation != nil && limited.calories >= limited.maintenance * 0.8, "bounded deficit")
require(weekly(0.4, weight: 55) == nil && weekly(0.4, target: 50) == nil, "low BMI")
require(weekly(0.4, target: 80) == nil, "do not recommend further loss when at target")
require(weekly(0.4, target: 79.9)!.calories >= 2650, "stop near target")
let originalExample = GoalEstimate.make(age: 22, height: 175, weight: 80, sex: .male,
                                        activity: .moderate, goal: .gradual, weeklyLossKg: 0.4)!
require(originalExample.calories == 2330 && originalExample.changeFromGradual == 170, "compare with previous 2500 example")
let floor = GoalEstimate.make(age: 45, height: 168, weight: 70, sex: .male,
                              activity: .sedentary, goal: .gradual, weeklyLossKg: 0.6)!
require(floor.calories >= 1500 && floor.calories >= floor.resting, "respect floor after rounding")
let custom = DeficitLimits(dailyKcal: 770, percent: nil)
require(custom.valid && custom.relaxesDefault, "custom daily cap without a percentage limit")
let requested = weekly(0.7, caps: custom)!
require(requested.calories == 1989 && requested.deficit == 770 && requested.weeklyEquivalent == 0.7,
        "2759 - 770 is 1989 without a percentage cap")
require(requested.exceedsDefault && requested.limitation == nil, "warn even when nothing was clipped")
require(weekly(0.7)!.calories == 2210 && !weekly(0.7)!.exceedsDefault, "old default caps still apply")
require(weekly(0.7, caps: .init(dailyKcal: 800, percent: 25))!.calories == 2070, "custom percent applies")
require(weekly(0.7, caps: .init(dailyKcal: 650, percent: 35))!.deficit == 650, "daily cap applies")
require(weekly(0.7, caps: .init(dailyKcal: 800, percent: 30))!.deficit == 770, "caps do not increase requested gap")
require(weekly(0.7, weight: 65, caps: custom)!.deficit <= 715, "weight bound still applies")
require(weekly(0.7, target: 79.9, caps: custom)!.deficit <= 110, "target bound still applies")
require(weekly(0.7, target: 80, caps: custom) == nil, "already at target")
let sedentary = GoalEstimate.make(age: 45, height: 168, weight: 70, sex: .male, activity: .sedentary,
                                  goal: .gradual, weeklyLossKg: 0.7, customLimits: custom)!
require(sedentary.calories == sedentary.resting && sedentary.limitation != nil, "intake floor retained")
require(weekly(nil, caps: custom)!.calories == weekly(nil)!.calories, "legacy mode ignores caps")
for caps in [DeficitLimits(dailyKcal: 0, percent: nil), .init(dailyKcal: 1101, percent: 30),
             .init(dailyKcal: 850, percent: -1), .init(dailyKcal: 800, percent: 101)] {
    require(!caps.valid && weekly(0.7, caps: caps) == nil, "invalid cap")
}
print("Custom limits, 0.7 kg preview, legacy settings, percentage, risk and non-editable bounds passed")
let targets = MacroTargets.estimated(calories: 1800, protein: 98)
require(targets == MacroTargets(carbs: 239.5, fat: 50), "allocate after protein")
require(targets?.energy(protein: 98) == 1800, "macro calories")
require(MacroTargets.estimated(calories: 1200, protein: 230) == nil, "no negative targets")
require(MacroTargets.estimated(calories: .infinity, protein: 80) == nil, "invalid inputs")
require(!MacroTargets(carbs: 0, fat: 75).valid && !MacroTargets(carbs: 190, fat: .nan).valid, "reject invalid overrides")
require(IntakeProgress(45, target: 90).fraction == 0.5, "partial progress")
require(IntakeProgress(90, target: 90).remaining == 0, "exact target")
let over = IntakeProgress(102.5, target: 90)
require(over.fraction == 1 && over.remaining == -12.5, "cap only the bar")
require(IntakeProgress(10, target: nil).remaining == nil && IntakeProgress(10, target: 0).fraction == 0, "no target")
let sample = AIPrompt(instructions: "只输出 JSON", input: "确认分量", output: .meal)
let request = try AIWire.request(prompt: sample, image: Data([0xff,0xd8,0xff]), model: "glm-5.4", key: "test-only")
let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
require(request.url?.host == "open.bigmodel.cn", "only official host gets key")
require(body["model"] as? String == "glm-5.4", "configurable model")
let messages = body["messages"] as! [[String: Any]]
require(messages.count == 2 && messages[0]["role"] as? String == "system" && messages[0]["content"] as? String == sample.instructions, "separate instructions")
let message = messages[1]
let content = message["content"] as! [[String: Any]]
require(content.count == 2 && (content[1]["image_url"] as! [String:String])["url"] == "data:image/jpeg;base64,/9j/", "jpeg multipart")
let payload = #"{"choices":[{"message":{"content":"` `"}}]}"#.data(using: .utf8)!
let text = try AIWire.content(data: payload, status: 200)
require(text == "` `", "plain response")
let fenced = Data(#"{"choices":[{"message":{"content":"```json\n{\"ok\":true}\n```"}}]}"#.utf8)
let stripped = try AIWire.content(data: fenced, status: 200)
require(stripped == #"{"ok":true}"#, "fenced structured response")
for status in [401, 429, 500] {
    do { _ = try AIWire.content(data: payload, status: status); fatalError("reject HTTP error") } catch is AIError {}
}
let pasted = try AIWire.request(prompt: sample, image: nil, model: "glm-5.4",
                                key: " Bearer \"fake.\u{200B}ex\nample\" \n")
require(pasted.value(forHTTPHeaderField: "Authorization") == "Bearer fake.example", "normalize pasted key once")
for invalid in ["abc.****", "abc.", "abc。def", "abc\r\nHeader: injected", "…"] {
    do { _ = try AIWire.normalizedKey(invalid); fatalError("reject invalid key") } catch AIError.malformedKey {}
}
for (status, rawCode, hint) in [(401, "401", "身份验证"), (403, "\"1220\"", "权限"), (429, "1113", "欠费"),
                                (429, "\"1302\"", "频率"), (429, "1311", "权限"), (200, "1211", "模型不可用"),
                                (403, "\"private-input\"", "拒绝访问")] {
    let data = Data(#"{"error":{"code":\#(rawCode),"message":"private-input"}}"#.utf8)
    do {
        _ = try AIWire.content(data: data, status: status)
        fatalError("error envelope ignored")
    } catch let error as AIError {
        let info = error.localizedDescription
        require(info.contains("HTTP \(status)") && info.contains(hint), "actionable error for \(status) / \(rawCode)")
        require(!info.contains("private-input"), "no raw error or request data")
        if rawCode == "\"1220\"" { require(info.contains("智谱 1220"), "service code visible") }
    }
}
do { _ = try AIWire.content(data: Data(#"{"choices":[]}"#.utf8), status: 200); fatalError("empty response") } catch is AIError {}
print("Core goals and AI transport checks passed")
let details = try AIWire.response(data: fenced, status: 200, requestedModel: "mock")
require(details.model == "mock" && details.message.hasPrefix("```json"), "keep original message fences")
require(details.body == String(decoding: fenced, as: UTF8.self), "return full envelope")
let withUsage = Data(#"{"model":"mock-v2","usage":{"total_tokens":432},"choices":[{"message":{"content":"  not-json sample.credential  "}}]}"#.utf8)
let inspected = try AIWire.response(data: withUsage, status: 200, requestedModel: "mock", redacting: "sample.credential")
require(inspected.model == "mock-v2" && inspected.body.contains("total_tokens"), "server model and usage")
require(!inspected.body.contains("sample.credential") && !inspected.message.contains("sample.credential"), "credential scrub")
require(inspected.message.hasPrefix("  not-json") && inspected.message.hasSuffix("  "), "preserve invalid model output")
let emptyText = try AIWire.response(data: Data(#"{"choices":[{"message":{"content":""}}]}"#.utf8), status: 200)
require(!emptyText.body.isEmpty && (try? emptyText.content) == nil, "inspect successful empty responses")
require(estimate!.resting == 1451.5 && abs(estimate!.maintenance - 1995.8125) < 0.001, "show maintenance before deficit")
require(abs(estimate!.bmi - 70 / pow(1.7, 2)) < 0.001, "profile BMI")
print("Full AI response and goal breakdown checks passed")

let openAI = AIProvider.openAI
require(openAI.models.first == "gpt-6.2-sol", "Sol is the OpenAI default")
require(openAI.account != AIProvider.zhipu.account, "separate keychain accounts")
require(openAI.summaryKey != AIProvider.zhipu.summaryKey && AIProvider.zhipu.summaryKey == "shareHealthSummary", "health consent stays with original provider")
let fake = "sk-" + "fixture"
for model in openAI.models {
    let request = try AIWire.request(prompt: sample, image: Data([0xff,0xd8,0xff]), model: model, key: fake)
    require(request.url?.absoluteString == "https://api.openai.com/v1/responses", "official Responses endpoint")
    let json = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String:Any]
    require(json["model"] as? String == model && json["reasoning"] == nil, "send exact selected model and leave reasoning at its default")
    let input = json["input"] as! [[String:Any]]
    let content = input[0]["content"] as! [[String:Any]]
    require(json["messages"] == nil && json["store"] as? Bool == false, "do not request response storage")
    require(content[0]["type"] as? String == "input_text" && content[1]["type"] as? String == "input_image", "OpenAI image request")
    require((content[1]["image_url"] as? String)?.hasPrefix("data:image/jpeg;base64,") == true, "flat data URL")
    require(!String(decoding: request.httpBody!, as: UTF8.self).contains(fake), "credentials not in payload")
    let textRequest = try AIWire.request(prompt: sample, image: nil, model: model, key: fake)
    let textBody = try JSONSerialization.jsonObject(with: textRequest.httpBody!) as! [String:Any]
    require(textBody["model"] as? String == model, "use the same selection for text and photos")
    require(!String(decoding: textRequest.httpBody!, as: UTF8.self).contains("input_image"), "no image with advice")
}
for (model, key) in [("glm-5.4",fake),("gpt-5.4","fake.example"),("untrusted",fake)] {
    let invalid = try? AIWire.request(prompt: sample, image: nil, model: model, key: key)
    require(invalid == nil, "block wrong provider or model")
}
func openReply(_ json: String, status: Int = 200) throws -> AIResponse {
    try AIWire.response(data: Data(json.utf8), status: status, requestedModel: openAI.models[0], redacting: fake)
}
let answer = try openReply(#"{"status":"completed","model":"gpt-5.4-mini","output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":"ab"},{"type":"output_text","text":"cd \#(fake)"}]}]}"#)
require(answer.message == "abcd [已隐藏密钥]" && !answer.body.contains(fake), "collect response parts and redact credentials")
for json in [#"{"status":"completed","output":[{"type":"message","content":[{"type":"refusal"}]}]}"#,
             #"{"status":"incomplete","output":[]}"#, #"{"status":"completed","output":[]}"#] {
    require((try? openReply(json)) == nil, "do not use incomplete or refused answers")
}
for (status,code,hint) in [(401,"invalid_api_key","身份验证"),(429,"insufficient_quota","额度"),(429,"rate_limit_exceeded","频繁"),(404,"model_not_found","模型")] {
    do {
        _ = try openReply(#"{"error":{"code":"\#(code)","message":"private-input"}}"#, status: status)
        fatalError("provider error accepted")
    } catch {
        require(error.localizedDescription.contains(hint) && !error.localizedDescription.contains("private-input"), "safe OpenAI errors")
    }
}
print("OpenAI text, vision, provider separation, failure and redaction checks passed")

func checkObject(_ node: [String: Any]) {
    if node["type"] as? String == "array" {
        checkObject(node["items"] as! [String: Any])
    } else if node["type"] as? String == "object" {
        let properties = node["properties"] as! [String: [String: Any]]
        require(Set(properties.keys) == Set(node["required"] as! [String]), "all keys required for strict outputs")
        require(node["additionalProperties"] as? Bool == false, "closed object")
        for value in properties.values { checkObject(value) }
    }
}
for model in AIWire.models {
    for task in AIOutput.allCases {
        let prompt = AIPrompt(instructions: "请输出 JSON", input: "用户输入 PRIVATE", output: task)
        let isOpenAI = AIProvider.provider(for: model) == .openAI
        let request = try AIWire.request(prompt: prompt, image: nil, model: model, key: isOpenAI ? fake : "fixture.only")
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        if isOpenAI {
            require(body["instructions"] as? String == prompt.instructions, "API instructions")
            let format = (body["text"] as! [String: Any])["format"] as! [String: Any]
            require(format["type"] as? String == "json_schema" && format["strict"] as? Bool == true, "strict output")
            require(format["name"] as? String == task.rawValue, "named schema")
            let schema = format["schema"] as! [String: Any]
            checkObject(schema)
            let properties = schema["properties"] as! [String: Any]
            require((properties["resize"] != nil) == (task == .editMeal), "only edits permit patches")
            require(body["response_format"] == nil && body["store"] as? Bool == false, "no mixed options")
        } else {
            let messages = body["messages"] as! [[String: Any]]
            require(messages.first?["content"] as? String == prompt.instructions && messages.last?["role"] as? String == "user", "system and data")
            require((body["response_format"] as? [String: String])?["type"] == "json_object" && body["text"] == nil, "JSON mode")
        }
        let data = body[isOpenAI ? "input" : "messages"] as! [[String: Any]]
        let content = data.last!["content"] as! [[String:Any]]
        require(content.first?["text"] as? String == prompt.input, "data kept in user message")
    }
}
print("Separated instructions and structured requests passed for every model and task")
