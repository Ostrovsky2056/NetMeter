import SwiftUI

/// AI 护航主屏：「用量与额度」Floating Aurora Liquid Glass Bento 仪表盘
struct AIGuardUsageOverviewView: View {
    let appState: AppState
    @ObservedObject var guardSvc: AIGuardService
    @ObservedObject var usageSvc: AIUsageTelemetryService
    let onJumpToDiagnosis: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var chartMetric: ChartMetricKind = .costUSD
    @State private var hoveredDayId: String? = nil

    enum ChartMetricKind: String, CaseIterable, Identifiable {
        case costUSD = "估算费用"
        case tokens = "Token 量"
        var id: String { rawValue }
    }

    init(
        appState: AppState,
        guardSvc: AIGuardService,
        onJumpToDiagnosis: @escaping () -> Void
    ) {
        self.appState = appState
        self.guardSvc = guardSvc
        self._usageSvc = ObservedObject(wrappedValue: guardSvc.usageTelemetry)
        self.onJumpToDiagnosis = onJumpToDiagnosis
    }

    private var snap: AIUsageTelemetrySnapshot { usageSvc.activeSnapshot }

    private var activeToolWindows: [(tool: AIUsageToolKind, block5h: AIUsageFiveHourBlock, block7d: AIUsageSevenDayWindow)] {
        AIUsageToolKind.allCases.compactMap { kind in
            guard let s = usageSvc.perToolSnapshots[kind], s.fiveHourBlock.isActive || s.sevenDayWindow.isActive else { return nil }
            return (kind, s.fiveHourBlock, s.sevenDayWindow)
        }
        .sorted(by: { lhs, rhs in
            if lhs.block5h.isActive != rhs.block5h.isActive { return lhs.block5h.isActive }
            return lhs.block5h.remainingSeconds < rhs.block5h.remainingSeconds
        })
    }

    private func agentTint(_ tool: AIUsageToolKind) -> Color {
        switch tool {
        case .antigravity: return DS.Colors.download
        case .codex: return DS.Colors.statusNormal
        case .claudeCode: return DS.Colors.upload
        case .grok: return Color.purple
        case .openCode: return Color.cyan
        }
    }

    private func agentBadgePill(_ tool: AIUsageToolKind) -> some View {
        let tint = agentTint(tool)
        return HStack(spacing: 3) {
            Image(systemName: tool.iconName)
                .font(.system(size: 8.5, weight: .bold))
            Text(verbatim: tool.rawValue)
                .font(.system(size: 9, weight: .bold))
                .lineLimit(1)
        }
        .padding(.horizontal, 5.5)
        .padding(.vertical, 1.5)
        .background(tint.opacity(0.16), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 0.6))
        .foregroundStyle(tint)
        .fixedSize()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            unifiedAgentControlBar

            if !usageSvc.isEnabled {
                disabledEmptyCard
            } else {
                // Row 1: 4 列高密度极光 KPI Bento
                kpiBentoGrid

                if snap.hasAnyData {
                    // Row 2: 精致细柱极光趋势图（无笨重灰块 + 悬停明细）
                    sevenDayChartCard

                    // Row 3: 模型消耗占比 + 项目/会话费用排行（视觉等高双列）
                    HStack(alignment: .top, spacing: DS.Space.md) {
                        modelBreakdownCard
                        projectRankingCard
                    }
                } else if !usageSvc.isScanning {
                    noLogsDetectedCard
                }

                // Row 4: 紧凑型活跃 AI 客户端速览
                liveAIWorkspaceRibbon
            }
        }
        .onAppear {
            usageSvc.refreshIfNeeded()
        }
    }

    // MARK: - Unified Single-Row Control & Agent Switcher Bar

    private var unifiedAgentControlBar: some View {
        HStack(spacing: DS.Space.sm) {
            if usageSvc.isEnabled {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(AIUsageToolFilter.allCases) { filter in
                            agentPillButton(filter)
                        }
                    }
                    .padding(.vertical, 1)
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "chart.bar.doc.horizontal.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("本地 AI 用量统计已暂停")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                let scanHint: String = {
                    let base = "纯本地只读解析 Antigravity、Claude Code、Codex CLI、Gemini CLI、Grok CLI 与 OpenCode 数值型 token 字段，不读取对话正文、代码或密钥；费用按官方公开单价估算。"
                    if let t = usageSvc.snapshot.lastScannedAt {
                        return "\(base)\n最近扫描：\(Fmt.timeHMSFormatter.string(from: t)) · 共 \(usageSvc.snapshot.scannedFileCount) 个近 30 天会话文件。"
                    }
                    return base
                }()
                DSInfoHint(text: scanHint, id: "aiguard_usage_privacy_hint")

                if usageSvc.isEnabled {
                    Button {
                        usageSvc.refreshNow(force: true)
                    } label: {
                        if usageSvc.isScanning {
                            ProgressView().controlSize(.mini)
                                .frame(width: 14, height: 14)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(usageSvc.isScanning)
                    .dsPointingHand(!usageSvc.isScanning)
                    .dsTooltip("重新扫描本机近 30 天 AI 会话日志", id: "aiguard_usage_refresh_tip")
                }

                Toggle("", isOn: $usageSvc.isEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .dsTooltip("开关本地 AI 用量与费用估算", id: "aiguard_usage_toggle_tip")
            }
            .fixedSize()
        }
    }

    private func agentPillButton(_ filter: AIUsageToolFilter) -> some View {
        let isSelected = usageSvc.selectedFilter == filter
        let hasData: Bool = {
            switch filter {
            case .all: return usageSvc.snapshot.hasAnyData
            case .tool(let k): return usageSvc.perToolSnapshots[k]?.hasAnyData == true
            }
        }()
        let todayCost: Double = {
            switch filter {
            case .all: return usageSvc.snapshot.todayCostUSD
            case .tool(let k): return usageSvc.perToolSnapshots[k]?.todayCostUSD ?? 0
            }
        }()

        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                usageSvc.selectedFilter = filter
                hoveredDayId = nil
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: filter.iconName)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(filter.displayName)
                    .font(.system(size: 11.5, weight: isSelected ? .bold : .medium))
                    .lineLimit(1)
                if case .tool = filter {
                    Circle()
                        .fill(hasData ? DS.Colors.statusNormal : Color.secondary.opacity(0.28))
                        .frame(width: 5, height: 5)
                }
                if todayCost > 0.004 {
                    Text(verbatim: AIUsageTelemetryService.formatUSD(todayCost))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? DS.Colors.download : .secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                isSelected
                    ? (colorScheme == .dark ? Color.white.opacity(0.11) : DS.Colors.download.opacity(0.14))
                    : Color.clear,
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    isSelected ? DS.Colors.download.opacity(0.50) : DS.Colors.cardBorder(colorScheme).opacity(0.75),
                    lineWidth: isSelected ? 0.9 : 0.65
                )
            )
            .foregroundStyle(isSelected ? Color.primary : .secondary)
        }
        .buttonStyle(.plain)
        .dsPointingHand()
    }

    // MARK: - Row 1: 4-Column Aurora KPI Bento Cards

    private var kpiBentoGrid: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: DS.Space.sm), count: 4),
            spacing: DS.Space.sm
        ) {
            // Card 1: 今日估算费用
            auroraKPICard(accent: DS.Colors.upload) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("今日估算费用")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "dollarsign.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(DS.Colors.upload)
                    }

                    Text(verbatim: AIUsageTelemetryService.formatUSD(snap.todayCostUSD))
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)

                    Spacer(minLength: 2)

                    HStack(spacing: 5) {
                        Text(verbatim: costDeltaText)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(costDeltaColor)
                        Spacer()
                        Text(verbatim: "\(usageSvc.selectedRange.rawValue)日 \(AIUsageTelemetryService.formatUSD(snap.rangeCostUSD))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // Card 2: 今日 Token 消耗 + 三色占比条
            auroraKPICard(accent: DS.Colors.download) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("今日 Token 消耗")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "cpu.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(DS.Colors.download)
                    }

                    Text(verbatim: AIUsageTelemetryService.formatTokensCompact(snap.todayTokens))
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)

                    // 超细三色输入/输出/缓存比例条
                    tokenSplitMiniBar

                    HStack(spacing: 5) {
                        Text(verbatim: "\(snap.todayRequests) 次请求")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(verbatim: "\(usageSvc.selectedRange.rawValue)日 \(AIUsageTelemetryService.formatTokensCompact(snap.rangeTokens))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // Card 3: Prompt 缓存命中率 + 缓存省钱估算
            auroraKPICard(accent: DS.Colors.statusNormal) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("缓存命中率")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)

                        Text(verbatim: String(format: "%.1f%%", snap.cacheHitRate * 100))
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(DS.Colors.statusNormal)

                        Spacer(minLength: 2)

                        if snap.todayCacheSavedUSD >= 0.01 {
                            Text(verbatim: "今日省 \(AIUsageTelemetryService.formatUSD(snap.todayCacheSavedUSD))")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(DS.Colors.statusNormal.opacity(0.92))
                        } else {
                            Text(verbatim: "读取 \(AIUsageTelemetryService.formatTokensCompact(snap.todayCacheReadTokens))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer(minLength: 2)

                    ZStack {
                        Circle()
                            .stroke(Color.primary.opacity(0.08), lineWidth: 5.5)
                        Circle()
                            .trim(from: 0, to: CGFloat(min(1.0, max(0.0, snap.cacheHitRate))))
                            .stroke(
                                LinearGradient(
                                    colors: [DS.Colors.download, DS.Colors.statusNormal],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                style: StrokeStyle(lineWidth: 5.5, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(DS.Colors.statusNormal)
                    }
                    .frame(width: 46, height: 46)
                }
            }

            // Card 4: 5 小时窗口（全部 Agent 时分列展示各 Agent 独立倒计时，单 Agent 时展示专属进度条）
            fiveHourWindowKPICard
        }
    }

    private func auroraKPICard<Content: View>(accent: Color, @ViewBuilder content: () -> Content) -> some View {
        DSCard(padding: DS.Space.md) {
            ZStack(alignment: .topTrailing) {
                Circle()
                    .fill(accent.opacity(colorScheme == .dark ? 0.14 : 0.10))
                    .frame(width: 72, height: 72)
                    .blur(radius: 22)
                    .offset(x: 18, y: -22)
                    .allowsHitTesting(false)

                content()
                    .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
            }
        }
    }

    private var tokenSplitMiniBar: some View {
        let total = max(1, snap.todayInputTokens + snap.todayOutputTokens + snap.todayCacheReadTokens + snap.todayCacheWriteTokens)
        let cacheRatio = CGFloat(snap.todayCacheReadTokens) / CGFloat(total)
        let inRatio = CGFloat(snap.todayInputTokens + snap.todayCacheWriteTokens) / CGFloat(total)
        let outRatio = CGFloat(snap.todayOutputTokens) / CGFloat(total)

        return GeometryReader { geo in
            HStack(spacing: 1.5) {
                if cacheRatio > 0 {
                    Capsule().fill(DS.Colors.statusNormal.opacity(0.85))
                        .frame(width: max(3, geo.size.width * cacheRatio))
                }
                if inRatio > 0 {
                    Capsule().fill(DS.Colors.download.opacity(0.85))
                        .frame(width: max(3, geo.size.width * inRatio))
                }
                if outRatio > 0 {
                    Capsule().fill(DS.Colors.upload.opacity(0.85))
                        .frame(width: max(3, geo.size.width * outRatio))
                }
                if snap.todayTokens == 0 {
                    Capsule().fill(Color.primary.opacity(0.08))
                }
            }
        }
        .frame(height: 3.5)
    }

    private var fiveHourWindowKPICard: some View {
        let w7 = snap.sevenDayWindow
        return auroraKPICard(accent: DS.Colors.download) {
            if case .all = usageSvc.selectedFilter {
                // 全部 Agent 模式：分别展示各活跃 Agent 自己独立的 5h 倒计时 + 7d 滚动重置倒计时
                let activeList = activeToolWindows
                let totalBurn = activeList.reduce(0.0) { $0 + ($1.block5h.isActive ? $1.block5h.burnCostPerHourUSD : 0) }
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("各 Agent 5h / 7d 重置")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(verbatim: activeList.isEmpty ? "空闲" : "\(activeList.count) 个活跃")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(activeList.isEmpty ? .secondary : DS.Colors.download)
                    }

                    if activeList.isEmpty {
                        Text("当前无活跃周期")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                        Spacer(minLength: 2)
                        Text("各 Agent 独立计 5h 与 7d 滚动窗口")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    } else {
                        VStack(alignment: .leading, spacing: 3.5) {
                            ForEach(activeList.prefix(3), id: \.tool.id) { item in
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(agentTint(item.tool))
                                        .frame(width: 5, height: 5)
                                    Text(verbatim: item.tool.rawValue)
                                        .font(.system(size: 10, weight: .semibold))
                                        .lineLimit(1)
                                    Spacer(minLength: 2)
                                    Text(verbatim: item.block5h.isActive ? "5h \(AIUsageTelemetryService.formatCountdown(item.block5h.remainingSeconds))" : "5h 闲")
                                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(item.block5h.isActive ? DS.Colors.download : Color.secondary.opacity(0.45))
                                    Text(verbatim: "· 7d \(item.block7d.isActive ? AIUsageTelemetryService.formatDaysCountdown(item.block7d.remainingSeconds) : "闲")")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(Color.purple.opacity(0.9))
                                }
                            }
                        }
                        Spacer(minLength: 1)
                        HStack {
                            Text("按各端首条调用独立起算")
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                            Spacer()
                            Text(verbatim: "实时 \(AIUsageTelemetryService.formatUSD(totalBurn))/h")
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                // 单 Agent 模式：双轨同时展示该 Agent 专属 5 小时窗口 + 7 天滚动窗口
                let blk = snap.fiveHourBlock
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(verbatim: "5h / 7d 额度窗口")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: blk.isActive ? "timer" : "calendar.badge.clock")
                            .font(.system(size: 11.5))
                            .foregroundStyle(DS.Colors.download)
                    }

                    // 轨道 1：5 小时短期窗口
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("5h 窗口")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if blk.isActive {
                                Text(verbatim: "剩 \(AIUsageTelemetryService.formatCountdown(blk.remainingSeconds)) · \(AIUsageTelemetryService.formatUSD(blk.blockCostUSD))")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(DS.Colors.download)
                            } else {
                                Text("当前空闲")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [DS.Colors.download, DS.Colors.upload],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: blk.isActive ? max(6, geo.size.width * CGFloat(blk.elapsedProgress)) : 0)
                            }
                        }
                        .frame(height: 4.5)
                    }

                    // 轨道 2：7 天滚动周期（按该 Agent 自身记录独立计算）
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("7d 周期")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if w7.isActive {
                                Text(verbatim: "剩 \(AIUsageTelemetryService.formatDaysCountdown(w7.remainingSeconds)) · \(AIUsageTelemetryService.formatUSD(w7.weekCostUSD))")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.purple.opacity(0.92))
                            } else {
                                Text("当前空闲")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [Color.purple.opacity(0.85), DS.Colors.download],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: w7.isActive ? max(6, geo.size.width * CGFloat(w7.elapsedProgress)) : 0)
                            }
                        }
                        .frame(height: 4.5)
                    }
                }
            }
        }
    }

    private var costDeltaText: String {
        if snap.yesterdayCostUSD <= 0.0001 {
            return snap.todayCostUSD > 0 ? "昨日无记录" : "今日暂无消耗"
        }
        let pct = ((snap.todayCostUSD - snap.yesterdayCostUSD) / snap.yesterdayCostUSD) * 100.0
        if pct >= 0 {
            return String(format: "较昨日 +%.0f%%", pct)
        }
        return String(format: "较昨日 %.0f%%", pct)
    }

    private var costDeltaColor: Color {
        if snap.yesterdayCostUSD <= 0.0001 { return .secondary }
        return snap.todayCostUSD > snap.yesterdayCostUSD ? DS.Colors.upload : DS.Colors.statusNormal
    }

    // MARK: - Row 2: Refined Multi-Range (7d / 14d / 30d) Aurora Trend Bar Chart

    private var sevenDayChartCard: some View {
        let series = snap.dailySeries
        let rangeDays = usageSvc.selectedRange.rawValue
        let values = series.map { chartMetric == .costUSD ? $0.costUSD : Double($0.totalTokens) }
        let maxVal = max(0.0001, values.max() ?? 1.0)
        let nonZeroSorted = values.filter { $0 > 0 }.sorted()
        let medianVal = nonZeroSorted.isEmpty ? maxVal : nonZeroSorted[nonZeroSorted.count / 2]
        let useSoftScale = (maxVal > medianVal * 4.0)
        let hoveredBucket = series.first(where: { $0.id == hoveredDayId })

        // 30 天模式下仅在峰值 Top 2、今日或悬停柱上方展示数值，避免 30 根柱子文字重叠
        let topPeakIDs: Set<String> = Set(
            series
                .sorted { (chartMetric == .costUSD ? $0.costUSD : Double($0.totalTokens)) > (chartMetric == .costUSD ? $1.costUSD : Double($1.totalTokens)) }
                .prefix(2)
                .map(\.id)
        )
        let barSpacing: CGFloat = rangeDays >= 30 ? 4 : (rangeDays >= 14 ? 7 : 12)
        let barMaxWidth: CGFloat = rangeDays >= 30 ? 18 : (rangeDays >= 14 ? 28 : 38)
        let barCornerRadius: CGFloat = rangeDays >= 30 ? 4 : 6.5

        return DSCard(padding: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                HStack(spacing: 8) {
                    Image(systemName: "chart.bar.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(DS.Colors.download)
                    Text(verbatim: "\(usageSvc.selectedRange.titlePrefix)消耗趋势")
                        .font(DS.Typography.sectionTitle)

                    if let hb = hoveredBucket {
                        Text(verbatim: "\(hb.shortLabel) · \(AIUsageTelemetryService.formatUSD(hb.costUSD)) · \(AIUsageTelemetryService.formatTokensCompact(hb.totalTokens)) tokens · \(hb.requestCount) 次请求")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(DS.Colors.download)
                            .transition(.opacity)
                    } else {
                        Text(verbatim: "区间累计 \(AIUsageTelemetryService.formatUSD(snap.rangeCostUSD)) · \(AIUsageTelemetryService.formatTokensCompact(snap.rangeTokens))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    // 时间区间切换：7 天 / 14 天 / 30 天（联动全页趋势、模型占比与项目排行）
                    HStack(spacing: 2) {
                        ForEach(AIUsageRangeDays.allCases) { r in
                            let sel = usageSvc.selectedRange == r
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    usageSvc.selectedRange = r
                                    hoveredDayId = nil
                                }
                            } label: {
                                Text(r.shortLabel)
                                    .font(.system(size: 10.5, weight: sel ? .bold : .medium))
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 3.5)
                                    .background(
                                        sel ? (colorScheme == .dark ? Color.white.opacity(0.13) : DS.Colors.download.opacity(0.16)) : Color.clear,
                                        in: Capsule()
                                    )
                                    .foregroundStyle(sel ? Color.primary : .secondary)
                            }
                            .buttonStyle(.plain)
                            .dsPointingHand()
                        }
                    }
                    .padding(2)
                    .background(DS.Colors.subtleFill(colorScheme), in: Capsule())

                    HStack(spacing: 2) {
                        ForEach(ChartMetricKind.allCases) { kind in
                            let sel = chartMetric == kind
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    chartMetric = kind
                                }
                            } label: {
                                Text(kind.rawValue)
                                    .font(.system(size: 10.5, weight: sel ? .bold : .medium))
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 3.5)
                                    .background(
                                        sel ? DS.Colors.download.opacity(0.20) : Color.clear,
                                        in: Capsule()
                                    )
                                    .foregroundStyle(sel ? DS.Colors.download : .secondary)
                            }
                            .buttonStyle(.plain)
                            .dsPointingHand()
                        }
                    }
                    .padding(2)
                    .background(DS.Colors.subtleFill(colorScheme), in: Capsule())
                }

                ZStack(alignment: .bottom) {
                    VStack(spacing: 0) {
                        Divider().opacity(0.18)
                        Spacer()
                        Divider().opacity(0.14)
                        Spacer()
                        Divider().opacity(0.22)
                    }
                    .frame(height: 92)
                    .padding(.bottom, 18)

                    HStack(alignment: .bottom, spacing: barSpacing) {
                        ForEach(Array(series.enumerated()), id: \.element.id) { idx, bucket in
                            let val = chartMetric == .costUSD ? bucket.costUSD : Double(bucket.totalTokens)
                            let linear = min(1.0, max(0.0, val / maxVal))
                            let visualRatio = useSoftScale ? pow(linear, 0.58) : linear
                            let isToday = bucket.shortLabel == "今日"
                            let isHovered = hoveredDayId == bucket.id
                            let showTopValue: Bool = {
                                if val <= 0 { return rangeDays <= 14 }
                                if rangeDays <= 14 { return true }
                                return isHovered || isToday || topPeakIDs.contains(bucket.id)
                            }()
                            let showXAxisLabel: Bool = {
                                if rangeDays <= 14 { return true }
                                return isToday || idx == 0 || idx % 5 == 0
                            }()

                            VStack(spacing: 5) {
                                ZStack(alignment: .bottom) {
                                    Color.clear.frame(height: 110)

                                    VStack(spacing: 4) {
                                        if showTopValue {
                                            Text(verbatim: val > 0
                                                 ? (chartMetric == .costUSD
                                                    ? AIUsageTelemetryService.formatUSD(bucket.costUSD)
                                                    : AIUsageTelemetryService.formatTokensCompact(bucket.totalTokens))
                                                 : "—")
                                                .font(.system(size: rangeDays >= 14 ? 9 : 10, weight: isToday || isHovered ? .bold : .medium, design: .monospaced))
                                                .monospacedDigit()
                                                .foregroundStyle(val > 0 ? (isToday || isHovered ? DS.Colors.download : Color.primary.opacity(0.84)) : Color.secondary.opacity(0.35))
                                                .lineLimit(1)
                                                .fixedSize()
                                        }

                                        if val > 0 {
                                            RoundedRectangle(cornerRadius: barCornerRadius, style: .continuous)
                                                .fill(
                                                    LinearGradient(
                                                        colors: isToday
                                                            ? [DS.Colors.download, DS.Colors.download.opacity(0.45)]
                                                            : (isHovered
                                                               ? [DS.Colors.download.opacity(0.95), Color.purple.opacity(0.45)]
                                                               : [DS.Colors.download.opacity(0.76), DS.Colors.download.opacity(0.26)]),
                                                        startPoint: .top,
                                                        endPoint: .bottom
                                                    )
                                                )
                                                .frame(maxWidth: barMaxWidth, minHeight: 6, maxHeight: max(6, 88 * CGFloat(visualRatio)))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: barCornerRadius, style: .continuous)
                                                        .strokeBorder(
                                                            LinearGradient(
                                                                colors: [Color.white.opacity(isHovered || isToday ? 0.45 : 0.22), Color.clear],
                                                                startPoint: .top,
                                                                endPoint: .bottom
                                                            ),
                                                            lineWidth: 0.85
                                                        )
                                                )
                                                .shadow(color: isToday || isHovered ? DS.Colors.download.opacity(0.28) : .clear, radius: 6, y: 2)
                                        } else {
                                            Capsule()
                                                .fill(Color.primary.opacity(0.08))
                                                .frame(maxWidth: min(20, barMaxWidth), minHeight: 3, maxHeight: 3)
                                        }
                                    }
                                }

                                Text(verbatim: showXAxisLabel ? bucket.shortLabel : "")
                                    .font(.system(size: rangeDays >= 14 ? 9 : 10, weight: isToday || isHovered ? .bold : .regular))
                                    .foregroundStyle(isToday || isHovered ? DS.Colors.download : .secondary)
                                    .lineLimit(1)
                                    .frame(height: 12)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                            .onHover { hovering in
                                withAnimation(.easeInOut(duration: 0.12)) {
                                    hoveredDayId = hovering ? bucket.id : (hoveredDayId == bucket.id ? nil : hoveredDayId)
                                }
                            }
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    // MARK: - Row 3: Model Breakdown & Project / Session Ranking

    private var modelBreakdownCard: some View {
        DSCard(padding: DS.Space.md) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "cube.transparent.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colors.download)
                    Text(verbatim: "按模型消耗占比（\(usageSvc.selectedRange.titlePrefix)）")
                        .font(.system(size: 12.5, weight: .bold))
                    Spacer()
                }

                if snap.modelBreakdown.isEmpty {
                    Text(verbatim: "\(usageSvc.selectedRange.titlePrefix)暂无模型记录")
                        .font(DS.Typography.secondary)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(snap.modelBreakdown.prefix(5).enumerated()), id: \.element.id) { idx, item in
                        let barColor = modelTint(at: idx)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(barColor)
                                    .frame(width: 6, height: 6)
                                Text(verbatim: item.displayName)
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .lineLimit(1)
                                agentBadgePill(item.tool)
                                Spacer(minLength: 4)
                                Text(verbatim: AIUsageTelemetryService.formatUSD(item.costUSD))
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .monospacedDigit()
                                Text(verbatim: "\(Int(round(item.shareRatio * 100)))%")
                                    .font(.system(size: 10, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 30, alignment: .trailing)
                            }

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.07))
                                    Capsule()
                                        .fill(
                                            LinearGradient(
                                                colors: [barColor, barColor.opacity(0.65)],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                        .frame(width: max(5, geo.size.width * CGFloat(item.shareRatio)))
                                }
                            }
                            .frame(height: 4.5)

                            Text(verbatim: "\(AIUsageTelemetryService.formatTokensCompact(item.totalTokens)) tokens · \(item.requestCount) 次请求")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var projectRankingCard: some View {
        DSCard(padding: DS.Space.md) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colors.upload)
                    Text(verbatim: "按项目 / 会话排行（\(usageSvc.selectedRange.titlePrefix)）")
                        .font(.system(size: 12.5, weight: .bold))
                    Spacer()
                    Text("自动匹配会话标题")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }

                if snap.projectBreakdown.isEmpty {
                    Text(verbatim: "\(usageSvc.selectedRange.titlePrefix)暂无项目记录")
                        .font(DS.Typography.secondary)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(snap.projectBreakdown.prefix(5)) { proj in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    agentBadgePill(proj.tool)
                                    Text(verbatim: proj.projectAlias)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .lineLimit(1)
                                }
                                HStack(spacing: 5) {
                                    Text(verbatim: proj.primaryModel)
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Text("·").foregroundStyle(.tertiary)
                                    Text(verbatim: "\(proj.requestCount) 次 · \(Fmt.monthDayHMFormatter.string(from: proj.lastActiveAt))")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 6)
                            VStack(alignment: .trailing, spacing: 1.5) {
                                Text(verbatim: AIUsageTelemetryService.formatUSD(proj.costUSD))
                                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                    .monospacedDigit()
                                Text(verbatim: AIUsageTelemetryService.formatTokensCompact(proj.totalTokens))
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6.5)
                        .background(DS.Colors.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - Row 4: Compact Live AI Clients Ribbon

    private var liveAIWorkspaceRibbon: some View {
        DSCard(padding: DS.Space.sm) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colors.statusNormal)
                    Text(verbatim: "正在运行的 AI 客户端 (\(guardSvc.watchedProcesses.count))")
                        .font(.system(size: 11.5, weight: .bold))
                    Spacer()
                    Button("前往「出口与诊断」") {
                        onJumpToDiagnosis()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(DS.Colors.download)
                    .dsPointingHand()
                }
                .padding(.horizontal, 4)

                if guardSvc.watchedProcesses.isEmpty {
                    Text("当前未检测到活跃的 AI 客户端进程。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)], spacing: 7) {
                        ForEach(guardSvc.watchedProcesses.prefix(6)) { proc in
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(proc.relayHop.isSafeForOverseasAI ? DS.Colors.statusNormal : DS.Colors.statusAnomaly)
                                    .frame(width: 6, height: 6)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(verbatim: proc.displayName)
                                        .font(.system(size: 11, weight: .bold))
                                        .lineLimit(1)
                                    Text(verbatim: proc.relayHop.badgeText)
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                HStack(spacing: 6) {
                                    Text(verbatim: "↑\(Fmt.rate(proc.upRate))")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(DS.Colors.upload)
                                    Text(verbatim: "↓\(Fmt.rate(proc.downRate))")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(DS.Colors.download)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(DS.Colors.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                        }
                    }
                }
            }
            .padding(2)
        }
    }

    // MARK: - Empty States

    private var disabledEmptyCard: some View {
        DSCard(padding: DS.Space.lg) {
            HStack(spacing: DS.Space.md) {
                Image(systemName: "eye.slash.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text("本地 AI 用量统计已关闭")
                        .font(.system(size: 13, weight: .bold))
                    Text("开启右上角开关即可离线只读解析本机 Antigravity / Claude Code / Codex / Grok CLI 会话日志，查看每日估算费用、缓存省钱与 5 小时窗口重置倒计时。")
                        .font(DS.Typography.secondary)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }

    private var noLogsDetectedCard: some View {
        let targetName = usageSvc.selectedFilter.displayName
        let pathHint: String = {
            switch usageSvc.selectedFilter {
            case .all:
                return "支持自动只读扫描 Antigravity、Claude Code、Codex CLI、Gemini CLI、Grok CLI 与 OpenCode 近 30 天本地会话日志。"
            case .tool(let kind):
                return "未在 \(kind.localLogHintPath) 发现近 30 天内包含 Token 统计的会话记录（若超过 30 天未活跃则不计入近 30 天统计）。"
            }
        }()

        return DSCard(padding: DS.Space.lg) {
            HStack(spacing: DS.Space.md) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 20))
                    .foregroundStyle(DS.Colors.download)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "近 30 天未发现「\(targetName)」本地用量记录")
                        .font(.system(size: 13, weight: .bold))
                    Text(verbatim: pathHint)
                        .font(DS.Typography.secondary)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }

    private func modelTint(at index: Int) -> Color {
        switch index % 4 {
        case 0: return DS.Colors.download
        case 1: return DS.Colors.upload
        case 2: return DS.Colors.statusNormal
        default: return Color.purple.opacity(0.85)
        }
    }
}
