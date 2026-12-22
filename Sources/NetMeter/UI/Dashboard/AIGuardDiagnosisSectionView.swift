import AppKit
import SwiftUI

/// AI 护航第一批核心工作台：「为什么连不上」一键诊断 · 官方状态页 · 基线对比 · 恢复提醒 · 7 天脱敏时间线
struct AIGuardDiagnosisSectionView: View {
    let appState: AppState
    @ObservedObject var guardSvc: AIGuardService
    @ObservedObject var diagSvc: AIGuardDiagnosisService
    @Environment(\.colorScheme) private var colorScheme

    @State private var expandedMetricsEndpointIDs: Set<String> = []
    @State private var showTimelineExpanded: Bool = false
    @State private var showSummarySheet: Bool = false
    @State private var copiedSummaryToast: Bool = false

    init(appState: AppState, guardSvc: AIGuardService) {
        self.appState = appState
        self.guardSvc = guardSvc
        self._diagSvc = ObservedObject(wrappedValue: guardSvc.diagnosis)
    }

    private var currentLocationId: String {
        appState.activeLocation?.locationId ?? "default"
    }

    var body: some View {
        DSCard(padding: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                headerRow
                presetSelectorRow

                if diagSvc.selectedPreset == .custom {
                    customHostInputRow
                }

                if let watch = diagSvc.recoveryWatch {
                    recoveryWatchBanner(watch)
                }

                if let run = diagSvc.currentPresetRun {
                    diagnosisResultPanel(run)
                    baselineComparisonStrip(run)
                } else {
                    emptyDiagnosisPrompt
                }

                officialStatusStrip
                gatewayLatencyStrip
                timelineDrawer
            }
        }
        .sheet(isPresented: $showSummarySheet) {
            redactedSummaryPreviewSheet
        }
    }

    // MARK: - Header & Target Selector

    private var headerRow: some View {
        HStack(alignment: .center, spacing: DS.Space.sm) {
            Image(systemName: "waveform.badge.magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DS.Colors.download)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 6) {
                    Text("为什么连不上 · 一键诊断与恢复提醒")
                        .font(DS.Typography.sectionTitle)
                    DSInfoHint(
                        text: "针对所选 AI 服务执行无凭据轻量分层探测（DNS / TCP / TLS / HTTP 首字节），并行核验网页入口与 CLI 实际配置主机，支持对照官方状态页、保存正常基线与退避恢复提醒。",
                        id: "aiguard_diag_workbench_hint"
                    )
                }
                Text("仅使用无凭据网络层探测，不触发计费模型调用，不读取密钥或对话内容")
                    .font(DS.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                showSummarySheet = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: copiedSummaryToast ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(copiedSummaryToast ? "已复制" : "脱敏摘要")
                        .font(.system(size: 11.5, weight: .medium))
                }
            }
            .buttonStyle(.aurora)
            .controlSize(.small)
            .fixedSize()
            .dsPointingHand()
            .dsTooltip("预览并复制已移除完整 IP、SSID、MAC、本地目录与请求参数的诊断摘要", id: "aiguard_diag_copy_summary")

            Button {
                appState.runAIGuardDiagnosisNow(preset: diagSvc.selectedPreset)
            } label: {
                HStack(spacing: 4) {
                    if diagSvc.isDiagnosing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                    }
                    Text(diagSvc.isDiagnosing ? "诊断中…" : "立即诊断")
                        .font(.system(size: 11.5, weight: .bold))
                }
            }
            .dsAdaptiveGlassButton(prominent: true, tint: DS.Colors.download)
            .controlSize(.small)
            .disabled(diagSvc.isDiagnosing)
            .fixedSize()
            .dsPointingHand(!diagSvc.isDiagnosing)
        }
    }

    private var presetSelectorRow: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AIDiagnosisPreset.allCases) { preset in
                        let isSelected = diagSvc.selectedPreset == preset
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                diagSvc.selectedPreset = preset
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: preset.iconName)
                                    .font(.system(size: 10, weight: .semibold))
                                Text(preset.displayName)
                                    .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                isSelected ? DS.Colors.download.opacity(0.18) : DS.Colors.subtleFill(colorScheme),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isSelected ? DS.Colors.download.opacity(0.55) : DS.Colors.cardBorder(colorScheme),
                                    lineWidth: 0.85
                                )
                            )
                            .foregroundStyle(isSelected ? DS.Colors.download : .primary.opacity(0.85))
                        }
                        .buttonStyle(.plain)
                        .dsPointingHand()
                    }
                }
            }

            if let lastOK = diagSvc.lastSuccessByPreset[diagSvc.selectedPreset.rawValue] {
                Text(verbatim: "上次成功 \(Fmt.timeHMSFormatter.string(from: lastOK))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
    }

    private var customHostInputRow: some View {
        HStack(spacing: 8) {
            Text("兼容服务主机")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("例如 api.deepseek.com 或 https://gateway.example.com", text: $diagSvc.customServiceInput)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5, design: .monospaced))
                .frame(maxWidth: 340)
            Text("仅做无凭据 HTTP/TLS 探测，不发送 API Key")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(DS.Colors.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
    }

    // MARK: - Recovery Watch Banner

    private func recoveryWatchBanner(_ watch: AIRecoveryWatchState) -> some View {
        HStack(spacing: DS.Space.sm) {
            Image(systemName: watch.isPausedForSleep ? "moon.zzz.fill" : "bell.badge.waveform.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DS.Colors.download)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: "恢复提醒监听中：\(watch.displayName)")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(DS.Colors.download)
                    Text(verbatim: "连续成功 \(watch.consecutiveSuccesses)/2 · 已测 \(watch.attemptCount) 次")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Text(verbatim: "\(watch.lastOutcomeSummary)（退避 30s→1m→2m→5m，最长 30 分钟自动停止）")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button("停止提醒") {
                diagSvc.stopRecoveryWatch(reason: "用户手动停止恢复提醒")
            }
            .buttonStyle(.aurora)
            .controlSize(.mini)
            .fixedSize()
            .dsPointingHand()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(DS.Colors.download.opacity(0.10), in: RoundedRectangle(cornerRadius: DS.Radius.control + 1, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.control + 1, style: .continuous)
                .strokeBorder(DS.Colors.download.opacity(0.32), lineWidth: 0.9)
        )
    }

    // MARK: - Diagnosis Result Panel

    private var emptyDiagnosisPrompt: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text("选择上方目标并点击「立即诊断」，即可查看 DNS / TCP / TLS / HTTP 首字节分段耗时、CLI 与网页端并行对比，以及与上次正常基线的环境变化。")
                .font(DS.Typography.secondary)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(10)
        .background(DS.Colors.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: DS.Radius.control + 1, style: .continuous))
    }

    private func diagnosisResultPanel(_ run: AIDiagnosisRunSnapshot) -> some View {
        let isStaleNet = diagSvc.latestNetworkGeneration > run.networkGeneration
        return VStack(alignment: .leading, spacing: 8) {
            // 上下文事实条
            HStack(spacing: 8) {
                DSStatusBadge(level: run.overallLevel, customText: run.preset.displayName)
                if isStaleNet {
                    DSStatusBadge(level: .notice, customText: "网络已变更 · 建议复测")
                }
                Text(verbatim: "采样 \(Fmt.timeHMSFormatter.string(from: run.sampledAt))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text("·").foregroundStyle(.tertiary)
                Text(verbatim: "\(run.locationName) (\(run.physicalInterface))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text("·").foregroundStyle(.tertiary)
                Text(verbatim: run.proxyModeSummary)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                if let cliHost = run.configuredCLIHost {
                    Text("·").foregroundStyle(.tertiary)
                    Text(verbatim: "CLI 主机: \(cliHost)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(DS.Colors.statusNotice)
                }
                Spacer()
            }

            // 并行展示各端点结果（如网页端 vs CLI 实际配置主机互不覆盖）
            let cols = run.endpoints.count >= 2 ? 2 : 1
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: cols), spacing: 8) {
                ForEach(run.endpoints) { ep in
                    endpointReportCard(ep, preset: run.preset, networkGen: run.networkGeneration)
                }
            }
        }
    }

    private func endpointReportCard(_ ep: AIDiagnosisEndpointReport, preset: AIDiagnosisPreset, networkGen: UInt64) -> some View {
        let isExpanded = expandedMetricsEndpointIDs.contains(ep.id)
        let isWatchingThis = diagSvc.recoveryWatch?.targetId == ep.id

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: ep.label)
                        .font(.system(size: 11.5, weight: .bold))
                    Text(verbatim: ep.hostDisplay)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                DSStatusBadge(
                    level: ep.isSlowResponse ? .notice : ep.outcome.level,
                    customText: ep.headline
                )
            }

            Text(verbatim: ep.explanation)
                .font(.system(size: 11))
                .foregroundStyle(.primary.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)

            Text(verbatim: "建议：\(ep.nextStepHint)")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if isExpanded {
                            expandedMetricsEndpointIDs.remove(ep.id)
                        } else {
                            expandedMetricsEndpointIDs.insert(ep.id)
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                        Text(isExpanded ? "收起分段耗时" : "查看分段耗时")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(DS.Colors.download)
                }
                .buttonStyle(.plain)
                .dsPointingHand()

                Spacer()

                if !ep.outcome.isHealthyForRecovery && ep.outcome != .cancelled {
                    Button {
                        diagSvc.startRecoveryWatch(for: ep, preset: preset, networkGeneration: networkGen)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: isWatchingThis ? "bell.fill" : "bell.badge")
                                .font(.system(size: 10))
                            Text(isWatchingThis ? "监听中" : "恢复时提醒我")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                    }
                    .buttonStyle(.auroraProminent)
                    .tint(DS.Colors.download)
                    .controlSize(.mini)
                    .disabled(isWatchingThis)
                    .fixedSize()
                    .dsPointingHand(!isWatchingThis)
                }
            }

            if isExpanded {
                Divider().opacity(0.45)
                HStack(spacing: 10) {
                    stageMetricChip("DNS", ep.metrics.formattedStage(ep.metrics.dnsMs, isConnectionStage: true))
                    stageMetricChip("TCP", ep.metrics.formattedStage(ep.metrics.tcpMs, isConnectionStage: true))
                    stageMetricChip("TLS", ep.metrics.formattedStage(ep.metrics.tlsMs, isConnectionStage: true))
                    stageMetricChip("首字节", ep.metrics.formattedStage(ep.metrics.ttfbMs, isConnectionStage: false))
                    stageMetricChip(
                        ep.metrics.hasPrecisePhaseMetrics ? "总耗时" : "总耗时(缺分段)",
                        String(format: "%.0f ms", ep.metrics.totalMs)
                    )
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(DS.Colors.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: DS.Radius.control + 1, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.control + 1, style: .continuous)
                .strokeBorder(
                    ep.outcome.level == .anomaly ? DS.Colors.statusAnomaly.opacity(0.38) : DS.Colors.cardBorder(colorScheme),
                    lineWidth: 0.85
                )
        )
    }

    private func stageMetricChip(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
            Text(verbatim: value)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.primary.opacity(0.9))
        }
    }

    // MARK: - Baseline Diff Strip ("和上次正常时比")

    private func baselineComparisonStrip(_ run: AIDiagnosisRunSnapshot) -> some View {
        let existing = diagSvc.baseline(for: run.preset, locationId: run.locationId)
        let diffs = diagSvc.currentBaselineDiffs()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.left.arrow.right.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colors.download)

                if let existing {
                    Text(verbatim: "与上次正常基线对比（保存于 \(Fmt.monthDayHMFormatter.string(from: existing.savedAt))）")
                        .font(.system(size: 11, weight: .semibold))
                } else {
                    Text("尚未为当前目标与网络位置保存正常基线")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(existing == nil ? "保存为正常基线" : "更新基线") {
                    diagSvc.saveCurrentRunAsBaseline()
                }
                .buttonStyle(.aurora)
                .controlSize(.mini)
                .fixedSize()
                .dsPointingHand()

                if existing != nil {
                    Button("删除基线") {
                        diagSvc.deleteBaseline(preset: run.preset, locationId: run.locationId)
                    }
                    .buttonStyle(.aurora)
                    .controlSize(.mini)
                    .fixedSize()
                    .dsPointingHand()
                }
            }

            if existing != nil {
                if diffs.isEmpty {
                    Text("关键环境字段（网络位置、网卡、DNS、代理/TUN、服务主机、出口地区与耗时）与上次正常基线一致。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(diffs) { d in
                            HStack(spacing: 6) {
                                DSStatusBadge(level: d.level, customText: d.fieldLabel)
                                Text(verbatim: "\(d.previousValue)  →  \(d.currentValue)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.primary.opacity(0.9))
                                Spacer()
                            }
                        }
                        Text("注：仅列出客观环境变化，不将时间先后等同于故障因果。")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(DS.Colors.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: DS.Radius.control + 1, style: .continuous))
    }

    // MARK: - Official Statuspage Public JSON Strip

    private var officialStatusStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "globe.badge.chevron.backward")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Text("官方状态页（公共只读）")
                    .font(.system(size: 11, weight: .semibold))
                Text("· 官方全局正常不排除个别模型、地区或账户故障")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer()
                Button {
                    diagSvc.refreshOfficialStatuspagesIfNeeded(force: true)
                } label: {
                    HStack(spacing: 3) {
                        if diagSvc.isRefreshingStatuspage {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10))
                        }
                        Text("刷新状态页")
                            .font(.system(size: 10.5))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(DS.Colors.download)
                .disabled(diagSvc.isRefreshingStatuspage)
                .dsPointingHand(!diagSvc.isRefreshingStatuspage)
            }

            if diagSvc.officialStatuses.isEmpty {
                Text("尚未拉取官方状态页（Claude / OpenAI / Gemini / Grok / Cursor / Copilot / DeepSeek），点击「立即诊断」或「刷新状态页」获取。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(diagSvc.officialStatuses) { st in
                        let isLinkOnly = st.indicator == "link_only"
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(verbatim: st.providerName)
                                        .font(.system(size: 11, weight: .bold))
                                        .lineLimit(1)
                                    if isLinkOnly {
                                        Text("状态页直达")
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Color.primary.opacity(0.06), in: Capsule())
                                    } else {
                                        DSStatusBadge(level: st.level, customText: st.badgeText)
                                    }
                                    if st.isStaleCache {
                                        Text("缓存过期")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(DS.Colors.statusNotice)
                                    }
                                }
                                if isLinkOnly {
                                    Text("未提供开放 JSON，可点右侧打开官方页")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                } else if st.affectedComponents.isEmpty {
                                    Text(verbatim: "拉取于 \(Fmt.timeHMSFormatter.string(from: st.fetchedAt)) · 无公开组件故障")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                } else {
                                    let names = st.affectedComponents.prefix(2).map { "\($0.name)(\($0.statusDisplay))" }.joined(separator: "、")
                                    Text(verbatim: "受影响：\(names)")
                                        .font(.system(size: 10))
                                        .foregroundStyle(st.level.color)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            if let url = URL(string: st.pageURL) {
                                Link("原文", destination: url)
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DS.Colors.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                    }
                }
            }
        }
    }

    // MARK: - Mainstream AI Gateway Connectivity & TTFB Probe (Merged from Rules Tab)

    private var gatewayLatencyStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().opacity(0.45)

            HStack(spacing: 6) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DS.Colors.download)
                Text("本机接口连通与首包延迟（按需测试）")
                    .font(.system(size: 11, weight: .semibold))
                Text("· 无凭据探测本机经当前代理连接各大 AI 网关的首字节响应，返回 401/404 即代表链路正常")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer()
                Button {
                    guardSvc.runGatewayHealthProbe()
                } label: {
                    HStack(spacing: 4) {
                        if guardSvc.isProbingGateways { ProgressView().controlSize(.mini) }
                        Text(guardSvc.isProbingGateways ? "测试中…" : "测试连通与延迟")
                    }
                }
                .buttonStyle(.aurora)
                .controlSize(.mini)
                .disabled(guardSvc.isProbingGateways)
                .fixedSize()
                .dsPointingHand(!guardSvc.isProbingGateways)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(guardSvc.gatewayItems) { gw in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: gw.name)
                            .font(.system(size: 11, weight: .bold))
                            .lineLimit(1)
                        Text(verbatim: gw.providerTag)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        if gw.isChecking {
                            ProgressView().controlSize(.mini)
                        } else {
                            Text(verbatim: gw.statusLabel)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(gw.statusLabel == "尚未测试" ? .secondary : gw.level.color)
                                .lineLimit(1)
                        }
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading)
                    .background(DS.Colors.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: DS.Radius.control + 1, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.control + 1, style: .continuous)
                            .strokeBorder(gw.level == .anomaly && gw.statusLabel != "尚未测试" ? DS.Colors.statusAnomaly.opacity(0.4) : DS.Colors.cardBorder(colorScheme), lineWidth: 0.8)
                    )
                }
            }
        }
    }

    // MARK: - 7-Day Lightweight Sanitized Fault Timeline Drawer

    private var timelineDrawer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().opacity(0.45)

            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showTimelineExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: showTimelineExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(verbatim: "近 7 天故障与恢复时间线 (\(diagSvc.timelineEvents.count))")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                }
                .buttonStyle(.plain)
                .dsPointingHand()

                Spacer()

                Toggle("记录 7 天时间线", isOn: $diagSvc.timelineRecordingEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 10.5))

                if !diagSvc.timelineEvents.isEmpty {
                    Button("清空记录") {
                        diagSvc.clearTimeline()
                    }
                    .buttonStyle(.aurora)
                    .controlSize(.mini)
                    .fixedSize()
                    .dsPointingHand()
                }
            }

            if showTimelineExpanded {
                if diagSvc.timelineEvents.isEmpty {
                    Text("近 7 天暂无故障、切网或恢复记录。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(diagSvc.timelineEvents.prefix(15)) { ev in
                            HStack(alignment: .top, spacing: 7) {
                                Text(verbatim: Fmt.monthDayHMFormatter.string(from: ev.timestamp))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 112, alignment: .leading)
                                Image(systemName: ev.kind.iconName)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(ev.level.color)
                                    .frame(width: 14)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 5) {
                                        Text(verbatim: ev.targetLabel)
                                            .font(.system(size: 10.5, weight: .semibold))
                                        Text(verbatim: ev.title)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(ev.level.color)
                                    }
                                    Text(verbatim: ev.detail)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Redacted Summary Preview Sheet

    private var redactedSummaryPreviewSheet: some View {
        let summary = diagSvc.buildRedactedDiagnosticSummary()
        return VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("脱敏诊断摘要预览")
                        .font(.system(size: 14, weight: .bold))
                    Text("已默认移除完整 IP、SSID、MAC、本地用户目录、请求头与查询参数，可安全粘贴用于排查或提问。")
                        .font(DS.Typography.secondary)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") { showSummarySheet = false }
                    .buttonStyle(.aurora)
                    .controlSize(.small)
            }

            ScrollView {
                Text(verbatim: summary)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(minHeight: 240, maxHeight: 380)
            .background(DS.Colors.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: DS.Radius.control + 1, style: .continuous))

            HStack {
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(summary, forType: .string)
                    copiedSummaryToast = true
                    showSummarySheet = false
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copiedSummaryToast = false
                    }
                } label: {
                    Label("复制到剪贴板", systemImage: "doc.on.doc")
                }
                .buttonStyle(.auroraProminent)
                .controlSize(.regular)
            }
        }
        .padding(DS.Space.lg)
        .frame(width: 560)
    }
}
