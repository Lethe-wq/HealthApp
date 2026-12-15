import Foundation

func require(_ ok: @autoclosure () -> Bool, _ message: String) {
    guard ok() else { fatalError(message) }
}
let estimate = GoalEstimate.make(age: 30, height: 170, weight: 70, sex: .female, activity: .light, goal: .gradual)
require(estimate != nil, "valid adult profile")
require(estimate!.calories == 1800 && estimate!.protein == 98, "editable initial targets")
require(GoalEstimate.make(age: 16, height: 170, weight: 70, sex: .female, activity: .light, goal: .gradual) == nil, "adult scope")
require(GoalEstimate.make(age: 30, height: 170, weight: 45, sex: .female, activity: .light, goal: .gradual) == nil, "no deficit suggestion for low BMI")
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
let request = try AIWire.request(prompt: "确认分量", image: Data([0xff,0xd8,0xff]), model: "glm-5.4", key: "test-only")
let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
require(request.url?.host == "open.bigmodel.cn", "only official host gets key")
require(body["model"] as? String == "glm-5.4", "configurable model")
let message = (body["messages"] as! [[String: Any]])[0]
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
let pasted = try AIWire.request(prompt: "测试", image: nil, model: "glm-5.4",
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
    let request = try AIWire.request(prompt: "试餐", image: Data([0xff,0xd8,0xff]), model: model, key: fake)
    require(request.url?.absoluteString == "https://api.openai.com/v1/responses", "official Responses endpoint")
    let json = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String:Any]
    require(json["model"] as? String == model && json["reasoning"] == nil, "send exact selected model and leave reasoning at its default")
    let input = json["input"] as! [[String:Any]]
    let content = input[0]["content"] as! [[String:Any]]
    require(json["messages"] == nil && json["store"] as? Bool == false, "do not request response storage")
    require(content[0]["type"] as? String == "input_text" && content[1]["type"] as? String == "input_image", "OpenAI image request")
    require((content[1]["image_url"] as? String)?.hasPrefix("data:image/jpeg;base64,") == true, "flat data URL")
    require(!String(decoding: request.httpBody!, as: UTF8.self).contains(fake), "credentials not in payload")
    let textRequest = try AIWire.request(prompt: "下一餐", image: nil, model: model, key: fake)
    let textBody = try JSONSerialization.jsonObject(with: textRequest.httpBody!) as! [String:Any]
    require(textBody["model"] as? String == model, "use the same selection for text and photos")
    require(!String(decoding: textRequest.httpBody!, as: UTF8.self).contains("input_image"), "no image with advice")
}
for (model, key) in [("glm-5.4",fake),("gpt-5.4","fake.example"),("untrusted",fake)] {
    let invalid = try? AIWire.request(prompt: "", image: nil, model: model, key: key)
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
