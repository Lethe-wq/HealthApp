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
    let profile: PersonalGoals
    let openSettings: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    private var goal: Bool { profile.confirmed && profile.calories > 0 }
    private var gap: Double { profile.calories - totals.energy }
    private var progress: Double { goal ? min(1, totals.energy / profile.calories) : 0 }
    private var accent: Color { goal && gap < 0 ? JournalStyle.apricot : JournalStyle.mint }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(goal ? (gap < 0 ? "超出目标 · 千卡" : "剩余热量 · 千卡") : "已确认摄入 · 千卡")
                        .font(.subheadline.weight(.medium)).foregroundStyle(accent)
                    Text((goal ? abs(gap) : totals.energy).mealNumber())
                        .font(.system(size: 52, weight: .semibold, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.52)
                    if goal {
                        Text("已摄入 \(totals.energy.mealNumber()) / \(profile.calories.mealNumber())")
                            .font(.footnote).monospacedDigit()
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
                        VStack(spacing: 4) {
                            Image(systemName: "fork.knife")
                            Text("\(mealCount) 餐").font(.caption.bold())
                        }
                    }.frame(width: 84, height: 84).padding(5)
                }
            }
            if totals.hasRange {
                Text("按份量估算约 \(totals.low.mealNumber())–\(totals.high.mealNumber()) 千卡").font(.caption)
            }
            Rectangle().fill(.white.opacity(0.2)).frame(height: 1)
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .top))
            layout {
                nutrient("蛋白质", totals.protein, accent: JournalStyle.mint)
                nutrient("碳水", totals.carbs, accent: JournalStyle.apricot)
                nutrient("脂肪", totals.fat, accent: Color(red: 0.66, green: 0.85, blue: 1))
            }
            if goal && profile.protein > 0 {
                GeometryReader { bounds in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.2))
                        Capsule().fill(JournalStyle.mint)
                            .frame(width: bounds.size.width * min(1, totals.protein / profile.protein))
                    }
                }.frame(height: 5).accessibilityHidden(true)
                Text("蛋白质目标 \(profile.protein.mealNumber()) 克 · " +
                     (totals.protein >= profile.protein ? "已达到" : "还差 \((profile.protein - totals.protein).mealNumber(1)) 克"))
                    .font(.caption).padding(.top, -8)
            }
        }.padding(20).foregroundStyle(.white)
            .background(JournalStyle.hero, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func nutrient(_ label: String, _ value: Double, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Circle().fill(accent).frame(width: 6, height: 6)
                Text(label).font(.caption)
            }
            Text("\(value.mealNumber(1)) 克").font(.headline.monospacedDigit())
        }.frame(maxWidth: .infinity, alignment: .leading)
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
