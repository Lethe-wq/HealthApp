import SwiftUI

struct AppSettingsView: View {
    @Environment(\.journalStyle) private var style
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var health: HealthStore
    @Environment(\.dismiss) private var dismiss

    private var profile: PersonalGoals { settings.profile }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    ProfileEditor(page: .goals, profile: profile)
                } label: {
                    SettingsGoalCard(profile: profile)
                }
                .listRowBackground(style.hero)
            }

            Section {
                NavigationLink {
                    ThemePicker(selection: $settings.theme)
                } label: {
                    SettingsRow("主题配色", "paintpalette.fill", style.tint, settings.theme.palette.name)
                }
            }

            Section("身体与饮食") {
                editor(.personal, "person.fill", style.tint)
                editor(.goals, "target", style.ink)
                NavigationLink {
                    BudgetSettingsView()
                } label: {
                    SettingsRow("热量预算", "flame.fill", .orange,
                                settings.budgetMode == .dynamic ? "动态" : "固定")
                }
                editor(.macros, "chart.pie.fill", style.comparison,
                       profile.confirmed ? (profile.customMacros == nil ? "自动分配" : "自定义") : "未设置")
                editor(.diet, "fork.knife", .brown)
            }

            Section("AI 与健康") {
                NavigationLink {
                    AISettingsView()
                } label: {
                    SettingsRow("AI 服务", "sparkles", .purple, settings.provider.rawValue)
                }
                NavigationLink {
                    PortionMemoryView()
                } label: {
                    SettingsRow("份量纠错记录", "scalemass.fill", .blue, "\(settings.corrections.count) 项")
                }
                NavigationLink {
                    PersonalizationView()
                } label: {
                    SettingsRow("餐具与识别统计", "cup.and.saucer.fill", style.ink, "\(settings.samples.count) 项")
                }
                NavigationLink {
                    HealthSettingsView()
                } label: {
                    SettingsRow("Apple 健康", "heart.fill", .pink,
                                health.available ? "已选 \(health.selected.count) 项" : "不可用")
                }
            }

            Section {
                NavigationLink {
                    BackupView()
                } label: {
                    SettingsRow("备份、恢复与导出", "externaldrive.fill", .gray)
                }
            } header: {
                Text("数据管理")
            } footer: {
                let info = Bundle.main.infoDictionary
                let version = info?["CFBundleShortVersionString"] as? String ?? ""
                let build = info?["CFBundleVersion"] as? String ?? ""
                Text("食练手记  \(version) (\(build))")
                    .frame(maxWidth: .infinity).padding(.top, 8)
            }
        }
        .scrollContentBackground(.hidden).background(style.paper)
        .listSectionSpacing(.compact)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
            }
        }
        .toolbar(.hidden, for: .tabBar)
    }

    private func editor(_ page: ProfileEditor.Page, _ icon: String, _ color: Color, _ value: String? = nil) -> some View {
        NavigationLink {
            ProfileEditor(page: page, profile: profile)
        } label: {
            SettingsRow(page.rawValue, icon, color, value)
        }
    }
}

private struct SettingsRow: View {
    let title: String
    let icon: String
    let color: Color
    let value: String?

    init(_ title: String, _ icon: String, _ color: Color, _ value: String? = nil) {
        self.title = title
        self.icon = icon
        self.color = color
        self.value = value
    }

    var body: some View {
        LabeledContent {
            if let value { Text(value).font(.subheadline) }
        } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color).frame(width: 30, height: 30)
                    .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

private struct SettingsGoalCard: View {
    @Environment(\.journalStyle) private var style
    let profile: PersonalGoals
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("每日基础目标", systemImage: "target")
                Spacer()
                if profile.confirmed {
                    Text(profile.direction == .gradual ? "减脂" : "维持体重")
                }
            }
            .font(.subheadline.weight(.medium)).foregroundStyle(style.highlight)

            if profile.confirmed {
                EnergyValue(calories: profile.calories)
                let protein = "蛋白质 \(profile.protein.mealNumber(1)) 克"
                if let rate = profile.weeklyLossKg, profile.usesWeeklyGoal {
                    Text("\(protein)   ·   每周减重 \(rate.mealNumber(3)) 千克").font(.subheadline)
                } else {
                    Text(protein).font(.subheadline)
                }
            } else {
                Text("设置每日目标").font(.title2.bold())
                Text("根据个人资料估算，或手动填写").font(.subheadline)
            }
        }
        .foregroundStyle(.white).padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

struct EnergyValue: View {
    let calories: Double
    var body: some View {
        Text("\(Text(calories.mealNumber(1)).font(.system(.largeTitle, design: .rounded, weight: .semibold))) 千卡／天")
            .font(.subheadline).monospacedDigit()
    }
}

private struct PortionMemoryView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var deletingAll = false

    var body: some View {
        List {
            Section {
                if settings.corrections.isEmpty {
                    Text("暂无份量修正。在 AI 记餐后调整份量并确认，这里就会显示记录。").foregroundStyle(.secondary)
                }
                ForEach(settings.corrections) { correction in
                    LabeledContent(correction.name, value: "\(correction.amount.mealNumber(2)) \(correction.basis.unit)")
                }.onDelete { offsets in
                    settings.forget(Set(offsets.map { settings.corrections[$0].id }))
                }
            } footer: {
                Text("仅在本机保存最近 100 种食物的名称、单位和修正后份量。下次识别时可选用，不自动修改餐食。左滑可删除。")
            }
            if !settings.corrections.isEmpty {
                Button("清空纠错记录", role: .destructive) { deletingAll = true }
            }
        }.journalForm().navigationTitle("份量纠错记录")
            .confirmationDialog("清空所有纠错记录？已保存的餐食不受影响。", isPresented: $deletingAll, titleVisibility: .visible) {
                Button("清空", role: .destructive) { settings.forget(Set(settings.corrections.map(\.id))) }
            }
    }
}
