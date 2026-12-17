import SwiftUI

enum JournalStyle {
    static let pine = Color(red: 0.055, green: 0.225, blue: 0.195)
    static let mint = Color(red: 0.77, green: 0.94, blue: 0.65)
    static let apricot = Color(red: 1, green: 0.77, blue: 0.54)
    static let ink = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.6, green: 0.88, blue: 0.74, alpha: 1) :
            UIColor(red: 0.06, green: 0.36, blue: 0.26, alpha: 1)
    })
    static let hero = LinearGradient(colors: [pine, Color(red: 0.1, green: 0.35, blue: 0.29)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct IntakeCard: View {
    let totals: MealTotals
    let mealCount: Int
    let day: Date
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var health: HealthStore
    let openSettings: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let budget = health.budget(for: day, settings: settings)
        let profile = budget.applied
        let goal = profile.confirmed && profile.calories > 0
        let gap = profile.calories - totals.energy
        let progress = goal ? min(1, totals.energy / profile.calories) : 0
        let accent = goal && gap < 0 ? JournalStyle.apricot : JournalStyle.mint
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(goal ? (gap < 0 ? "超出目标 · 千卡" : "剩余热量 · 千卡") : "已确认摄入 · 千卡")
                        .font(.subheadline.weight(.medium)).foregroundStyle(accent)
                    Text((goal ? abs(gap) : totals.energy).mealNumber())
                        .font(.system(size: 52, weight: .semibold, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.52)
                    if goal {
                        Text("\(budget.dynamic ? "今日预算" : "每日目标") \(profile.calories.mealNumber(1)) 千卡")
                            .font(.subheadline.bold()).monospacedDigit()
                        Text("已摄入 \(totals.energy.mealNumber()) 千卡")
                            .font(.footnote).monospacedDigit().foregroundStyle(.white.opacity(0.85))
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
                    }.frame(width: 84, height: 84).padding(5)
                }
            }
            if budget.dynamic && goal { BudgetDetails(budget: budget) }
            if totals.hasRange {
                Text("按份量估算约 \(totals.low.mealNumber())–\(totals.high.mealNumber()) 千卡").font(.caption)
            }
            Rectangle().fill(.white.opacity(0.2)).frame(height: 1)
            let targets = profile.macroTargets
            let layout = size >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            layout {
                nutrient("蛋白质", totals.protein, target: goal ? profile.protein : nil, accent: JournalStyle.mint)
                nutrient("碳水", totals.carbs, target: targets?.carbs, accent: JournalStyle.apricot)
                nutrient("脂肪", totals.fat, target: targets?.fat, accent: Color(red: 0.66, green: 0.85, blue: 1))
            }
            if goal {
                Button(action: openSettings) {
                    HStack {
                        Text(targets == nil ? "请核对热量与蛋白质目标" :
                            (profile.customMacros == nil ? "碳水和脂肪为估算目标" : "已自定义碳水和脂肪"))
                            .foregroundStyle(.white.opacity(0.84))
                        Spacer(minLength: 4)
                        Label("调整目标", systemImage: "slider.horizontal.3").foregroundStyle(JournalStyle.mint)
                    }.font(.caption.weight(.medium)).padding(.vertical, 4).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(20).foregroundStyle(.white)
            .background(JournalStyle.hero, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func nutrient(_ label: String, _ value: Double, target: Double?, accent: Color) -> some View {
        let intake = IntakeProgress(value, target: target)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Circle().fill(accent).frame(width: 6, height: 6)
                Text(label).font(.subheadline.weight(.medium))
            }
            Text("\(intake.amount.mealNumber(1)) 克")
                .font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityLabel("已摄入 \(intake.amount.mealNumber(1)) 克")
            Text(intake.target.map { "目标 \($0.mealNumber(1)) 克" } ?? "未设目标")
                .font(.caption).foregroundStyle(.white.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.7)
            Capsule().fill(.white.opacity(0.16))
                .frame(height: 6)
                .overlay(alignment: .leading) {
                    IntakeFill(fraction: intake.fraction).fill(accent)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: intake.fraction)
                }.padding(.vertical, 2).accessibilityHidden(true)
            if let gap = intake.remaining {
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
    let start: (MealDraft.Start) -> Void
    let reuse: () -> Void
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: size.isAccessibilitySize ? 1 : 4)
        VStack(spacing: 12) {
            LazyVGrid(columns: columns, spacing: 8) {
                action("拍照记餐", "camera.fill", .teal) { start(.photo) }
                action("AI 文字", "text.bubble.fill", .indigo) { start(.text) }
                action("常用食物", "star.fill", .orange) { start(.library) }
                action("手动记录", "square.and.pencil", .blue) { start(.manual) }
            }
            Divider()
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
            layout {
                Button("复用餐食", systemImage: "doc.on.doc", action: reuse)
                Spacer()
                Button("扫描标签", systemImage: "text.viewfinder") { start(.label) }
            }.font(.subheadline.weight(.medium)).foregroundStyle(JournalStyle.ink).padding(.horizontal, 6)
        }.padding(14).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 21))
    }
    private func action(_ title: String, _ icon: String, _ color: Color, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.title3).foregroundStyle(color)
                    .frame(width: 44, height: 44).background(color.opacity(0.12), in: Circle())
                Text(title).font(.caption.weight(.medium)).foregroundStyle(.primary).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
    }
}
