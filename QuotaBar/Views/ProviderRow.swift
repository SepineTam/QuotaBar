import SwiftUI

struct ProviderRow: View {
    let provider: QuotaProvider
    let snapshot: QuotaSnapshot?
    let failure: UsageError?
    let isRefreshing: Bool
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color {
        switch provider {
        case .deepSeek: .blue
        case .kimiCode: .indigo
        case .miniMax: .orange
        }
    }

    private var brandIcon: String {
        switch provider {
        case .deepSeek: "BrandDeepSeek"
        case .kimiCode: "BrandKimi"
        case .miniMax: "BrandMiniMax"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 9) {
                    Image(brandIcon)
                        .renderingMode(.original)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 22, height: 22)
                        .accessibilityLabel(Text(provider.name))
                    headerSummary
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if failure != nil {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                            .accessibilityLabel("刷新失败")
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 12)
                        .accessibilityHidden(true)
                }
                .padding(10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? Text("已展开") : Text("已收起"))

            if expanded {
                details
                    .padding([.horizontal, .bottom], 10)
            }
        }
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var headerSummary: some View {
        if let usage = snapshot?.usage {
            switch provider {
            case .deepSeek:
                summaryText(usage.balances.map { amount($0.total, $0.currency) }.joined(separator: " · "))
            case .kimiCode, .miniMax:
                if usage.fiveHour == nil && usage.weekly == nil {
                    summaryText("暂无额度")
                } else if expanded {
                    Spacer(minLength: 0)
                } else {
                    VStack(spacing: 4) {
                        if let fiveHour = usage.fiveHour {
                            quotaBar("五小时限额", fiveHour)
                        }
                        if let weekly = usage.weekly {
                            quotaBar("周限额", weekly)
                        }
                    }
                    .controlSize(.small)
                }
            }
        } else if isRefreshing {
            summaryText("正在查询…")
        } else {
            summaryText(failure == nil ? "等待读取" : "查询失败")
        }
    }

    private func summaryText(_ text: String) -> some View {
        Text(text)
            .font(.callout.weight(.medium))
            .monospacedDigit()
            .lineLimit(2)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let snapshot {
                switch provider {
                case .deepSeek:
                    ForEach(Array(snapshot.usage.balances.enumerated()), id: \.offset) { _, balance in
                        balanceDetails(balance)
                    }
                    if snapshot.usage.balanceAvailable == false {
                        Text("当前余额不足以调用 API。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                case .kimiCode, .miniMax:
                    if let window = snapshot.usage.fiveHour {
                        windowDetails("五小时限额", window)
                    }
                    if let window = snapshot.usage.weekly {
                        windowDetails("周限额", window)
                    }
                }
            }
            if let failure {
                Text(failure.localizedDescription)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func balanceDetails(_ balance: AccountBalance) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("可用余额 · \(balance.currency)", value: amount(balance.total, balance.currency))
                .font(.callout.weight(.semibold))
            LabeledContent("充值余额", value: amount(balance.toppedUp, balance.currency))
            LabeledContent("赠送余额", value: amount(balance.granted, balance.currency))
        }
        .font(.caption)
        .monospacedDigit()
    }

    private func windowDetails(_ title: String, _ window: QuotaWindow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title, value: window.remainingRatio.formatted(.percent.precision(.fractionLength(0))))
                .font(.callout)
                .monospacedDigit()
            quotaBar(title, window)
            if let reset = window.resetAt {
                Text("重置于 \(reset.formatted(Date.VerbatimFormatStyle.quotaTimestamp))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    private func quotaBar(_ title: String, _ window: QuotaWindow) -> some View {
        ProgressView(value: window.remainingRatio)
            .progressViewStyle(.linear)
            .tint(tint)
            .accessibilityLabel(title)
    }

    private func amount(_ value: Decimal, _ currency: String) -> String {
        value.formatted(.currency(code: currency))
    }
}
