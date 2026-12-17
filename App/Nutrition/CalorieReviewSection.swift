import SwiftUI

struct CalorieReviewSection: View {
    let report: JournalReport
    @EnvironmentObject private var settings: AppSettings
    @State private var confirm = false
    @State private var showSettings = false
    @State private var error: String?

    private var profile: PersonalGoals { settings.profile }

    var body: some View {
        let estimate = report.reassessment(profile: profile)
        Section {
            if profile.usesWeeklyGoal, let rate = profile.weeklyLossKg {
                LabeledContent("期望每周减重", value: "\(rate.mealNumber(3)) 千克")
                LabeledContent("期望每日缺口", value: "约 \((GoalEstimate.dailyDeficit(for: rate)).mealNumber()) 千卡")
                LabeledContent("缺口上限", value: (profile.customDeficitLimits ?? .standard).summary)
            }
            if let estimate {
                if profile.usesWeeklyGoal, let trend = report.energyTrend {
                    trendRows(trend, estimate: estimate)
                } else {
                    Text("用近七天均重和设置中的个人资料重新估算。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if profile.confirmed {
                    LabeledContent("当前基础目标", value: "\(profile.calories.mealNumber()) 千卡")
                }
                LabeledContent("建议基础目标") {
                    Text("\(estimate.calories.mealNumber()) 千卡").fontWeight(.semibold).foregroundStyle(.primary)
                }
                if let proposed = profile.applying(estimate) {
                    if profile.confirmed && proposed.calories == profile.calories {
                        Label("当前目标与建议一致", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    } else {
                        Button("查看并确认热量目标") { confirm = true }
                            .confirmationDialog("将每日基础目标设为 \(proposed.calories.mealNumber()) 千卡？",
                                                isPresented: $confirm, titleVisibility: .visible) {
                                Button(needsCaution(estimate) ? "了解风险并更新" : "确认更新") {
                                    do { try settings.save(proposed) }
                                    catch { self.error = error.localizedDescription }
                                }
                                Button("取消", role: .cancel) {}
                            } message: {
                                Text(confirmation(for: proposed, estimate: estimate))
                            }
                    }
                } else {
                    Text("当前蛋白质目标与建议热量无法分配，请手动核对。").foregroundStyle(.orange)
                }
            } else {
                Text(unavailableReason).font(.subheadline).foregroundStyle(.secondary)
            }
            if let error { Text(error).foregroundStyle(.orange) }
            Button(profile.usesWeeklyGoal ? "调整每周减重或手动填写目标" : "设置每周期望减重或手动调整") {
                showSettings = true
            }
        } header: {
            Text(profile.usesWeeklyGoal ? "自适应热量目标" : "目标复核")
        } footer: {
            Text("周报仅校准基础目标，须手动确认。动态预算只调整当天的摄入目标。")
        }
        .sheet(isPresented: $showSettings) { AppSettingsView() }
        .onChange(of: estimate?.calories) { _, _ in confirm = false }
    }

    @ViewBuilder private func trendRows(_ trend: EnergyTrend, estimate: GoalEstimate) -> some View {
        let change = trend.lossPerWeek
        let direction = abs(change) < 0.005 ? "基本持平" :
            (change > 0 ? "每周减 " : "每周增 ") + abs(change).mealNumber(2) + " 千克"
        LabeledContent("近 \(trend.weeks) 周体重趋势", value: direction)
        LabeledContent("完整日平均摄入", value: "\(trend.meanIntake.mealNumber()) 千卡")
        LabeledContent("校准后维持热量", value: "约 \(estimate.maintenance.mealNumber()) 千卡")
        WeeklyDeficitView(estimate: estimate, limits: profile.customDeficitLimits)
        DisclosureGroup("查看校准依据") {
            let formulaShare = 1 - trend.influence - estimate.healthInfluence
            LabeledContent("公式估算", value: "\((formulaShare * 100).mealNumber(1))%")
            LabeledContent("Apple 健康", value: "\((estimate.healthInfluence * 100).mealNumber(1))%")
            LabeledContent("饮食与体重", value: "\((trend.influence * 100).mealNumber(1))%")
            if estimate.healthInfluence > 0 {
                Text("饮食与体重记录越多，占比越高。其余部分由公式和 Apple 健康平分，运动消耗只计一次。")
            } else if let energy = report.healthEnergy, energy.hasCoverage {
                Text("Apple 健康估算与公式相差超过 30%，本次未采用。请检查记录是否完整。")
            } else {
                Text("前 14 天中，每 7 天至少有 5 天同时记录静息和活动能量，Apple 健康估算才参与校准。")
            }
            Text("使用 \(trend.weighIns) 个称重日和首末称重之间的 \(trend.intakeDays) 个完整饮食日。按趋势每减重 1 千克约 7700 千卡粗估，增重时反向计算。")
            Text("水分波动、漏记和设备佩戴时间会影响结果，建议按周复核。")
        }.font(.footnote)
    }

    private var unavailableReason: String {
        guard Int(profile.age) != nil, Double(profile.height) != nil else {
            return "请在设置中补全年龄和身高，并核对活动水平。"
        }
        guard report.canCompareNutrition, min(report.current.weighIns, report.prior.weighIns) >= 3 else {
            return "近七天和此前七天各需至少 5 个完整饮食日和 3 个称重日。可在下方核对记录，并在「趋势 → 健康数据」检查体重读取。"
        }
        guard profile.usesWeeklyGoal else { return "请核对成人资料、体重和所选目标。" }
        if report.energyTrend == nil {
            return "请检查各周的称重间隔和异常读数。首末称重之间还需至少 5/7 的日期记完整，缺测和漏记不会按零计算。"
        }
        if let weight = report.current.weight, let target = profile.targetWeight, weight <= target {
            return "近七天均重已达到目标，暂停减重建议。可以在设置中改为维持体重。"
        }
        return "暂不建议调整。请核对体重波动、完整日摄入和个人资料。数据偏差过大、BMI 偏低或缺口空间不足时会暂停校准。"
    }

    private func needsCaution(_ estimate: GoalEstimate) -> Bool {
        estimate.exceedsDefault || profile.customDeficitLimits?.relaxesDefault == true
    }

    private func confirmation(for next: PersonalGoals, estimate: GoalEstimate) -> String {
        var message = profile.confirmed ? "蛋白质保持 \(next.protein.mealNumber(1)) 克。" :
            "蛋白质同时设为 \(next.protein.mealNumber(1)) 克。"
        if let custom = next.customMacros {
            let combined = custom.energy(protein: next.protein)
            message += "自定义碳水和脂肪克数不变，三项合计约 \(combined.mealNumber()) 千卡。"
        } else if let targets = next.macroTargets {
            message += "碳水更新为 \(targets.carbs.mealNumber(1)) 克，脂肪更新为 \(targets.fat.mealNumber(1)) 克。"
        }
        if profile.usesWeeklyGoal {
            message += "\n校准后的建议缺口为 \(estimate.deficitDescription)，折算约 \(estimate.weeklyEquivalent.mealNumber(2)) 千克／周。"
        }
        if needsCaution(estimate) { message += "\n" + DeficitLimits.caution }
        return message
    }
}
