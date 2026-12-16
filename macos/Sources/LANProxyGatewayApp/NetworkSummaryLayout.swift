import SwiftUI

struct NetworkGlobalHealthSummary: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.networkPageActive) private var isActive
    @State private var current = NetworkGlobalHealth(stats: nil, proxyConfigured: false, isRunning: false)
    @State private var history: [NetworkGlobalHealth] = []
    private var proxyConfigured: Bool { (model.status?.proxy ?? model.stats?.proxy)?.isEmpty == false }
    private func refresh(_ stats: RuntimeStats?) {
        guard isActive else { return }
        let now = Date()
        let series = NetworkHealthTimeline(stats: stats, proxyConfigured: proxyConfigured,
                                           isRunning: model.isRunning, at: now)
        current = series.current
        history = series.history
    }
    var body: some View {
        let tint = current.hasFailure ? Theme.coral : (current.healthyCount == current.conditions.count ? Theme.lime : Theme.muted)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: current.hasFailure ? "exclamationmark.shield" : "shield").foregroundStyle(tint)
                Text("出口健康").font(.system(size: 12, weight: .medium))
                Spacer(minLength: 2)
                Text("5 分钟").font(.system(size: 10))
            }.foregroundStyle(Theme.muted)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(current.title)
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundStyle(current.hasFailure ? Theme.coral : Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                Text("\(current.healthyCount)/\(current.conditions.count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(tint.opacity(0.14))
                    .clipShape(Capsule())
            }
            HStack(spacing: 2.5) {
                ForEach(Array(history.enumerated()), id: \.offset) { _, sample in
                    RoundedRectangle(cornerRadius: 2.5).fill(color(sample)).frame(height: 16)
                        .help("近期探测与连接响应 · \(sample.title) · 正常 \(sample.healthyCount)/\(sample.conditions.count)")
                }
            }
        }.frame(minHeight: 82, alignment: .topLeading).help("汇总已配置的代理与直连出口，拒绝规则不计入。正常数来自各出口的独立探测或真实连接响应；直连探测百度，无记录显示待检测。时间条回看近 5 分钟的探测与连接响应，不把单个出口延迟当作全局延迟。")
            .onAppear { refresh(model.stats) }
            .onReceive(model.$snapshot.map(\.stats).dropFirst()) { refresh($0) }
            .onChange(of: model.isRunning) { _ in refresh(model.stats) }
            .onChange(of: proxyConfigured) { _ in refresh(model.stats) }
            .onChange(of: isActive) { active in
                if active { refresh(model.stats) }
            }
    }
    private func color(_ health: NetworkGlobalHealth) -> Color {
        if health.hasFailure { return health.healthyCount > 0 ? Theme.yellow : Theme.coral }
        if health.healthyCount == health.conditions.count { return Theme.lime }
        return Theme.border.opacity(0.5)
    }
}
