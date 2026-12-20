import SwiftUI

struct WeeklyHeadline: View {
    let review: WeekReview
    @Environment(\.journalStyle) private var style
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let report = review.report
        let profile = review.profile
        let current = review.period.isCurrent
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout())
        VStack(alignment: .leading, spacing: 10) {
            if let change = report.weightChange {
                layout {
                    Text("周均体重变化")
                    Spacer(minLength: 0)
                    if let loss = review.plannedLoss {
                        Text((review.metrics.plannedLoss == nil ? "当前计划" : "计划") + " −\(loss.mealNumber(3)) 千克")
                            .foregroundStyle(style.highlight)
                    }
                }.font(.subheadline.weight(.medium))
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(abs(change) < 0.005 ? "持平" : (change < 0 ? "−" : "+") + abs(change).mealNumber(2))
                        .font(.system(size: 41, weight: .semibold, design: .rounded))
                    if abs(change) >= 0.005 { Text("千克").font(.headline) }
                }
                WeightComparisonPlot(review: review)
                HStack(alignment: .top, spacing: 10) {
                    mean(report.prior, color: .white.opacity(0.88))
                    mean(report.current, color: style.highlight)
                }
            } else {
                Text("本期称重 \(report.current.weighIns) 天").font(.title2.bold())
                if let mean = report.current.weight {
                    Text("测量日均重 \(mean.mealNumber(2)) 千克").font(.headline).foregroundStyle(style.highlight)
                }
                Text("前一期称重 \(report.prior.weighIns) 天。两期各至少称重 3 天后比较均重。")
                    .font(.subheadline)
                if report.current.weighIns == 0 && current {
                    Text("可在「趋势 → 健康数据」检查体重读取。").font(.footnote)
                }
            }
            Divider().overlay(.white.opacity(0.3))
            NavigationLink {
                if current {
                    List {
                        CalorieReviewSection(report: report)
                        MaintenanceComparisonSection(report: report)
                    }.journalForm().navigationTitle("基础目标复核")
                } else {
                    HistoricalGoals(review: review)
                }
            } label: {
                layout {
                    Text((current ? "基础目标" : "期末基础目标") + (profile.confirmed ? "  \(profile.calories.mealNumber()) 千卡" : "未保存"))
                    Spacer(minLength: 0)
                    HStack(spacing: 3) {
                        Text(current ? WeeklyGoalStatus(report: report, profile: profile).summary : "每日目标")
                        Image(systemName: "chevron.right").font(.caption2)
                    }.foregroundStyle(style.highlight)
                }.font(.footnote.weight(.medium)).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("weeklyGoal")
        }.monospacedDigit().padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white)
            .background(style.hero, in: RoundedRectangle(cornerRadius: 24))
    }

    private func mean(_ period: PeriodReview, color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(period.days[0].formatted(.dateTime.month(.defaultDigits).day())) – \(period.days[6].formatted(.dateTime.month(.defaultDigits).day()))")
                .font(.caption2)
            if let weight = period.weight {
                let separator = type.isAccessibilitySize ? "\n" : " · "
                Text("\(weight.mealNumber(2)) 千克\(separator)\(period.weighIns) 天")
                    .font(.caption.bold()).foregroundStyle(color).multilineTextAlignment(.center)
            }
        }.frame(maxWidth: .infinity)
    }
}

private struct WeightComparisonPlot: View {
    let review: WeekReview
    @Environment(\.journalStyle) private var style

    var body: some View {
        let periods = [review.report.prior, review.report.current]
        let values = periods.flatMap(\.days).compactMap { review.weights[$0] }
        let high = values.max() ?? 0, low = values.min() ?? 0
        Canvas { context, size in
            let half = size.width / 2
            func height(_ value: Double) -> CGFloat {
                let scale = max(0.35, high - low)
                return size.height / 2 - (value - (low + high) / 2) / scale * (size.height - 12)
            }
            var divider = Path()
            divider.move(to: CGPoint(x: half, y: 0))
            divider.addLine(to: CGPoint(x: half, y: size.height))
            context.stroke(divider, with: .color(.white.opacity(0.24)), lineWidth: 1)
            for (index, period) in periods.enumerated() {
                let color: Color = index == 0 ? .white.opacity(0.76) : style.highlight
                let left = CGFloat(index) * half + 7
                if let average = period.weight {
                    var mean = Path()
                    mean.move(to: CGPoint(x: left, y: height(average)))
                    mean.addLine(to: CGPoint(x: left + half - 14, y: height(average)))
                    context.stroke(mean, with: .color(color.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
                var path = Path(), connected = false
                for (day, date) in period.days.enumerated() {
                    guard let value = review.weights[date] else { connected = false; continue }
                    let point = CGPoint(x: left + CGFloat(day) * (half - 14) / 6, y: height(value))
                    if connected { path.addLine(to: point) } else { path.move(to: point) }
                    connected = true
                    context.fill(Path(ellipseIn: CGRect(x: point.x-3, y: point.y-3, width: 6, height: 6)), with: .color(color))
                }
                context.stroke(path, with: .color(color), lineWidth: 2)
            }
        }.frame(height: 62).accessibilityLabel("两周每日实测体重，虚线为各周均重，缺测处留空")
    }
}

struct WeeklyMetricRow: View {
    let review: WeekReview
    let metric: WeekMetric
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout())
        HStack {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(metric == .calories ? "日均摄入" : "蛋白质达标").font(.subheadline).foregroundStyle(.secondary)
                    Text(review.headline(metric)).font(.title3.bold())
                }
                Spacer(minLength: 0)
                VStack(alignment: type >= .xxLarge ? .leading : .trailing, spacing: 5) {
                    if !review.report.current.logged.isEmpty {
                        WeekBars(days: review.days, metric: metric, selection: nil).frame(width: 108).accessibilityHidden(true)
                    }
                    Text(review.note(metric)).font(.caption).foregroundStyle(.secondary)
                }
            }
            if type >= .xxLarge { Spacer(minLength: 0) }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }.monospacedDigit().padding(.vertical, 12).frame(minHeight: 74).contentShape(Rectangle())
    }
}

private extension WeekReview {
    func headline(_ metric: WeekMetric) -> String {
        if metric == .calories {
            return report.current.calories.map { "\($0.mealNumber()) 千卡" } ?? "暂无均值"
        }
        if metrics.proteinDays > 0 { return "\(metrics.metProtein) / \(metrics.proteinDays) 天" }
        return report.current.protein.map { "日均 \($0.mealNumber(1)) 克" } ?? "暂无统计"
    }

    func note(_ metric: WeekMetric) -> String {
        guard !report.current.complete.isEmpty else { return "还没有完整日" }
        guard metrics.proteinDays > 0 else { return "完整日未保存目标" }
        if metric == .calories {
            let values = budgetDeltas
            guard values.count == report.current.complete.count else { return "仅 \(values.count) 天有预算，逐日查看" }
            let diff = (values.reduce(0, +) / Double(values.count)).rounded()
            return diff == 0 ? "与日均预算一致" : "比日均预算\(diff > 0 ? "多" : "少") \(abs(diff).mealNumber()) 千卡"
        }
        let short = proteinShortfalls
        if short.isEmpty { return "有目标的完整日均达标" }
        if short.count > 2 { return "\(short.count) 天低于目标" }
        return short.map { $0.id.formatted(.dateTime.weekday(.abbreviated)) }.joined(separator: "、") + "低于目标"
    }
}

private struct WeekBars: View {
    let days: [ReportDay]
    let metric: WeekMetric
    let selection: Binding<Date>?
    @Environment(\.journalStyle) private var style
    @Environment(\.dynamicTypeSize) private var type
    private var small: Bool { selection == nil }

    var body: some View {
        let top = max(1, days.map { max($0.value(metric) ?? 0, $0.goal(metric) ?? 0) }.max() ?? 0)
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(days) { day in
                if let selection {
                    let active = selection.wrappedValue == day.id
                    Button { selection.wrappedValue = day.id } label: {
                        VStack(spacing: 5) {
                            bar(day, top: top)
                            if type < .xxLarge {
                                Text(day.id.formatted(.dateTime.weekday(.abbreviated))).font(.caption2).foregroundStyle(.secondary)
                            }
                            Text(day.id.formatted(.dateTime.day(.twoDigits)).filter(\.isNumber))
                                .font(.caption.weight(.medium)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.55).frame(maxWidth: .infinity, minHeight: 28)
                                .foregroundStyle(active ? Color.white : .primary)
                                .background { if active { Circle().fill(style.onWhite) } }
                        }
                        .padding(.vertical, 6).frame(maxWidth: .infinity)
                        .background(active ? style.tint.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 14))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel("\(day.id.formatted(.dateTime.month().day())) · \(day.status) " +
                            (day.value(metric).map { "\($0.mealNumber(1)) \(metric.unit)" } ?? ""))
                        .accessibilityIdentifier("weekDay-\(MealAdviceContext.localDate(day.id))")
                        .accessibilityAddTraits(active ? .isSelected : [])
                } else { bar(day, top: top) }
            }
        }
    }

    private func bar(_ day: ReportDay, top: Double) -> some View {
        Canvas { context, size in
            let scale = (size.height - 4) / top
            let width = size.width * (small ? 0.65 : 0.52)
            if let value = day.value(metric) {
                let height = max(1, value * scale)
                let frame = CGRect(x: (size.width - width)/2, y: size.height - height, width: width, height: height)
                let path = Path(roundedRect: frame, cornerRadius: small ? 2 : 5)
                let short = metric == .protein && (day.difference(metric) ?? 0) < 0
                context.fill(path, with: .color(day.complete ? (short ? .orange : style.ink) : .secondary.opacity(0.24)))
                if !day.complete && !small {
                    var stripes = Path()
                    for offset in stride(from: CGFloat.zero, through: width + height, by: 6) {
                        stripes.move(to: CGPoint(x: frame.minX + offset, y: size.height))
                        stripes.addLine(to: CGPoint(x: frame.minX, y: size.height - offset))
                    }
                    context.drawLayer { layer in
                        layer.clip(to: path)
                        layer.stroke(stripes, with: .color(.secondary), lineWidth: 1)
                    }
                }
            }
            if let target = day.goal(metric) {
                var line = Path()
                let y = size.height - target * scale
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(line, with: .color(.primary.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }.frame(height: small ? 25 : 105)
    }
}

struct WeeklyDailyView: View {
    let review: WeekReview
    @State private var metric: WeekMetric
    @State private var selected: Date
    @Environment(\.journalStyle) private var style
    @Environment(\.dynamicTypeSize) private var type

    init(review: WeekReview, metric: WeekMetric) {
        self.review = review
        _metric = State(initialValue: metric)
        _selected = State(initialValue: review.focus(metric))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(review.period.week.reportRange).font(.subheadline).foregroundStyle(.secondary)
                Picker("查看指标", selection: $metric) {
                    ForEach(WeekMetric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 13) {
                    Text((metric == .calories ? "日均摄入 " : (review.metrics.proteinDays > 0 ? "蛋白质达标 " : "蛋白质 ")) + review.headline(metric))
                        .font(.headline)
                    WeekBars(days: review.days, metric: metric, selection: $selected)
                    Text("虚线为当日\(metric == .calories ? "预算" : "目标")，斜纹为部分记录。" +
                         (metric == .protein ? "橙色表示未达标。" : ""))
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(14).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
                if let day = review.days.first(where: { $0.id == selected }) { detail(day) }
                NavigationLink { WeeklyMarks(review: review) } label: {
                    Label("核对完整日", systemImage: "calendar").frame(maxWidth: .infinity, minHeight: 44)
                }
            }.padding(16)
        }.background(style.paper).navigationTitle("逐日回看").navigationBarTitleDisplayMode(.inline)
    }

    private func detail(_ day: ReportDay) -> some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return VStack(alignment: .leading, spacing: 12) {
            layout {
                Text(day.id.formatted(.dateTime.month().day().weekday(.wide))).bold()
                Spacer(minLength: 0)
                Text(day.status).font(.subheadline)
            }
            Text(difference(day)).foregroundStyle(style.highlight).font(.headline)
            Divider().overlay(.white.opacity(0.3))
            layout {
                value("摄入", day.total?.energy, "千卡")
                value("蛋白质", day.total?.protein, "克")
                value("体重", day.weight, "千克")
            }
            if let target = day.target {
                Text("当日预算 \(target.calories.mealNumber()) 千卡 · 蛋白质目标 \(target.protein.mealNumber(1)) 克")
                    .font(.footnote).foregroundStyle(.white.opacity(0.9))
            }
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white)
            .background(style.hero, in: RoundedRectangle(cornerRadius: 22))
    }

    private func value(_ label: String, _ amount: Double?, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.8))
            Text(amount.map { "\($0.mealNumber(2)) \(unit)" } ?? "未记录").font(.subheadline.bold()).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func difference(_ day: ReportDay) -> String {
        guard day.total != nil else { return "当天没有已确认的餐食。" }
        guard day.complete else { return "当天还没记完，暂不比较目标。" }
        guard let delta = day.difference(metric) else { return "当天未保存目标。" }
        let unit = metric.unit
        if abs(delta) < 0.005 { return "\(metric.rawValue)与目标一致" }
        return (metric == .calories ? "摄入比预算" : "蛋白质比目标") +
            (delta > 0 ? "多" : "少") + " \(abs(delta).mealNumber(2)) \(unit)"
    }
}
