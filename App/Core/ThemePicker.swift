import SwiftUI

struct ThemePicker: View {
    @Binding var selection: JournalTheme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            ThemeChoices(selection: $selection)
        }
        .background(JournalStyle(selection, scheme: scheme).paper)
        .navigationTitle("主题配色")
    }
}

struct ThemeChoices: View {
    @Binding var selection: JournalTheme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let style = JournalStyle(selection, scheme: scheme)
        VStack(alignment: .leading, spacing: 18) {
            preview(style)
            HStack {
                Text("选择配色").font(.headline)
                Spacer()
                Text("点选即保存").font(.footnote).foregroundStyle(.secondary)
            }
            let columns = Array(repeating: GridItem(.flexible(), spacing: 14),
                                count: size.isAccessibilitySize ? 1 : 2)
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(JournalTheme.allCases, id: \.self) { theme in
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            selection = theme
                        }
                    } label: {
                        tile(theme)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(theme.palette.name)
                    .accessibilityAddTraits(selection == theme ? .isSelected : [])
                }
            }
            Text("配色随系统自动适应浅色和深色模式。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(20)
    }

    private func tile(_ theme: JournalTheme) -> some View {
        let style = JournalStyle(theme, scheme: scheme)
        let selected = selection == theme
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: theme.palette.symbol)
                    .font(.title2).foregroundStyle(style.highlight).frame(height: 30)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? .white : .white.opacity(0.4))
            }
            Text(theme.palette.name).font(.headline)
        }
        .padding(15).foregroundStyle(.white)
        .background(style.hero, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 21, style: .continuous).inset(by: -4)
                .strokeBorder(style.tint, lineWidth: selected ? 2 : 0)
        }
        .contentShape(Rectangle())
    }

    private func preview(_ style: JournalStyle) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("剩余热量 · 千卡").font(.subheadline.weight(.medium)).foregroundStyle(style.highlight)
                    Text("680").font(.system(.largeTitle, design: .rounded, weight: .semibold))
                    Text("配色预览 · 示例数据").font(.caption).foregroundStyle(.white.opacity(0.85))
                }
                Spacer(minLength: 0)
                if !size.isAccessibilitySize {
                    ZStack {
                        Circle().stroke(.white.opacity(0.15), lineWidth: 7)
                        Circle().trim(from: 0, to: 0.66)
                            .stroke(style.highlight, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "fork.knife").font(.title2)
                    }.frame(width: 67, height: 67).padding(5)
                }
            }
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 16))
            layout {
                sample("蛋白质", 0.75, style.highlight)
                sample("碳水", 0.6, style.apricot)
                sample("脂肪", 0.5, style.detail)
            }
        }
        .padding(20).foregroundStyle(.white)
        .background(style.hero, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(selection.palette.name)配色预览，示例数据")
    }

    private func sample(_ title: String, _ fraction: CGFloat, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.caption.weight(.medium))
            Capsule().fill(.white.opacity(0.16)).frame(height: 5)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(color).frame(width: proxy.size.width * fraction)
                    }
                }
        }
    }
}
