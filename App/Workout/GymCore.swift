import Foundation

// Stable identifiers and equipment classifications from yuhonas/free-exercise-db (Unlicense).
// https://github.com/yuhonas/free-exercise-db. Chinese aliases and cues are authored for this app.
struct GymMove: Identifiable {
    let id: String
    let name: String
    let alias: String
    let equipment: String
    let muscle: String
    let cue: String

    init(_ id: String, _ name: String, _ alias: String, _ equipment: String, _ muscle: String, _ cue: String) {
        self.id = id
        self.name = name
        self.alias = alias
        self.equipment = equipment
        self.muscle = muscle
        self.cue = cue
    }

    static let all = [
        GymMove("Bodyweight_Squat", "徒手深蹲", "自重深蹲", "徒手", "股四头肌", "双脚踩稳，髋膝同时弯曲。膝盖顺着脚尖方向移动，再蹬地站起。"),
        GymMove("Pushups", "俯卧撑", "伏地挺身", "徒手", "胸肌", "双手略宽于肩，收紧腹部，让胸部和髋部一同下降再推起。"),
        GymMove("Incline_Push-Up", "上斜俯卧撑", "高位俯卧撑", "徒手", "胸肌", "双手撑住稳固高台，身体成直线，让胸部接近台沿后推起。"),
        GymMove("Butt_Lift_Bridge", "臀桥", "仰卧抬臀", "徒手", "臀大肌", "仰卧屈膝，脚跟踩地。收紧臀部抬髋到肩、髋、膝大致成一直线。"),
        GymMove("Crunches", "卷腹", "腹部卷起", "徒手", "腹直肌", "仰卧屈膝，呼气时把肋骨向骨盆靠近，肩胛轻轻离地。"),
        GymMove("Reverse_Crunch", "反向卷腹", "逆向卷腹", "徒手", "腹直肌", "仰卧屈膝，将骨盆轻轻向上卷起，再有控制地放下。"),
        GymMove("Superman", "俯卧两头起", "超人式", "徒手", "下背部", "俯卧，手臂前伸，视线朝地。轻抬手脚并缓慢复位。"),
        GymMove("Dumbbell_Lunges", "哑铃弓步蹲", "哑铃箭步蹲", "哑铃", "股四头肌", "双手持铃向前跨步，前脚全掌踩实，屈膝下降再推回。"),
        GymMove("One-Arm_Dumbbell_Row", "单臂哑铃划船", "单手划船", "哑铃", "中背部", "单手撑稳长凳，上身保持稳定。另一侧肘部贴近身体向髋部拉。"),
        GymMove("Dumbbell_Bench_Press", "哑铃卧推", "平板哑铃推胸", "哑铃", "胸肌", "仰卧在稳固长凳上，收稳肩胛，保持手腕与前臂对齐，向上推铃。"),
        GymMove("Dumbbell_Shoulder_Press", "哑铃推举", "哑铃肩推", "哑铃", "肩部", "持铃置于肩旁，收稳躯干，向上推至手臂伸展，再缓慢下放。"),
        GymMove("Side_Lateral_Raise", "哑铃侧平举", "侧平举", "哑铃", "肩部", "肘部微弯，向身体两侧抬起哑铃至接近肩高，再缓慢放下。"),
        GymMove("Dumbbell_Bicep_Curl", "哑铃弯举", "二头弯举", "哑铃", "肱二头肌", "上臂贴近体侧，弯曲手肘抬起哑铃，再控制下放。"),
        GymMove("Barbell_Squat", "杠铃深蹲", "背蹲", "杠铃", "股四头肌", "将杠铃稳放在上背，双脚踩实。屈髋屈膝下蹲，再平稳站起。"),
        GymMove("Romanian_Deadlift", "罗马尼亚硬拉", "罗马尼亚直腿硬拉 RDL", "杠铃", "腘绳肌", "膝盖微屈，髋部向后移，让杠铃沿腿下滑。保持背部稳定，伸髋站起。"),
        GymMove("Bent_Over_Barbell_Row", "俯身杠铃划船", "杠铃划船", "杠铃", "中背部", "屈髋俯身后固定躯干，将杠铃朝下腹拉起，再平稳下放。"),
        GymMove("Barbell_Bench_Press_-_Medium_Grip", "杠铃卧推", "中握距卧推", "杠铃", "胸肌", "双脚踩稳，肩胛靠紧长凳，将杠铃从胸部上方平稳推起。"),
        GymMove("Goblet_Squat", "壶铃高脚杯深蹲", "杯式深蹲", "壶铃", "股四头肌", "双手在胸前托住壶铃，屈膝下蹲时保持脚掌贴地，然后蹬地站起。"),
        GymMove("Leg_Press", "器械腿举", "倒蹬", "固定器械", "股四头肌", "背部贴紧靠垫，双脚踩稳踏板，屈膝后推回，保持膝盖顺着脚尖。"),
        GymMove("Wide-Grip_Lat_Pulldown", "宽握高位下拉", "背阔肌下拉", "绳索", "背阔肌", "坐稳握住长杆，下沉肩胛，将肘部朝两侧肋骨拉近。"),
        GymMove("Seated_Cable_Rows", "坐姿绳索划船", "坐姿划船", "绳索", "中背部", "双脚稳定支撑，保持躯干直立，将手柄拉向下腹后缓慢送回。")
    ]
    static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static let optionalEquipment = ["哑铃", "杠铃", "壶铃", "固定器械", "绳索"]
}

struct GymPrescription: Identifiable, Codable, Equatable {
    var id = UUID()
    var exerciseID: String
    var sets = 3
    var reps = 10
    var rest = 90
}

struct GymDay: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var moves: [GymPrescription]
}

struct GymProgram: Codable, Equatable {
    var title: String
    var days: [GymDay]

    static var starter: Self {
        Self(title: "徒手全身训练", days: [GymDay(name: "全身力量", moves: [
            GymPrescription(exerciseID: "Bodyweight_Squat", sets: 3, reps: 10),
            GymPrescription(exerciseID: "Incline_Push-Up", sets: 3, reps: 8),
            GymPrescription(exerciseID: "Butt_Lift_Bridge", sets: 3, reps: 12)
        ])])
    }

    var valid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (1...7).contains(days.count) && days.allSatisfy { day in
            !day.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (1...12).contains(day.moves.count) && day.moves.allSatisfy {
                GymMove.byID[$0.exerciseID] != nil && (1...12).contains($0.sets) &&
                (1...100).contains($0.reps) && (0...600).contains($0.rest)
            }
        }
    }
}

enum GymPlanner {
    struct Invalid: LocalizedError {
        var errorDescription: String? { "生成的计划含有无效动作、组数或训练天数。可以重新生成，也可以手动编排。" }
    }
    private struct Proposal: Decodable {
        struct Day: Decodable {
            struct Move: Decodable {
                let exerciseID: String
                let sets, reps, rest: Int
            }
            let name: String
            let moves: [Move]
        }
        let title: String
        let days: [Day]
    }
    static func decode(_ raw: String, allowed: Set<String>, frequency: Int) throws -> GymProgram {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = text.components(separatedBy: .newlines)
        let json = text.hasPrefix("```") && lines.last == "```" ? lines.dropFirst().dropLast().joined(separator: "\n") : text
        guard let source = try? JSONDecoder().decode(Proposal.self, from: Data(json.utf8)),
              source.days.count == frequency else { throw Invalid() }
        let days = try source.days.map { day in
            let moves = try day.moves.map { item in
                guard allowed.contains(item.exerciseID) else { throw Invalid() }
                return GymPrescription(exerciseID: item.exerciseID, sets: item.sets, reps: item.reps, rest: item.rest)
            }
            return GymDay(name: day.name, moves: moves)
        }
        let plan = GymProgram(title: source.title, days: days)
        guard plan.valid else { throw Invalid() }
        return plan
    }
}

struct GymSet: Identifiable, Codable, Equatable {
    var id = UUID()
    var weight: Double
    var reps: Int
    var time: Date
}

struct GymBlock: Identifiable, Codable, Equatable {
    var id = UUID()
    var goal: GymPrescription
    var entries: [GymSet] = []
    var weightText: String
    var repText: String
    init(_ goal: GymPrescription) {
        self.goal = goal
        weightText = GymMove.byID[goal.exerciseID]?.equipment == "徒手" ? "0" : ""
        repText = String(goal.reps)
    }
    var pendingSet: (weight: Double, reps: Int)? {
        guard entries.count < goal.sets,
              let weight = Double(weightText.replacingOccurrences(of: ",", with: ".")), weight.isFinite,
              (0...2000).contains(weight), let reps = Int(repText), (1...1000).contains(reps) else { return nil }
        return (weight, reps)
    }
}
