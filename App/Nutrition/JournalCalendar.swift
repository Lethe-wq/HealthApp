import SwiftUI
import SwiftData

struct JournalCalendar: View {
    @Environment(\.journalStyle) private var style
    @State private var selected = Calendar.current.startOfDay(for: .now)

    var body: some View {
        let calendar = Calendar.current
        let month = calendar.dateInterval(of: .month, for: selected)!
        ScrollView {
            VStack(spacing: 18) {
                HStack {
                    Button { move(-1, from: month.start) } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    }.accessibilityLabel("上个月")
                    Spacer()
                    Text(month.start.formatted(.dateTime.year().month(.wide))).font(.title3.bold())
                    Spacer()
                    Button { move(1, from: month.start) } label: {
                        Image(systemName: "chevron.right").frame(width: 44, height: 44)
                    }.disabled(month.contains(.now)).accessibilityLabel("下个月")
                }
                MonthGrid(month: month, selected: $selected)
            }.padding(.horizontal, 20)
        }
        .background(style.paper)
        .toolbar(.hidden, for: .tabBar)
        .navigationTitle("记录日历").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("今天") { selected = calendar.startOfDay(for: .now) } }
    }

    private func move(_ offset: Int, from start: Date) {
        if let next = Calendar.current.date(byAdding: .month, value: offset, to: start) { selected = next }
    }
}

private struct MonthGrid: View {
    @Environment(\.journalStyle) private var style
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.modelContext) private var context
    @Binding var selected: Date
    @Query private var meals: [Meal]
    @Query private var marks: [CompleteDay]
    @State private var cache = MealTotalsCache()
    @State private var failed = false
    let month: DateInterval
    let calendar = Calendar.current

    init(month: DateInterval, selected: Binding<Date>) {
        self.month = month
        _selected = selected
        let start = month.start, end = month.end
        _meals = Query(filter: #Predicate { $0.confirmed && $0.date >= start && $0.date < end })
        let low = MealAdviceContext.localDate(start), high = MealAdviceContext.localDate(end)
        _marks = Query(filter: #Predicate { $0.key >= low && $0.key < high })
    }

    var body: some View {
        let totals = cache.totals(meals.filter { $0.date < .now || calendar.isDateInToday($0.date) }, calendar: calendar)
        let marked = Set(marks.map(\.key))
        let complete = totals.keys.filter { marked.contains(MealAdviceContext.localDate($0)) }
        let count = calendar.dateComponents([.day], from: month.start, to: month.end).day ?? 0
        let blanks = (calendar.component(.weekday, from: month.start) + 5) % 7
        VStack(spacing: 18) {
            HStack {
                Text("完整 \(complete.count) 天").foregroundStyle(style.ink)
                Spacer()
                Text("部分 \(totals.count - complete.count) 天").foregroundStyle(.secondary)
            }.font(.subheadline.bold())
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 8) {
                ForEach(["一","二","三","四","五","六","日"], id: \.self) {
                    Text($0).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                ForEach(0..<blanks, id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach(0..<count, id: \.self) { index in
                    if let day = calendar.date(byAdding: .day, value: index, to: month.start) {
                        cell(day, index: index, logged: totals[day] != nil, full: complete.contains(day))
                    }
                }
            }
            HStack(spacing: 14) {
                legend("完整", style.onWhite)
                legend("部分", style.apricot.opacity(0.65))
                legend("未记录", Color.secondary.opacity(0.12))
            }.font(.caption)
        }
        .padding(16).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
        detail(totals[selected], full: complete.contains(selected))
            .alert("完整日标记保存失败", isPresented: $failed) { Button("好") {} }
    }

    private func legend(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 5) { RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 12, height: 12); Text(text) }
    }

    private func cell(_ day: Date, index: Int, logged: Bool, full: Bool) -> some View {
        let fill = full ? style.onWhite : (logged ? style.apricot.opacity(0.65) : Color.secondary.opacity(0.12))
        return Button { selected = day } label: {
            Text("\(index + 1)").font(.subheadline.weight(.medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, minHeight: 38)
                .foregroundStyle(full ? .white : logged ? .black : Color.primary)
                .background(day > .now ? Color.clear : fill, in: RoundedRectangle(cornerRadius: 11))
                .overlay { if selected == day { RoundedRectangle(cornerRadius: 12).stroke(style.tint, lineWidth: 2).padding(-3) } }
        }.buttonStyle(.plain).disabled(day > .now)
            .accessibilityLabel("\(index + 1) 日 · \(full ? "完整" : logged ? "部分" : "未记录")")
            .accessibilityAddTraits(selected == day ? .isSelected : [])
    }

    private func detail(_ total: MealTotals?, full: Bool) -> some View {
        let target = settings.targets[MealAdviceContext.localDate(selected)]
        return VStack(alignment: .leading, spacing: 14) {
            Text(selected.formatted(.dateTime.month().day().weekday(.wide))).font(.headline)
            if let total {
                Text("\(total.energy.mealNumber()) 千卡").font(.title.bold()).foregroundStyle(style.ink)
                Text("蛋白质 \(total.protein.mealNumber(1)) · 碳水 \(total.carbs.mealNumber(1)) · 脂肪 \(total.fat.mealNumber(1)) 克")
                    .font(.subheadline)
                if let target {
                    LabeledContent("当日预算", value: "\(target.calories.mealNumber()) 千卡")
                    LabeledContent("蛋白质目标", value: "\(target.protein.mealNumber(1)) 克")
                } else {
                    Text("当天未保存目标").font(.footnote).foregroundStyle(.secondary)
                }
                Divider()
                Toggle("这一天已记完整", isOn: Binding(get: { full }, set: { value in
                    do { try MealService(context: context, settings: settings).mark(selected, complete: value) }
                    catch { failed = true }
                }))
            } else {
                Text("当天没有已确认的餐食。").foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
    }
}
