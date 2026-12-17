import SwiftUI

extension DeficitLimits {
    var summary: String {
        let ratio = percent.map { "维持热量的 \($0)%" } ?? "不限占比"
        return "\(dailyKcal) 千卡／天 · \(ratio)"
    }

    static var caution: String {
        "缺口过大可能导致摄入不足，快速减重有健康风险。请核对目标，必要时咨询医生或营养师。"
    }
}

extension GoalEstimate {
    var deficitDescription: String {
        "\(deficit.mealNumber()) 千卡／天（\(deficitPercent.mealNumber(1))%）"
    }
}

/// Show the same post-limit values for the starting estimate and weekly review.
struct WeeklyDeficitView: View {
    let estimate: GoalEstimate
    let limits: DeficitLimits?

    var body: some View {
        LabeledContent("建议每日缺口", value: estimate.deficitDescription)
        LabeledContent("按缺口折算", value: "约 \(estimate.weeklyEquivalent.mealNumber(2)) 千克／周")
        if let reason = estimate.limitation {
            Text(reason + "，已缩小建议缺口。")
                .font(.footnote).foregroundStyle(.orange)
        }
        if estimate.exceedsDefault || limits?.relaxesDefault == true {
            Label {
                Text((estimate.exceedsDefault ? "建议缺口超过默认上限。" : "已放宽默认上限。") + DeficitLimits.caution)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }.font(.footnote)
        }
    }
}
