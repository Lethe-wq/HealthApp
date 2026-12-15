import Foundation

func require(_ ok: @autoclosure () -> Bool, _ message: String) {
    guard ok() else { fatalError(message) }
}
let estimate = GoalEstimate.make(age: 30, height: 170, weight: 70, sex: .female, activity: .light, goal: .gradual)
require(estimate != nil, "valid adult profile")
require(estimate!.calories == 1800 && estimate!.protein == 98, "editable initial targets")
require(GoalEstimate.make(age: 16, height: 170, weight: 70, sex: .female, activity: .light, goal: .gradual) == nil, "adult scope")
require(GoalEstimate.make(age: 30, height: 170, weight: 45, sex: .female, activity: .light, goal: .gradual) == nil, "no deficit suggestion for low BMI")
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
