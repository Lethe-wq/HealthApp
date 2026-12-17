import Foundation

/// Only app-authored rules belong in instructions. Runtime values go in input.
struct AIPrompt {
    let instructions: String
    let input: String
    let output: AIOutput

    // Keep free-form values on one line even if a food name contains a newline.
    static func quoted(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value) else { return "\"\"" }
        return String(decoding: data, as: UTF8.self)
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...2)))
    }
}

enum AIOutput: String, CaseIterable {
    case meal, editMeal, nextMeal, dailyAdvice, weeklyAdvice, training

    // Strict mode requires every property, including nullable fields.
    var schema: [String: Any] {
        typealias Field = [String: Any]
        func object(_ fields: [String: Field]) -> Field {
            ["type": "object", "properties": fields, "required": fields.keys.sorted(), "additionalProperties": false]
        }
        func array(_ element: Field) -> Field { ["type": "array", "items": element] }
        let text: Field = ["type": "string"]
        let integer: Field = ["type": "integer"]
        let number: Field = ["type": "number"]
        let optionalNumber: Field = ["type": ["number", "null"]]
        let optionalIndex: Field = ["type": ["integer", "null"]]
        switch self {
        case .meal, .editMeal:
            var food: [String: Field] = [
                "name": text, "grams": number, "lowGrams": number, "highGrams": number,
                "fdcID": optionalIndex, "catalogID": ["type": ["string", "null"]],
                "kcal100g": optionalNumber, "protein100g": optionalNumber,
                "carb100g": optionalNumber, "fat100g": optionalNumber, "uncertainty": text
            ]
            if self == .meal { return object(["items": array(object(food))]) }
            food["replaceIndex"] = optionalIndex
            return object(["items": array(object(food)), "resize": array(object(["index": integer, "amount": number])),
                           "remove": array(integer)])
        case .nextMeal:
            return object(["items": array(object(["id": text, "grams": number]))])
        case .dailyAdvice:
            return object(["tips": array(text)])
        case .weeklyAdvice:
            return object(["finding": text, "action": text])
        case .training:
            let move = object(["exerciseID": text, "sets": integer, "reps": integer, "rest": integer])
            return object(["title": text, "days": array(object(["name": text, "moves": array(move)]))])
        }
    }
}
