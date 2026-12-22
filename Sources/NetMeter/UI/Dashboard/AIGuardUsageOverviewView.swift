import SwiftUI

/// AI 护航主屏：「用量与额度」macOS 原生克制风格分析工作台（Apple HIG + Swift Charts + Linear 信息层级）
struct AIGuardUsageOverviewView: View {
    let appState: AppState
    @ObservedObject var guardSvc: AIGuardService
    @ObservedObject var usageSvc: AIUsageTelemetryService
    let onJumpToDiagnosis: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    // 主分析画布维度与交互状态（一屏聚焦，不再堆叠多张重复卡片）
    @State private var activeCanvasTab: AnalyticsCanvasTab = .tokens
    @State private var seriesGrouping: SeriesGrouping = .byModel
    @State private var selectedModelFilter: String? = nil
    @State private var toolActivityGrouping: ToolActivityGrouping = .byToolName
    @State private var codeMetric: CodeOutputMetric = .editedLines
    @State private var hoveredDayIdx: Int? = nil

    // 周期历史归因维度与选中的历史周期
    @State private var windowBreakdownDim: WindowBreakdownDimension = .byTool
    @State private var selected5hPeriodID: String? = nil
    @State private var selected7dPeriodID: String? = nil

    enum AnalyticsCanvasTab: String, CaseIterable, Identifiable {
        case tokens = "Token 用量"
        case cost = "估算费用"
        case messages = "请求消息"
        case tools = "工具与 MCP"
        case code = "代码产出"
        var id: String { rawValue }
    }

    enum SeriesGrouping: String, CaseIterable, Identifiable {
        case byModel = "按模型"
        case byTool = "按使用端"
        var id: String { rawValue }
    }

    enum ToolActivityGrouping: String, CaseIterable, Identifiable {
        case byToolName = "按工具"
        case byCategory = "按分类"
        var id: String { rawValue }
    }

    enum CodeOutputMetric: String, CaseIterable, Identifiable {
        case editedLines = "改动行数"
        case editEvents = "编辑次数"
        var id: String { rawValue }
    }

    enum WindowBreakdownDimension: String, CaseIterable, Identifiable {
        case byTool = "按使用端"
        case byModel = "按模型"
        case byProject = "按项目"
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

    private var lastUpdatedLabel: String {
        guard let t = snap.lastScannedAt ?? usageSvc.snapshot.lastScannedAt else { return "未扫描" }
        return "更新于 \(Fmt.monthDayHMFormatter.string(from: t))"
    }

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

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            // 全局唯一筛选与控制栏（Agent + 时间区间 + 刷新 + 总开关）
            globalToolbar

            if !usageSvc.isEnabled {
                disabledEmptyCard
            } else {
                // 1. 极简四联汇总条（单一卡片 + 细分割线，零光晕噪声）
                summaryMetricStrip

                // 2. 顶部紧凑实时活跃 AI 客户端状态条（首屏直达，不埋在最底）
                liveAIWorkspaceStrip

                if snap.hasAnyData {
                    // 3. 统一主分析画布（Apple Swift Charts 原生渲染，5 维度一键切换）
                    analyticsWorkbenchCard

                    // 4. 双栏「周期用量历史（5h / 7d）」（支持切换历史周期与归因占比）
                    windowHistoryCard

                    // 5. 明细排行（模型消耗占比 + 项目/会话排行）
                    HStack(alignment: .top, spacing: DS.Space.md) {
                        modelBreakdownCard
                        projectRankingCard
                    }
                } else if !usageSvc.isScanning {
                    noLogsDetectedCard
                }
            }
        }
        .onAppear {
            usageSvc.refreshIfNeeded()
        }
    }

    // MARK: - Global Single-Source Toolbar

    private var globalToolbar: some View {
        HStack(spacing: DS.Space.sm) {
            if usageSvc.isEnabled {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(AIUsageToolFilter.allCases) { filter in
                            agentPillButton(filter)
                        }
                    }
                    .padding(.vertical, 1)
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "chart.bar.doc.horizontal")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("本地 AI 用量统计已暂停")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                if usageSvc.isEnabled {
                    // 全页唯一时间区间切换器（不再在每张卡片重复出现）
                    HStack(spacing: 2) {
                        ForEach(AIUsageRangeDays.allCases) { r in
                            let sel = usageSvc.selectedRange == r
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    usageSvc.selectedRange = r
                                    hoveredDayIdx = nil
                                }
                            } label: {
                                Text(r.shortLabel)
                                    .font(.system(size: 10.5, weight: sel ? .semibold : .regular))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        sel ? (colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)) : Color.clear,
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

                    Button {
                        usageSvc.refreshNow(force: true)
                    } label: {
                        if usageSvc.isScanning {
                            ProgressView().controlSize(.mini).frame(width: 13, height: 13)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(5)
                    .background(DS.Colors.subtleFill(colorScheme), in: Circle())
                    .disabled(usageSvc.isScanning)
                    .dsPointingHand(!usageSvc.isScanning)
                    .dsTooltip("重新扫描本机近 30 天 AI 会话日志（\(lastUpdatedLabel)）", id: "aiguard_usage_refresh_tip")
                }

                DSInfoHint(
                    text: "纯本地只读解析 Antigravity、Claude Code、Codex CLI、Gemini CLI、Grok CLI 与 OpenCode 数值型 token、工具名与编辑行数，不保存任何对话正文或代码；费用按公开单价估算。",
                    id: "aiguard_usage_privacy_hint"
                )

                Toggle("", isOn: $usageSvc.isEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .dsTooltip("开关本地 AI 用量统计", id: "aiguard_usage_toggle_tip")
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

        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                usageSvc.selectedFilter = filter
                selectedModelFilter = nil
                selected5hPeriodID = nil
                selected7dPeriodID = nil
                hoveredDayIdx = nil
                if case .tool = filter {
                    if windowBreakdownDim == .byTool { windowBreakdownDim = .byModel }
                    if seriesGrouping == .byTool { seriesGrouping = .byModel }
                }
            }
        } label: {
            HStack(spacing: 5) {
                if case .tool(let k) = filter {
                    Circle()
                        .fill(hasData ? agentTint(k) : Color.secondary.opacity(0.28))
                        .frame(width: 6, height: 6)
                }
                Text(filter == .all ? "全部" : filter.displayName)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                isSelected
                    ? (colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08))
                    : Color.clear,
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    isSelected ? Color.primary.opacity(0.18) : DS.Colors.cardBorder(colorScheme).opacity(0.55),
                    lineWidth: 0.65
                )
            )
            .foregroundStyle(isSelected ? Color.primary : .secondary)
        }
        .buttonStyle(.plain)
        .dsPointingHand()
    }

    // MARK: - Section 1: Calm Unified 4-Column Summary Strip

    private var summaryMetricStrip: some View {
        DSCard(padding: 0) {
            HStack(spacing: 0) {
                // 1. 今日估算费用
                summaryCell(
                    label: "今日估算费用",
                    value: AIUsageTelemetryService.formatUSD(snap.todayCostUSD),
                    detailLeft: costDeltaText,
                    detailLeftColor: costDeltaColor,
                    detailRight: "\(usageSvc.selectedRange.rawValue)日 \(AIUsageTelemetryService.formatUSD(snap.rangeCostUSD))"
                )

                verticalHairline

                // 2. 今日 Token
                VStack(alignment: .leading, spacing: 6) {
                    Text("今日 Token")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(verbatim: AIUsageTelemetryService.formatTokensCompact(snap.todayTokens))
                        .font(.system(size: 23, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.22), value: snap.todayTokens)
                    tokenSplitMiniBar
                    HStack {
                        Text(verbatim: "\(snap.todayRequests) 次请求")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(verbatim: "\(usageSvc.selectedRange.rawValue)日 \(AIUsageTelemetryService.formatTokensCompact(snap.rangeTokens))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .frame(maxWidth: .infinity, alignment: .leading)

                verticalHairline

                // 3. Prompt 缓存命中率
                summaryCell(
                    label: "Prompt 缓存命中",
                    value: String(format: "%.1f%%", snap.cacheHitRate * 100),
                    valueColor: snap.cacheHitRate >= 0.5 ? DS.Colors.statusNormal : .primary,
                    detailLeft: snap.todayCacheSavedUSD >= 0.01
                        ? "今日省 \(AIUsageTelemetryService.formatUSD(snap.todayCacheSavedUSD))"
                        : "读取 \(AIUsageTelemetryService.formatTokensCompact(snap.todayCacheReadTokens))",
                    detailLeftColor: snap.todayCacheSavedUSD >= 0.01 ? DS.Colors.statusNormal : .secondary,
                    detailRight: nil
                )

                verticalHairline

                // 4. 当前 5h / 7d 活跃窗口
                activeWindowSummaryCell
            }
        }
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08))
            .frame(width: 1)
            .padding(.vertical, 12)
    }

    private func summaryCell(
        label: String,
        value: String,
        valueColor: Color = .primary,
        detailLeft: String,
        detailLeftColor: Color,
        detailRight: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.system(size: 23, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.22), value: value)
            Spacer(minLength: 2)
            HStack(spacing: 4) {
                Text(verbatim: detailLeft)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(detailLeftColor)
                    .lineLimit(1)
                if let right = detailRight {
                    Spacer(minLength: 4)
                    Text(verbatim: right)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var activeWindowSummaryCell: some View {
        let blk = snap.fiveHourBlock
        let w7 = snap.sevenDayWindow
        return VStack(alignment: .leading, spacing: 6) {
            if case .all = usageSvc.selectedFilter {
                let activeList = activeToolWindows
                HStack {
                    Text("各端 5h / 7d 重置")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(verbatim: activeList.isEmpty ? "空闲" : "\(activeList.count) 端活跃")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(activeList.isEmpty ? .secondary : DS.Colors.download)
                }

                if activeList.isEmpty {
                    Text("空闲")
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 2)
                    Text("各 Agent 按首次调用独立计时")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                } else {
                    ScrollView(.vertical, showsIndicators: activeList.count > 3) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(activeList, id: \.tool.id) { item in
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(agentTint(item.tool))
                                        .frame(width: 5.5, height: 5.5)
                                    Text(verbatim: item.tool.rawValue)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(verbatim: item.block5h.isActive ? "5h \(AIUsageTelemetryService.formatCountdown(item.block5h.remainingSeconds))" : "5h 闲")
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(item.block5h.isActive ? DS.Colors.download : Color.secondary.opacity(0.45))
                                    Text(verbatim: "· 7d \(item.block7d.isActive ? AIUsageTelemetryService.formatDaysCountdown(item.block7d.remainingSeconds) : "闲")")
                                        .font(.system(size: 10, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 54)
                }
            } else {
                HStack {
                    Text(verbatim: "\(usageSvc.selectedFilter.displayName) 重置")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                }

                if blk.isActive {
                    Text(verbatim: AIUsageTelemetryService.formatCountdown(blk.remainingSeconds))
                        .font(.system(size: 23, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                } else {
                    Text("空闲")
                        .font(.system(size: 23, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 2)

                HStack(spacing: 6) {
                    Text(verbatim: blk.isActive ? "5h 剩余" : "5h 无活跃")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text(verbatim: w7.isActive ? "7d 剩 \(AIUsageTelemetryService.formatDaysCountdown(w7.remainingSeconds))" : "7d 空闲")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var tokenSplitMiniBar: some View {
        let total = max(1, snap.todayInputTokens + snap.todayOutputTokens + snap.todayCacheReadTokens + snap.todayCacheWriteTokens)
        let cacheRatio = CGFloat(snap.todayCacheReadTokens) / CGFloat(total)
        let inRatio = CGFloat(snap.todayInputTokens + snap.todayCacheWriteTokens) / CGFloat(total)
        let outRatio = CGFloat(snap.todayOutputTokens) / CGFloat(total)

        return GeometryReader { geo in
            HStack(spacing: 1.5) {
                if cacheRatio > 0 {
                    Capsule().fill(DS.Colors.statusNormal.opacity(0.82))
                        .frame(width: max(3, geo.size.width * cacheRatio))
                }
                if inRatio > 0 {
                    Capsule().fill(DS.Colors.download.opacity(0.82))
                        .frame(width: max(3, geo.size.width * inRatio))
                }
                if outRatio > 0 {
                    Capsule().fill(DS.Colors.upload.opacity(0.82))
                        .frame(width: max(3, geo.size.width * outRatio))
                }
                if snap.todayTokens == 0 {
                    Capsule().fill(Color.primary.opacity(0.08))
                }
            }
        }
        .frame(height: 3)
    }

    private var costDeltaText: String {
        if snap.yesterdayCostUSD <= 0.0001 {
            return snap.todayCostUSD > 0 ? "昨日无记录" : "今日暂无"
        }
        let pct = ((snap.todayCostUSD - snap.yesterdayCostUSD) / snap.yesterdayCostUSD) * 100.0
        return pct >= 0 ? String(format: "较昨日 +%.0f%%", pct) : String(format: "较昨日 %.0f%%", pct)
    }

    private var costDeltaColor: Color {
        if snap.yesterdayCostUSD <= 0.0001 { return .secondary }
        return snap.todayCostUSD > snap.yesterdayCostUSD ? DS.Colors.upload : DS.Colors.statusNormal
    }

    // MARK: - Section 2: Unified Native Swift Charts Workbench

    private var analyticsWorkbenchCard: some View {
        DSCard(padding: DS.Space.md) {
            VStack(alignment: .leading, spacing: 14) {
                // 顶部：5 维度主切换栏 + 右侧仅显示当前维度相关的局部筛选
                HStack(alignment: .center, spacing: 10) {
                    HStack(spacing: 2) {
                        ForEach(AnalyticsCanvasTab.allCases) { tab in
                            let sel = activeCanvasTab == tab
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    activeCanvasTab = tab
                                    hoveredDayIdx = nil
                                }
                            } label: {
                                Text(tab.rawValue)
                                    .font(.system(size: 11.5, weight: sel ? .semibold : .regular))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        sel ? (colorScheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.08)) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    )
                                    .foregroundStyle(sel ? Color.primary : .secondary)
                            }
                            .buttonStyle(.plain)
                            .dsPointingHand()
                        }
                    }
                    .padding(2)
                    .background(DS.Colors.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    Spacer(minLength: 8)

                    canvasContextualControls
                }

                Divider().opacity(0.16)

                // 核心大数字 + 数据新鲜度/说明 + 原生 Swift Charts 主图
                switch activeCanvasTab {
                case .tokens:
                    usageMultiSeriesBody(metric: .tokens)
                case .cost:
                    usageMultiSeriesBody(metric: .cost)
                case .messages:
                    usageMultiSeriesBody(metric: .messages)
                case .tools:
                    toolActivityChartBody
                case .code:
                    codeOutputChartBody
                }
            }
        }
    }

    @ViewBuilder
    private var canvasContextualControls: some View {
        switch activeCanvasTab {
        case .tokens, .cost, .messages:
            HStack(spacing: 6) {
                if case .all = usageSvc.selectedFilter {
                    compactSegmentedPill(
                        options: SeriesGrouping.allCases,
                        selection: $seriesGrouping,
                        label: \.rawValue
                    )
                }

                if seriesGrouping == .byModel && snap.availableModels.count > 1 {
                    DSAuroraDropdownMenu(
                        items: [
                            DSAuroraMenuItem(
                                id: "__all__",
                                title: "所有模型",
                                isSelected: selectedModelFilter == nil
                            ) {
                                selectedModelFilter = nil
                            }
                        ] + snap.availableModels.map { m in
                            DSAuroraMenuItem(
                                id: m,
                                title: m,
                                isSelected: selectedModelFilter == m
                            ) {
                                selectedModelFilter = m
                            }
                        },
                        width: 196,
                        alignTrailing: true
                    ) { isOpen in
                        dropdownPillLabel(title: selectedModelFilter ?? "所有模型", isOpen: isOpen)
                    }
                }
            }

        case .tools:
            compactSegmentedPill(
                options: ToolActivityGrouping.allCases,
                selection: $toolActivityGrouping,
                label: \.rawValue
            )

        case .code:
            compactSegmentedPill(
                options: CodeOutputMetric.allCases,
                selection: $codeMetric,
                label: \.rawValue
            )
        }
    }

    private enum UsageSeriesMetric {
        case tokens, cost, messages
    }

    private func usageMultiSeriesBody(metric: UsageSeriesMetric) -> some View {
        let allSeriesForTotal: [AIUsageNamedSeries] = {
            if seriesGrouping == .byModel {
                if let mf = selectedModelFilter {
                    return snap.modelSeries.filter { $0.label == mf }
                }
                return snap.modelSeries
            } else {
                return snap.toolSeries
            }
        }()

        // 未筛选单模型时，图表最多绘前 6 条主曲线避免视觉拥挤，但汇总数严格按全量计算
        let baseSeries: [AIUsageNamedSeries] = {
            if seriesGrouping == .byModel && selectedModelFilter == nil {
                return Array(allSeriesForTotal.prefix(6))
            }
            return allSeriesForTotal
        }()

        let xLabels = snap.dailySeries.map(\.shortLabel)
        let chartSeries: [AIMultiLineChartSeries] = baseSeries.enumerated().map { idx, item in
            let color: Color = {
                if let tool = item.tool { return agentTint(tool) }
                return AIAnalyticsChartStyle.color(at: idx)
            }()
            let vals: [Double] = item.points.map { pt in
                switch metric {
                case .tokens: return Double(pt.tokens)
                case .cost: return pt.costUSD
                case .messages: return Double(pt.requests)
                }
            }
            let totalText: String = {
                switch metric {
                case .tokens: return AIUsageTelemetryService.formatTokensCompact(item.totalTokens)
                case .cost: return AIUsageTelemetryService.formatUSD(item.totalCostUSD)
                case .messages: return "\(item.totalRequests) 次"
                }
            }()
            return AIMultiLineChartSeries(
                id: item.id,
                label: item.label,
                color: color,
                values: vals,
                totalText: totalText
            )
        }

        let heroText: String = {
            let isHover = hoveredDayIdx != nil && hoveredDayIdx! >= 0 && hoveredDayIdx! < xLabels.count
            switch metric {
            case .tokens:
                let v = isHover
                    ? allSeriesForTotal.reduce(0) { $0 + (hoveredDayIdx! < $1.points.count ? $1.points[hoveredDayIdx!].tokens : 0) }
                    : allSeriesForTotal.reduce(0) { $0 + $1.totalTokens }
                return AIAnalyticsChartStyle.formatIntegerGrouped(v)
            case .cost:
                let v = isHover
                    ? allSeriesForTotal.reduce(0.0) { $0 + (hoveredDayIdx! < $1.points.count ? $1.points[hoveredDayIdx!].costUSD : 0) }
                    : allSeriesForTotal.reduce(0.0) { $0 + $1.totalCostUSD }
                return AIUsageTelemetryService.formatUSD(v)
            case .messages:
                let v = isHover
                    ? allSeriesForTotal.reduce(0) { $0 + (hoveredDayIdx! < $1.points.count ? $1.points[hoveredDayIdx!].requests : 0) }
                    : allSeriesForTotal.reduce(0) { $0 + $1.totalRequests }
                return AIAnalyticsChartStyle.formatIntegerGrouped(v)
            }
        }()

        let captionText: String = {
            let unit: String = {
                switch metric {
                case .tokens: return "Token 总数"
                case .cost: return "估算费用"
                case .messages: return "请求消息数"
                }
            }()
            if let hi = hoveredDayIdx, hi >= 0, hi < xLabels.count {
                return "\(xLabels[hi]) · \(unit)"
            }
            return "\(usageSvc.selectedRange.titlePrefix)\(unit)"
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: captionText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(verbatim: heroText)
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.20), value: heroText)
                }
                Spacer()
                Text(verbatim: lastUpdatedLabel)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            AIMultiSeriesLineChartView(
                series: chartSeries,
                xLabels: xLabels,
                yAxisFormatter: { val in
                    switch metric {
                    case .tokens: return AIAnalyticsChartStyle.formatTokenAxis(val)
                    case .cost: return AIAnalyticsChartStyle.formatUSDAxis(val)
                    case .messages: return AIAnalyticsChartStyle.formatIntegerAxis(val)
                    }
                },
                valueFormatter: { val in
                    switch metric {
                    case .tokens: return AIUsageTelemetryService.formatTokensCompact(Int(round(val)))
                    case .cost: return AIUsageTelemetryService.formatUSD(val)
                    case .messages: return "\(Int(round(val))) 次"
                    }
                },
                chartHeight: 196,
                hoveredIndex: $hoveredDayIdx
            )
        }
    }

    private var toolActivityChartBody: some View {
        let xLabels = snap.dailySeries.map(\.shortLabel)

        let chartSeries: [AIMultiLineChartSeries] = {
            if toolActivityGrouping == .byToolName {
                return snap.toolActivitySeries.enumerated().map { idx, item in
                    AIMultiLineChartSeries(
                        id: item.id,
                        label: item.label,
                        color: AIAnalyticsChartStyle.color(at: idx),
                        values: item.dailyCounts.map { Double($0) },
                        totalText: "\(item.totalCalls) 次"
                    )
                }
            } else {
                var catDaily: [AIUsageToolCategory: [Int]] = [:]
                for item in snap.toolActivitySeries {
                    var arr = catDaily[item.category] ?? Array(repeating: 0, count: xLabels.count)
                    for i in 0..<min(arr.count, item.dailyCounts.count) {
                        arr[i] += item.dailyCounts[i]
                    }
                    catDaily[item.category] = arr
                }
                return snap.toolCategoryBreakdown.prefix(6).enumerated().compactMap { idx, slice in
                    guard let arr = catDaily[slice.category] else { return nil }
                    return AIMultiLineChartSeries(
                        id: slice.category.id,
                        label: slice.category.rawValue,
                        color: AIAnalyticsChartStyle.color(at: idx),
                        values: arr.map { Double($0) },
                        totalText: "\(slice.totalCalls) 次"
                    )
                }
            }
        }()

        let heroCalls: Int = {
            if let hi = hoveredDayIdx, hi >= 0, hi < xLabels.count {
                return chartSeries.reduce(0) { $0 + (hi < $1.values.count ? Int(round($1.values[hi])) : 0) }
            }
            return snap.totalToolCalls
        }()

        let coverageText: String = {
            if snap.toolsWithActivityData.isEmpty {
                return "当前日志不含工具调用事件"
            }
            let names = snap.toolsWithActivityData.map(\.rawValue).joined(separator: " / ")
            return "覆盖：\(names) · \(lastUpdatedLabel)"
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    let caption = (hoveredDayIdx != nil && hoveredDayIdx! < xLabels.count)
                        ? "\(xLabels[hoveredDayIdx!]) · 工具与 MCP 调用"
                        : "\(usageSvc.selectedRange.titlePrefix)工具与 MCP 调用总数"
                    Text(verbatim: caption)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(verbatim: AIAnalyticsChartStyle.formatIntegerGrouped(heroCalls))
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.20), value: heroCalls)
                }
                Spacer()
                Text(verbatim: coverageText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            if snap.totalToolCalls > 0 {
                AIMultiSeriesLineChartView(
                    series: chartSeries,
                    xLabels: xLabels,
                    yAxisFormatter: { AIAnalyticsChartStyle.formatIntegerAxis($0) },
                    valueFormatter: { "\(Int(round($0))) 次" },
                    chartHeight: 196,
                    hoveredIndex: $hoveredDayIdx
                )
            } else {
                Text("选定区间内暂未解析到工具或 MCP 调用记录（仅读取工具名称，不读取任何参数正文）。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
            }
        }
    }

    private var codeOutputChartBody: some View {
        let series = snap.codeActivitySeries
        let labels = series.map(\.shortLabel)
        let useLines = (codeMetric == .editedLines && snap.totalEditedLines > 0)
        let values: [Double] = series.map { useLines ? Double($0.editedLines) : Double($0.editEvents) }
        let totalVal: Int = {
            if let hi = hoveredDayIdx, hi >= 0, hi < series.count {
                return useLines ? series[hi].editedLines : series[hi].editEvents
            }
            return useLines ? snap.totalEditedLines : snap.totalEditEvents
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    let unit = useLines ? "代码改动行数" : "文件编辑次数"
                    let caption = (hoveredDayIdx != nil && hoveredDayIdx! < labels.count)
                        ? "\(labels[hoveredDayIdx!]) · \(unit)"
                        : "\(usageSvc.selectedRange.titlePrefix)\(unit)"
                    Text(verbatim: caption)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(verbatim: AIAnalyticsChartStyle.formatIntegerGrouped(totalVal))
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.20), value: totalVal)
                }
                Spacer()
                if codeMetric == .editedLines && snap.totalEditedLines == 0 && snap.totalEditEvents > 0 {
                    Text("当前日志未记录行级 diff，已自动切换为编辑次数")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                } else {
                    Text("仅统计整数变更行数，不缓存代码正文")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
            .onAppear {
                if codeMetric == .editedLines && snap.totalEditedLines == 0 && snap.totalEditEvents > 0 {
                    codeMetric = .editEvents
                }
            }
            .onChange(of: snap.totalEditedLines) { _, newLines in
                if codeMetric == .editedLines && newLines == 0 && snap.totalEditEvents > 0 {
                    codeMetric = .editEvents
                }
            }

            if snap.totalEditEvents > 0 || snap.totalEditedLines > 0 {
                AICodeActivityBarChartView(
                    labels: labels,
                    values: values,
                    barColor: Color(red: 0.28, green: 0.62, blue: 0.98),
                    yAxisFormatter: { AIAnalyticsChartStyle.formatIntegerAxis($0) },
                    valueUnitSuffix: useLines ? " 行" : " 次",
                    chartHeight: 196,
                    hoveredIndex: $hoveredDayIdx
                )
            } else {
                Text("选定区间内暂无文件编辑或补丁写入记录。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
            }
        }
    }

    // MARK: - Section 3: Dual-Column Window Usage History (5h & 7d)

    private var windowHistoryCard: some View {
        let selected5h = snap.fiveHourHistory.first(where: { $0.id == selected5hPeriodID }) ?? snap.fiveHourHistory.first
        let selected7d = snap.sevenDayHistory.first(where: { $0.id == selected7dPeriodID }) ?? snap.sevenDayHistory.first

        return DSCard(padding: DS.Space.md) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("周期用量历史")
                            .font(.system(size: 13.5, weight: .semibold))
                        DSInfoHint(
                            text: "基于本机近 30 天会话时间戳按 5 小时与 7 天滚动切分周期；占比表示该周期内各维度在本地记录中的相对分布。",
                            id: "aiguard_window_history_hint"
                        )
                    }

                    Spacer()

                    compactSegmentedPill(
                        options: WindowBreakdownDimension.allCases,
                        selection: $windowBreakdownDim,
                        label: \.rawValue
                    )
                }

                Divider().opacity(0.16)

                HStack(alignment: .top, spacing: DS.Space.md) {
                    windowPeriodColumn(
                        title: "5 小时周期",
                        periods: snap.fiveHourHistory,
                        selected: selected5h,
                        accent: DS.Colors.download,
                        onSelect: { selected5hPeriodID = $0 }
                    )

                    Rectangle()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08))
                        .frame(width: 1)

                    windowPeriodColumn(
                        title: "每周周期（7 天）",
                        periods: snap.sevenDayHistory,
                        selected: selected7d,
                        accent: Color.purple,
                        onSelect: { selected7dPeriodID = $0 }
                    )
                }
            }
        }
    }

    private func windowPeriodColumn(
        title: String,
        periods: [AIUsageWindowPeriodHistory],
        selected: AIUsageWindowPeriodHistory?,
        accent: Color,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        let rows: [AIUsageWindowBreakdownRow] = {
            guard let p = selected else { return [] }
            switch windowBreakdownDim {
            case .byTool: return p.byTool
            case .byModel: return p.byModel
            case .byProject: return p.byProject
            }
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                if rows.count > 1 {
                    Text(verbatim: "· 共 \(rows.count) 项")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                if let p = selected {
                    Text(verbatim: "\(AIUsageTelemetryService.formatTokensCompact(p.totalTokens)) · \(AIUsageTelemetryService.formatUSD(p.totalCostUSD))")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
            }

            if let period = selected {
                DSAuroraDropdownMenu(
                    items: periods.map { item in
                        DSAuroraMenuItem(
                            id: item.id,
                            title: item.label + (item.isCurrent ? " · 当前" : ""),
                            subtitle: "\(AIUsageTelemetryService.formatTokensCompact(item.totalTokens)) · \(AIUsageTelemetryService.formatUSD(item.totalCostUSD)) · \(item.totalRequests) 次",
                            isSelected: item.id == period.id
                        ) {
                            withAnimation(.easeInOut(duration: 0.14)) {
                                onSelect(item.id)
                            }
                        }
                    },
                    width: 248,
                    alignTrailing: false
                ) { isOpen in
                    HStack(spacing: 6) {
                        Text(verbatim: period.label)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.primary)
                        if period.isCurrent {
                            Text("当前")
                                .font(.system(size: 9.5, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(accent.opacity(0.16), in: Capsule())
                                .foregroundStyle(accent)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(DS.Colors.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                // Linear / Raycast 风格内嵌占比条明细行（全量展示，超出 6 行可平滑滚动）
                let listHeight = min(210, max(28, CGFloat(rows.count) * 30))
                ScrollView(.vertical, showsIndicators: rows.count > 6) {
                    VStack(spacing: 4) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
                            let rowTint: Color = {
                                if let t = row.tool { return agentTint(t) }
                                return AIAnalyticsChartStyle.color(at: idx)
                            }()
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(rowTint.opacity(colorScheme == .dark ? 0.13 : 0.10))
                                        .frame(width: max(4, geo.size.width * CGFloat(min(1.0, max(0.0, row.shareRatio)))))

                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(rowTint)
                                            .frame(width: 6, height: 6)
                                        Text(verbatim: row.label)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        if windowBreakdownDim != .byTool, let t = row.tool {
                                            Text(verbatim: t.rawValue)
                                                .font(.system(size: 9, weight: .semibold))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(rowTint.opacity(0.16), in: Capsule())
                                                .foregroundStyle(rowTint)
                                                .fixedSize()
                                        }
                                        Spacer(minLength: 6)
                                        Text(verbatim: AIUsageTelemetryService.formatTokensCompact(row.tokens))
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .fixedSize()
                                        Text(verbatim: formatPercent(row.shareRatio))
                                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                            .monospacedDigit()
                                            .frame(width: 44, alignment: .trailing)
                                    }
                                    .padding(.horizontal, 8)
                                }
                            }
                            .frame(height: 26)
                        }
                    }
                    .padding(.trailing, rows.count > 6 ? 4 : 0)
                }
                .frame(height: listHeight)
            } else {
                Text("近 30 天暂无该周期记录")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: - Section 4: Model Breakdown & Project Ranking

    private var modelBreakdownCard: some View {
        DSCard(padding: DS.Space.md) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("模型消耗占比")
                        .font(.system(size: 13, weight: .semibold))
                    if snap.modelBreakdown.count > 1 {
                        Text(verbatim: "· \(snap.modelBreakdown.count) 项")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text(verbatim: usageSvc.selectedRange.titlePrefix)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }

                Divider().opacity(0.14)

                if snap.modelBreakdown.isEmpty {
                    Text("暂无模型记录")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView(.vertical, showsIndicators: snap.modelBreakdown.count > 6) {
                        VStack(spacing: 10) {
                            ForEach(Array(snap.modelBreakdown.enumerated()), id: \.element.id) { idx, item in
                                let barColor = AIAnalyticsChartStyle.color(at: idx)
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(barColor)
                                            .frame(width: 6, height: 6)
                                        Text(verbatim: item.displayName)
                                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                            .lineLimit(1)
                                        Text(verbatim: item.tool.rawValue)
                                            .font(.system(size: 9, weight: .semibold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(agentTint(item.tool).opacity(0.14), in: Capsule())
                                            .foregroundStyle(agentTint(item.tool))
                                            .fixedSize()
                                        Spacer(minLength: 4)
                                        Text(verbatim: AIUsageTelemetryService.formatUSD(item.costUSD))
                                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                            .monospacedDigit()
                                        Text(verbatim: "\(Int(round(item.shareRatio * 100)))%")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                            .frame(width: 32, alignment: .trailing)
                                    }

                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(Color.primary.opacity(0.06))
                                            Capsule()
                                                .fill(barColor.opacity(0.85))
                                                .frame(width: min(geo.size.width, max(4, geo.size.width * CGFloat(min(1.0, max(0.0, item.shareRatio))))))
                                        }
                                    }
                                    .frame(height: 3.5)
                                }
                            }
                        }
                        .padding(.trailing, snap.modelBreakdown.count > 6 ? 4 : 0)
                    }
                    .frame(height: min(260, max(44, CGFloat(snap.modelBreakdown.count) * 34)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var projectRankingCard: some View {
        DSCard(padding: DS.Space.md) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("项目与会话排行")
                        .font(.system(size: 13, weight: .semibold))
                    if snap.projectBreakdown.count > 1 {
                        Text(verbatim: "· \(snap.projectBreakdown.count) 项")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text(verbatim: usageSvc.selectedRange.titlePrefix)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }

                Divider().opacity(0.14)

                if snap.projectBreakdown.isEmpty {
                    Text("暂无项目记录")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView(.vertical, showsIndicators: snap.projectBreakdown.count > 6) {
                        VStack(spacing: 6) {
                            ForEach(snap.projectBreakdown) { proj in
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(agentTint(proj.tool))
                                        .frame(width: 6, height: 6)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 5) {
                                            Text(verbatim: proj.projectAlias)
                                                .font(.system(size: 11.5, weight: .medium))
                                                .lineLimit(1)
                                            Text(verbatim: proj.tool.rawValue)
                                                .font(.system(size: 9, weight: .semibold))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(agentTint(proj.tool).opacity(0.14), in: Capsule())
                                                .foregroundStyle(agentTint(proj.tool))
                                                .fixedSize()
                                        }
                                        Text(verbatim: "\(proj.primaryModel) · \(proj.requestCount) 次")
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    VStack(alignment: .trailing, spacing: 1.5) {
                                        Text(verbatim: AIUsageTelemetryService.formatUSD(proj.costUSD))
                                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                            .monospacedDigit()
                                        Text(verbatim: AIUsageTelemetryService.formatTokensCompact(proj.totalTokens))
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, 3)
                            }
                        }
                        .padding(.trailing, snap.projectBreakdown.count > 6 ? 4 : 0)
                    }
                    .frame(height: min(260, max(44, CGFloat(snap.projectBreakdown.count) * 42)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - Section 2: Compact Live AI Clients Strip (Visible Above the Fold)

    private var liveAIWorkspaceStrip: some View {
        DSCard(padding: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(guardSvc.watchedProcesses.isEmpty ? Color.secondary.opacity(0.35) : DS.Colors.statusNormal)
                        .frame(width: 6.5, height: 6.5)
                    Text(verbatim: guardSvc.watchedProcesses.isEmpty
                         ? "当前无运行中的 AI 客户端"
                         : "运行中 (\(guardSvc.watchedProcesses.count))")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(guardSvc.watchedProcesses.isEmpty ? .secondary : .primary)
                        .fixedSize()
                }

                if !guardSvc.watchedProcesses.isEmpty {
                    Rectangle()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08))
                        .frame(width: 1, height: 16)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(guardSvc.watchedProcesses.prefix(8)) { proc in
                                let isRisk = !proc.isLocalInferenceProduct && (proc.hasSplitTelemetryLeak || !proc.relayHop.isSafeForOverseasAI)
                                let hasTraffic = proc.upRate >= 1 || proc.downRate >= 1
                                Button {
                                    onJumpToDiagnosis()
                                } label: {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(isRisk ? DS.Colors.statusAnomaly : (proc.relayHop == .standby ? Color.secondary.opacity(0.45) : DS.Colors.statusNormal))
                                            .frame(width: 5.5, height: 5.5)
                                        Text(verbatim: proc.displayName)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(verbatim: proc.relayHop.badgeText)
                                            .font(.system(size: 10))
                                            .foregroundStyle(isRisk ? DS.Colors.statusAnomaly : .secondary)
                                            .lineLimit(1)
                                        if hasTraffic {
                                            Text(verbatim: "↑\(Fmt.menuRate(proc.upRate)) ↓\(Fmt.menuRate(proc.downRate))")
                                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                                .monospacedDigit()
                                                .foregroundStyle(DS.Colors.download)
                                                .lineLimit(1)
                                        }
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4.5)
                                    .background(DS.Colors.subtleFill(colorScheme), in: Capsule())
                                    .overlay(
                                        Capsule().strokeBorder(
                                            isRisk ? DS.Colors.statusAnomaly.opacity(0.42) : DS.Colors.cardBorder(colorScheme).opacity(0.55),
                                            lineWidth: 0.7
                                        )
                                    )
                                }
                                .buttonStyle(.plain)
                                .dsPointingHand()
                                .dsTooltip("\(proc.displayName) · \(proc.relayHop.technicalDetail)\n点击查看出口与诊断详情", id: "live_ai_proc_\(proc.id)")
                            }
                        }
                    }
                } else {
                    Spacer()
                }

                Button("出口与诊断 →") {
                    onJumpToDiagnosis()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DS.Colors.download)
                .fixedSize()
                .dsPointingHand()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
    }

    // MARK: - Shared Controls & Formatting

    private func compactSegmentedPill<T: Identifiable & Equatable>(
        options: [T],
        selection: Binding<T>,
        label: KeyPath<T, String>
    ) -> some View {
        HStack(spacing: 2) {
            ForEach(options) { opt in
                let sel = selection.wrappedValue == opt
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        selection.wrappedValue = opt
                    }
                } label: {
                    Text(opt[keyPath: label])
                        .font(.system(size: 10.5, weight: sel ? .semibold : .regular))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            sel ? (colorScheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.08)) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                        .foregroundStyle(sel ? Color.primary : .secondary)
                }
                .buttonStyle(.plain)
                .dsPointingHand()
            }
        }
        .padding(2)
        .background(DS.Colors.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func dropdownPillLabel(title: String, isOpen: Bool) -> some View {
        HStack(spacing: 5) {
            Text(verbatim: title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(.primary)
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isOpen ? 180 : 0))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(DS.Colors.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(DS.Colors.cardBorder(colorScheme).opacity(0.6), lineWidth: 0.6)
        )
    }

    private func formatPercent(_ ratio: Double) -> String {
        let pct = ratio * 100.0
        if pct > 0 && pct < 0.1 { return "<0.1%" }
        return String(format: "%.1f%%", pct)
    }

    // MARK: - Empty States

    private var disabledEmptyCard: some View {
        DSCard(padding: DS.Space.lg) {
            HStack(spacing: DS.Space.md) {
                Image(systemName: "eye.slash")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text("本地 AI 用量统计已关闭")
                        .font(.system(size: 13, weight: .semibold))
                    Text("开启右上角开关即可离线只读解析本机 Antigravity / Claude Code / Codex / Grok CLI 会话日志。")
                        .font(.system(size: 11.5))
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
                return "未在 \(kind.localLogHintPath) 发现近 30 天内包含 Token 统计的会话记录。"
            }
        }()

        return DSCard(padding: DS.Space.lg) {
            HStack(spacing: DS.Space.md) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "近 30 天未发现「\(targetName)」本地用量记录")
                        .font(.system(size: 13, weight: .semibold))
                    Text(verbatim: pathHint)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }
}
