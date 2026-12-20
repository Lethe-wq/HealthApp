import SwiftUI

struct IntakeCard: View {
    @Environment(\.journalStyle) private var style
    let totals: MealTotals
    let mealCount: Int
    let day: Date
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var health: HealthStore
    let openSettings: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var expanded = false

    var body: some View {
        let budget = health.budget(for: day, settings: settings)
        let past = Calendar.current.compare(day, to: .now, toGranularity: .day) == .orderedAscending
        let history = past ? settings.targets[MealAdviceContext.localDate(day)] : nil
        let profile = history?.applying(to: settings.profile) ?? budget.applied
        let goal = profile.confirmed && profile.calories > 0 && (!past || history != nil)
        let gap = profile.calories - totals.energy
        let progress = goal ? min(1, totals.energy / profile.calories) : 0
        let accent = goal && gap < 0 ? style.apricot : style.highlight
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(goal ? (gap < 0 ? "超出目标 · 千卡" : "剩余热量 · 千卡") : "已确认摄入 · 千卡")
                        .font(.subheadline.weight(.medium)).foregroundStyle(accent)
                    Text((goal ? abs(gap) : totals.energy).mealNumber())
                        .font(.system(size: 42, weight: .semibold, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.52)
                    if goal {
                        let target = past ? "当日预算" : (budget.dynamic ? "预算" : "目标")
                        Text("已摄入 \(totals.energy.mealNumber())  ·  \(target) \(profile.calories.mealNumber(1)) 千卡")
                            .font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(.white.opacity(0.9))
                    } else if past {
                        Text("当天未保存目标").font(.footnote)
                    } else {
                        Button("设置每日目标", systemImage: "arrow.up.right", action: openSettings)
                            .font(.footnote.bold()).foregroundStyle(accent)
                    }
                }
                Spacer(minLength: 0)
                if !size.isAccessibilitySize {
                    ZStack {
                        Circle().stroke(.white.opacity(0.14), lineWidth: 8)
                        Circle().trim(from: 0, to: progress)
                            .stroke(accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: progress)
                        VStack(spacing: 4) {
                            Image(systemName: "fork.knife")
                            Text("\(mealCount) 餐").font(.caption.bold())
                        }
                    }.frame(width: 72, height: 72).padding(5)
                }
            }
            if budget.dynamic && goal && (expanded || budget.note != nil) { BudgetDetails(budget: budget) }
            if expanded, let history {
                Text("当日基础 \(history.base.mealNumber()) 千卡 · \(history.dynamic ? "动态调整 \(history.adjustment > 0 ? "+" : "")\(history.adjustment.mealNumber()) 千卡" : "固定模式")")
                    .font(.caption)
            }
            if totals.hasRange {
                Text("按份量估算约 \(totals.low.mealNumber())–\(totals.high.mealNumber()) 千卡").font(.caption)
            }
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack {
                    Rectangle().fill(.white.opacity(0.22)).frame(height: 1)
                    Text(expanded ? "收起详情" : "营养详情").fixedSize(horizontal: true, vertical: false)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }.font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.9))
                    .frame(minHeight: 26).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(expanded ? "收起详情" : "营养详情")
            let targets = profile.macroTargets
            let layout = size >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            layout {
                nutrient("蛋白质", totals.protein, target: goal ? profile.protein : nil, accent: style.highlight)
                nutrient("碳水", totals.carbs, target: targets?.carbs, accent: style.apricot)
                nutrient("脂肪", totals.fat, target: targets?.fat, accent: style.detail)
            }
            if !past && goal && (expanded || targets == nil) {
                Button(action: openSettings) {
                    HStack {
                        Text(targets == nil ? "请核对热量与蛋白质目标" :
                            (profile.customMacros == nil ? "碳水和脂肪为估算目标" : "已自定义碳水和脂肪"))
                            .foregroundStyle(.white.opacity(0.84))
                        Spacer(minLength: 4)
                        Label("调整目标", systemImage: "slider.horizontal.3").foregroundStyle(style.highlight)
                    }.font(.caption.weight(.medium)).padding(.vertical, 4).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(.horizontal, 18).padding(.vertical, 16).foregroundStyle(.white)
            .background(style.hero, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func nutrient(_ label: String, _ value: Double, target: Double?, accent: Color) -> some View {
        let intake = IntakeProgress(value, target: target)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle().fill(accent).frame(width: 6, height: 6)
                Text(label).font(.subheadline.weight(.medium))
            }
            Text("\(intake.amount.mealNumber(1)) 克")
                .font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityLabel("已摄入 \(intake.amount.mealNumber(1)) 克")
            Capsule().fill(.white.opacity(0.16))
                .frame(height: 6)
                .overlay(alignment: .leading) {
                    IntakeFill(fraction: intake.fraction).fill(accent)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: intake.fraction)
                }.padding(.vertical, 2).accessibilityHidden(true)
            if expanded {
                Text(intake.target.map { "目标 \($0.mealNumber(1)) 克" } ?? "未设目标")
                    .font(.caption).foregroundStyle(.white.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.7)
            }
            if let gap = intake.remaining, expanded || gap < 0 {
                let amount = (abs(gap) * 10).rounded() / 10
                Text(amount == 0 ? "已达标" : "\(gap < 0 ? "超出" : "还差") \(amount.mealNumber(1)) 克")
                    .font(.caption.weight(.medium)).foregroundStyle(accent)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }.monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }
}

// Animate only the filled path. The track and surrounding scroll layout stay fixed.
private struct IntakeFill: Shape {
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Capsule().path(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width * fraction, height: rect.height))
    }
}

struct JournalActions: View {
    @Environment(\.journalStyle) private var style
    let start: (MealDraft.Start) -> Void
    let reuse: () -> Void
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: size >= .accessibility3 ? 1 : (size >= .xxLarge ? 2 : 4))
        VStack(spacing: 8) {
            LazyVGrid(columns: columns, spacing: 8) {
                action("拍照记餐", "camera.fill", style.tint) { start(.photo) }
                action("AI 文字", "text.bubble.fill", style.comparison) { start(.text) }
                action("常用食物", "star.fill", .orange) { start(.library) }
                action("手动记录", "square.and.pencil", .blue) { start(.manual) }
            }
            Divider()
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
            layout {
                Button("复用餐食", systemImage: "doc.on.doc", action: reuse)
                Spacer()
                Button("扫描标签", systemImage: "text.viewfinder") { start(.label) }
            }.font(.subheadline.weight(.medium)).foregroundStyle(style.ink).padding(.horizontal, 6)
        }.padding(.horizontal, 14).padding(.vertical, 10).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 21))
    }
    private func action(_ title: String, _ icon: String, _ color: Color, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title3).foregroundStyle(color)
                    .frame(width: 39, height: 39).background(color.opacity(0.12), in: Circle())
                Text(title).font(.caption.weight(.medium)).foregroundStyle(.primary).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
    }
}
