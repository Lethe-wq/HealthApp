import Foundation

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "America/New_York")!
let noon = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12))!
let week = HealthWeek(now: noon, calendar: calendar)
precondition(week.days.count == 7)
precondition(calendar.component(.day, from: week.firstDay) == 4)
precondition(week.days.allSatisfy { calendar.component(.hour, from: $0) == 0 })
precondition(week.days[5].timeIntervalSince(week.days[4]) == 23 * 3600)
let timestamps = [noon, noon.addingTimeInterval(100), noon.addingTimeInterval(400)]
for (offset, index) in [(-2,0), (50,0), (51,1), (100,1), (249,1), (255,2), (500,2)] {
    precondition(nearestSample(in: timestamps, to: noon.addingTimeInterval(Double(offset)), time: { $0 }) == timestamps[index])
}

func weight(_ index: Int, _ hour: Int, _ kilograms: Double) -> WeightReading {
    WeightReading(id: UUID(), date: week.days[index].addingTimeInterval(Double(hour) * 3600), kilograms: kilograms)
}

var data = HealthSnapshot(week: week)
data.steps[week.today] = 1234
data.weights = [
    weight(0, 8, 75), weight(0, 10, 72),
    weight(1, 12, .nan), weight(3, 14, 0), weight(5, 18, 70),
    weight(6, 13, 100), // Future measurement.
    WeightReading(id: UUID(), date: week.firstDay.addingTimeInterval(-1), kilograms: 90)
]
let daily = data.dailyWeights
let average = data.weightAverage(ending: week.today, daily: daily)!
precondition(average.days == 2 && average.value == 71)
precondition(daily[week.days[0]] == 72 && daily[week.days[1]] == nil && daily[week.today] == nil)
precondition(data.weightAverage(ending: week.today, daily: [:]) == nil)

func healthWorkout(_ id: UUID = UUID(), start: Date = noon, seconds: Double = 200) -> HealthWorkout {
    HealthWorkout(id: id, start: start, duration: seconds, title: "步行", source: "Watch")
}
let watch = healthWorkout()
let distinct = healthWorkout()
func local(_ healthID: UUID?) -> LocalWorkoutRecord {
    LocalWorkoutRecord(id: UUID(), start: noon, duration: 180, title: "平板支撑", healthID: healthID)
}
let session = local(watch.id)
let merged = week.workouts(local: [session], health: [watch, watch, distinct])
precondition(merged.count == 2 && merged.map(\.duration).reduce(0, +) == 380)
let matched = merged.first { $0.local != nil }!
precondition(matched.local?.id == session.id && matched.health?.id == watch.id && matched.title == "平板支撑")
// Losing Health access preserves native history.
precondition(week.workouts(local: [session], health: []).first?.duration == 180)
// Overlapping records remain separate until explicitly linked.
precondition(week.workouts(local: [local(nil)], health: [watch]).count == 2)
precondition(week.workouts(local: [], health: [healthWorkout(start: week.firstDay.addingTimeInterval(-1))]).isEmpty)
let priorDay = LocalWorkoutRecord(id: UUID(), start: week.firstDay.addingTimeInterval(-60), duration: 300,
                                 title: "跨夜训练", healthID: watch.id)
let boundary = week.workouts(local: [priorDay], health: [healthWorkout(watch.id, start: week.firstDay)])
precondition(boundary.count == 1 && boundary[0].health?.id == watch.id && boundary[0].local == nil)

let all = Set(HealthMetric.allCases)
data.workouts = [watch, watch, healthWorkout(start: week.firstDay.addingTimeInterval(-1))]
precondition(data.summary(selected: all, share: false, now: noon) == nil)
precondition(data.summary(selected: [], share: true, now: noon) == nil)
precondition(data.summary(selected: [.energy], share: true, now: noon) == nil)
precondition(data.summary(selected: all, share: true, now: noon.addingTimeInterval(16 * 60)) == nil)
let visible = data.summary(selected: [.weight, .workouts], share: true, now: noon)!
precondition(visible.contains("体重变化 -2.0 千克（2026-03-04 至 2026-03-09，2/7 天有测量）"))
precondition(visible.contains("可见训练 1 次"))
precondition(!visible.contains("步数") && !visible.contains("Watch") && !visible.contains("步行"))
precondition(!visible.contains("71") && !visible.contains("72") && !visible.contains("70"))

let single = data.summary(selected: [.steps], share: true, now: noon)!
precondition(single.contains("1200–1299 步（1/7 天有记录）") && !single.contains("1234"))
data.steps[week.days[0]] = 100
data.steps[week.days[1]] = .infinity
data.steps[week.firstDay.addingTimeInterval(-86400)] = 123456
data.energy = [week.today: 421, week.days[1]: 139, week.days[2]: 0, week.days[3]: -1]
let activity = data.summary(selected: [.steps, .energy], share: true, now: noon)!
precondition(activity.contains("统计日期 2026-03-04 至 2026-03-10"))
precondition(activity.contains("日均步数 667 步（2/7 天有记录）"))
precondition(activity.contains("日均活动能量 187 千卡（3/7 天有记录）"))
precondition(!activity.contains("1234") && !activity.contains("421") && !activity.contains("体重"))
data.restingEnergy[week.today] = 1789
precondition(data.summary(selected: [.restingEnergy], share: true, now: noon) == nil)
precondition(data.summary(selected: [.steps, .energy, .restingEnergy], share: true, now: noon) == activity)
precondition(HealthMetric(rawValue: "energy") == .energy)
data.weights = [weight(0, 1, 80), weight(0, 2, 81), weight(6, 2, .nan)]
precondition(data.summary(selected: [.weight], share: true, now: noon) == nil)
data.failed = [.steps, .workouts]
precondition(data.summary(selected: [.steps, .workouts], share: true, now: noon) == nil)
let empty = HealthSnapshot(week: week)
precondition(empty.summary(selected: all, share: true, now: noon) == nil)
precondition(empty.emptyTypes(in: all) == all)
var partial = data
partial.pending = [.steps, .weight]
partial.failed = [.workouts]
let bodyTypes = Set(HealthMetric.bodyMetrics)
precondition(partial.readableTypes(in: all) == bodyTypes.union(HealthMetric.energyMetrics))
precondition(partial.emptyTypes(in: all) == bodyTypes)
precondition(partial.summary(selected: [.steps, .weight, .workouts], share: true, now: noon) == nil)
precondition(partial.summary(selected: all, share: true, now: noon)?.contains("日均活动能量") == true)
partial.energy.removeAll()
precondition(partial.emptyTypes(in: all) == bodyTypes.union([.energy]))
partial.restingEnergy.removeAll()
precondition(partial.emptyTypes(in: all) == bodyTypes.union(HealthMetric.energyMetrics))
partial.pending = all
precondition(partial.readableTypes(in: all).isEmpty && partial.emptyTypes(in: all).isEmpty)
print("健康趋势、训练关联和 AI 摘要测试通过")

// The 14 days cross a daylight-saving transition. Never mix dates or include today.
func checkEnergy() {
    var snapshot = HealthSnapshot(week: week)
    func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: -offset, to: week.today)! }
    func average() -> HealthEnergyAverage? { HealthEnergyAverage(snapshot: snapshot, through: week) }
    for offset in [0, 15] {
        snapshot.restingEnergy[day(offset)] = 999
        snapshot.energy[day(offset)] = 999
    }
    snapshot.restingEnergy[day(1)] = 1800
    snapshot.energy[day(2)] = 400
    precondition(average() == nil)
    snapshot.energy[day(1)] = 0
    snapshot.restingEnergy[day(14)] = 1600
    snapshot.energy[day(14)] = 600
    for (index, pair) in [(Double.nan, 300.0), (1600, -.infinity), (1700, -1), (0, 300)].enumerated() {
        snapshot.restingEnergy[day(index + 3)] = pair.0
        snapshot.energy[day(index + 3)] = pair.1
    }
    let paired = average()!
    precondition(paired.days == 2 && paired.resting == 1700 && paired.active == 300)
    precondition(paired.total == 2000 && !paired.hasCoverage)
    for offset in 1...14 {
        snapshot.restingEnergy[day(offset)] = 1700
        snapshot.energy[day(offset)] = 450
    }
    precondition(average()!.days == 14 && average()!.total == 2150 && average()!.hasCoverage)
    for offset in 8...10 { snapshot.energy.removeValue(forKey: day(offset)) }
    precondition(average()!.days == 11 && !average()!.hasCoverage)
    snapshot.energy[day(8)] = 450
    for offset in 1...2 { snapshot.restingEnergy.removeValue(forKey: day(offset)) }
    precondition(average()!.days == 10 && average()!.hasCoverage)
    let tomorrow = HealthWeek(now: day(-1), calendar: calendar)
    precondition(HealthEnergyAverage(snapshot: snapshot, through: tomorrow) == nil)
    snapshot.pending = [.restingEnergy]
    precondition(average() == nil)
    snapshot.pending = []
    snapshot.failed = [.energy]
    precondition(average() == nil)
    print("14 天同日能量均值、缺测、真实零值、授权状态、夏令时与跨日边界通过")
}
checkEnergy()

var body = HealthSnapshot(week: week)
func reading(_ type: HealthMetric, _ raw: Double) -> BodyReading? {
    BodyReading(id: UUID(), date: noon, metric: type, rawValue: raw)
}
precondition(reading(.bodyFat, 0.175)?.value == 17.5)
precondition(reading(.bodyFat, 17.5) == nil && reading(.bodyFat, .nan) == nil)
precondition(reading(.leanMass, 54)?.value == 54 && reading(.waist, 80)?.value == 80)
body.bodyReadings[.height] = [reading(.height, 180)!]
body.bodyReadings[.bodyFat] = [reading(.bodyFat, 0.19)!]
body.weights = [weight(5, 7, 81), weight(0, 8, 90), weight(1, 9, .nan), weight(6, 18, 77)]
func bmi(_ selected: Set<HealthMetric>, _ height: Double?) -> BodyHistory {
    body.bodyHistory(for: .bmi, selected: selected, profileHeight: height)
}
precondition(bmi([.weight], 178).readings.isEmpty)
precondition(bmi([.bmi], 178).readings.isEmpty)
precondition(bmi([.weight, .bmi], nil).readings.isEmpty)
let calculated = bmi(all, 160)
precondition(calculated.estimatedFrom == "健康中的身高" && calculated.readings.count == 2)
precondition(abs(calculated.readings.last!.value - 25) < 0.001)
precondition(calculated.readings.map(\.id) == [body.weights[1].id, body.weights[0].id])
precondition(bmi([.weight, .bmi], 200).readings.map(\.value) == [22.5, 20.25])
body.bodyReadings[.bmi] = [reading(.bmi, 23.5)!]
let recorded = bmi(all, 180)
precondition(recorded.estimatedFrom == nil && recorded.readings.map(\.value) == [23.5])
precondition(recorded.valueRange.lowerBound < 23.5 && recorded.valueRange.upperBound > 23.5)
precondition(body.emptyTypes(in: bodyTypes) == [.leanMass, .waist])
precondition(body.summary(selected: bodyTypes, share: true, now: noon) == nil)
precondition(body.summary(selected: all, share: true, now: noon) == body.summary(selected: [.weight], share: true, now: noon))
print("身体测量换算、BMI 来源和本机数据隔离测试通过")

// Plot actual timestamps, even for multiple measurements a day or a long gap.
let fatSamples = (0..<35).map { offset in
    BodyReading(id: UUID(), date: noon.addingTimeInterval(-Double(offset) * 3600),
                metric: .bodyFat, rawValue: 0.20 + Double(offset) / 1000)!
}
body.bodyReadings[.bodyFat] = fatSamples
let fat = body.bodyHistory(for: .bodyFat, selected: all, profileHeight: nil)
precondition(fat.readings.count == 30 && fat.readings.first?.id == fatSamples[29].id)
precondition(fat.readings.last?.value == 20 && fat.estimatedFrom == nil)
precondition(fat.nearest(to: noon.addingTimeInterval(-3500))?.id == fatSamples[1].id)
precondition(fat.valueRange.contains(20) && fat.valueRange.contains(22.9))
body.failed = [.bmi]
body.pending = [.bodyFat]
precondition(bmi(all, 180).readings.isEmpty)
precondition(body.bodyHistory(for: .bodyFat, selected: all, profileHeight: nil).readings.isEmpty)
precondition(empty.bodyHistory(for: .bodyFat, selected: all, profileHeight: 180).nearest(to: noon) == nil)
print("BMI 与体脂率折线图的时间顺序、范围、选点与授权测试通过")

var joined = HealthSnapshot(week: week)
joined.apply(.steps([week.today: 300]))
joined.apply(.pending(.energy))
joined.apply(.failed(.waist, "offline"))
joined.apply(.resting([week.today: 1550]))
precondition(joined.steps[week.today] == 300 && joined.restingEnergy[week.today] == 1550)
precondition(joined.pending == [.energy] && joined.failed == [.waist] && joined.energy.isEmpty)
print("Independent health results preserve successes, permission prompts and failures")
