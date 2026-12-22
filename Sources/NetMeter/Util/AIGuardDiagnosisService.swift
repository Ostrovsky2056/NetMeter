import AppKit
import Foundation
@preconcurrency import UserNotifications

// MARK: - AI Guard Batch 1: 一键诊断 · 官方状态页 · 基线对比 · 恢复提醒 · 7 天脱敏时间线

enum AIDiagnosisPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case claudeCode = "claude_code"
    case codexOpenAI = "codex_openai"
    case cursor = "cursor"
    case gemini = "gemini"
    case grok = "grok"
    case deepseek = "deepseek"
    case copilot = "copilot"
    case custom = "custom"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codexOpenAI: return "Codex / ChatGPT"
        case .cursor: return "Cursor"
        case .gemini: return "Antigravity"
        case .grok: return "Grok"
        case .deepseek: return "DeepSeek"
        case .copilot: return "Copilot"
        case .custom: return "自定义"
        }
    }

    var shortName: String {
        switch self {
        case .claudeCode: return "Claude"
        case .codexOpenAI: return "Codex"
        case .cursor: return "Cursor"
        case .gemini: return "Antigravity"
        case .grok: return "Grok"
        case .deepseek: return "DeepSeek"
        case .copilot: return "Copilot"
        case .custom: return "自定义"
        }
    }

    var iconName: String {
        switch self {
        case .claudeCode: return "terminal.fill"
        case .codexOpenAI: return "sparkles"
        case .cursor: return "cursorarrow.rays"
        case .gemini: return "diamond.fill"
        case .grok: return "bolt.circle.fill"
        case .deepseek: return "brain.head.profile"
        case .copilot: return "chevron.left.forwardslash.chevron.right"
        case .custom: return "server.rack"
        }
    }
}

enum AIDiagnosisOutcomeKind: String, Codable, Equatable, Sendable {
    case reachable
    case gatewayRespondedUnauth
    case rateLimitedOrQuota
    case regionOrAccessDenied
    case serverError
    case dnsFailed
    case tlsOrCertFailed
    case timeout
    case tcpConnectFailed
    case cancelled
    case invalidTarget

    var isHealthyForRecovery: Bool {
        switch self {
        case .reachable, .gatewayRespondedUnauth:
            return true
        default:
            return false
        }
    }

    var level: InsightLevel {
        switch self {
        case .reachable, .gatewayRespondedUnauth:
            return .normal
        case .rateLimitedOrQuota, .cancelled:
            return .notice
        case .regionOrAccessDenied, .serverError, .dnsFailed, .tlsOrCertFailed, .timeout, .tcpConnectFailed, .invalidTarget:
            return .anomaly
        }
    }
}

struct AIDiagnosisPhaseMetrics: Codable, Equatable, Sendable {
    var dnsMs: Double?
    var tcpMs: Double?
    var tlsMs: Double?
    var ttfbMs: Double?
    var totalMs: Double
    var isReusedConnection: Bool

    var hasPrecisePhaseMetrics: Bool {
        dnsMs != nil || tcpMs != nil || tlsMs != nil || ttfbMs != nil
    }

    func formattedStage(_ value: Double?, isConnectionStage: Bool) -> String {
        if let v = value, v.isFinite, v >= 0 {
            return String(format: "%.0f ms", v)
        }
        if isConnectionStage && isReusedConnection {
            return "已复用"
        }
        return "未测"
    }
}

struct AIDiagnosisEndpointReport: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let label: String           // 例如 "Claude 网页入口" / "CLI 实际配置主机"
    let hostDisplay: String     // 已脱敏主机（无凭据/查询参数）
    let probeURL: String        // 用于复测的规范 URL
    let usedAuthHeader: Bool    // 始终 false（无凭据轻量探测）
    let sampledAt: Date
    let networkGeneration: UInt64
    let outcome: AIDiagnosisOutcomeKind
    let httpStatus: Int
    let retryAfterSeconds: Int?
    let metrics: AIDiagnosisPhaseMetrics
    let headline: String
    let explanation: String
    let nextStepHint: String
    let isSlowResponse: Bool
}

struct AIDiagnosisRunSnapshot: Codable, Equatable, Sendable {
    let preset: AIDiagnosisPreset
    let sampledAt: Date
    let networkGeneration: UInt64
    let locationId: String
    let locationName: String
    let physicalInterface: String
    let dnsSummary: String
    let proxyModeSummary: String
    let tunActive: Bool
    let configuredCLIHost: String?
    let exitRegion: String
    let exitMaskedIP: String
    let endpoints: [AIDiagnosisEndpointReport]

    var overallLevel: InsightLevel {
        if endpoints.isEmpty { return .notice }
        if endpoints.contains(where: { $0.outcome.level == .anomaly }) { return .anomaly }
        if endpoints.contains(where: { $0.outcome.level == .notice || $0.isSlowResponse }) { return .notice }
        return .normal
    }

    var primaryFailingEndpoint: AIDiagnosisEndpointReport? {
        endpoints.first(where: { !$0.outcome.isHealthyForRecovery && $0.outcome != .cancelled })
    }

    var primaryRepresentativeEndpoint: AIDiagnosisEndpointReport? {
        endpoints.first(where: { !$0.outcome.isHealthyForRecovery }) ?? endpoints.first
    }
}

// MARK: - Official Statuspage Public JSON Models

struct OfficialStatusComponent: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let name: String
    let status: String

    var statusDisplay: String {
        switch status {
        case "operational": return "正常"
        case "degraded_performance": return "性能下降"
        case "partial_outage": return "部分中断"
        case "major_outage": return "重大中断"
        case "under_maintenance": return "维护中"
        default: return status
        }
    }
}

struct OfficialStatusSnapshot: Identifiable, Codable, Equatable, Sendable {
    let id: String              // "openai" / "claude"
    let providerName: String    // "OpenAI" / "Claude"
    let pageURL: String         // "https://status.openai.com/"
    let indicator: String       // "none" / "minor" / "major" / "critical" / "unknown"
    let descriptionText: String
    let affectedComponents: [OfficialStatusComponent]
    let pageUpdatedAt: String
    let fetchedAt: Date
    var isStaleCache: Bool = false

    var level: InsightLevel {
        switch indicator {
        case "none": return .normal
        case "minor", "maintenance": return .notice
        case "major", "critical": return .anomaly
        case "link_only": return .normal
        default: return .notice
        }
    }

    var badgeText: String {
        switch indicator {
        case "none": return "官方全局正常"
        case "minor": return "官方局部异常"
        case "major": return "官方较大故障"
        case "critical": return "官方严重中断"
        case "maintenance": return "官方维护中"
        case "link_only": return "仅支持页内直达"
        default: return "状态待刷新"
        }
    }
}

// MARK: - "和上次正常时比" Baseline Snapshot & Diff

struct AIGoodBaselineSnapshot: Identifiable, Codable, Equatable, Sendable {
    var id: String { "\(preset.rawValue)|\(locationId)" }
    let preset: AIDiagnosisPreset
    let locationId: String
    let locationName: String
    let savedAt: Date
    let physicalInterface: String
    let dnsSummary: String
    let proxyModeSummary: String
    let tunActive: Bool
    let configuredHost: String
    let exitRegion: String
    let exitMaskedIP: String
    let dnsMs: Double?
    let tlsMs: Double?
    let ttfbMs: Double?
    let totalMs: Double
}

struct AIBaselineDiffItem: Identifiable, Equatable, Sendable {
    let id: String
    let fieldLabel: String
    let previousValue: String
    let currentValue: String
    let level: InsightLevel
}

// MARK: - "恢复时提醒我" Backoff Recovery Watch

struct AIRecoveryWatchState: Equatable, Sendable {
    let targetId: String
    let preset: AIDiagnosisPreset
    let displayName: String
    let probeURL: String
    let startedAt: Date
    let expiresAt: Date
    let networkGeneration: UInt64
    var attemptCount: Int = 0
    var consecutiveSuccesses: Int = 0
    var nextRetryDate: Date
    var currentIntervalSeconds: Int
    var lastOutcomeSummary: String = "等待首次轻量复测…"
    var isPausedForSleep: Bool = false
}

// MARK: - 7-Day Lightweight Sanitized Fault Timeline

enum AITimelineEventKind: String, Codable, Equatable, Sendable {
    case networkChange
    case systemWake
    case diagnosisFailed
    case diagnosisRecovered
    case slowResponseAlert
    case slowResponseRecovered
    case recoveryWatchNotified
    case baselineSaved

    var iconName: String {
        switch self {
        case .networkChange: return "wifi"
        case .systemWake: return "sun.max.fill"
        case .diagnosisFailed: return "xmark.octagon.fill"
        case .diagnosisRecovered, .recoveryWatchNotified: return "checkmark.circle.fill"
        case .slowResponseAlert: return "tortoise.fill"
        case .slowResponseRecovered: return "bolt.fill"
        case .baselineSaved: return "bookmark.fill"
        }
    }
}

struct AIGuardTimelineEvent: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let kind: AITimelineEventKind
    let level: InsightLevel
    let targetLabel: String
    let title: String
    let detail: String
    let metrics: AIDiagnosisPhaseMetrics?
    let httpStatus: Int?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        kind: AITimelineEventKind,
        level: InsightLevel,
        targetLabel: String,
        title: String,
        detail: String,
        metrics: AIDiagnosisPhaseMetrics? = nil,
        httpStatus: Int? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.level = level
        self.targetLabel = targetLabel
        self.title = title
        self.detail = detail
        self.metrics = metrics
        self.httpStatus = httpStatus
    }
}

// MARK: - Main Diagnosis & Timeline Coordinator Service

@MainActor
final class AIGuardDiagnosisService: ObservableObject {
    static let backoffScheduleSeconds: [Int] = [30, 60, 120, 300]
    static let recoveryMaxDurationSeconds: TimeInterval = 30 * 60
    static let timelineRetentionSeconds: TimeInterval = 7 * 86_400
    static let maxTimelineEntries: Int = 200

    @Published var selectedPreset: AIDiagnosisPreset = .claudeCode
    @Published var customServiceInput: String {
        didSet {
            UserDefaults.standard.set(customServiceInput, forKey: "nm.aiguard.diag.customInput")
        }
    }
    @Published var isDiagnosing: Bool = false
    @Published var latestRun: AIDiagnosisRunSnapshot? = nil
    @Published var latestRunsByPreset: [AIDiagnosisPreset: AIDiagnosisRunSnapshot] = [:]
    @Published var latestNetworkGeneration: UInt64 = 0
    @Published var lastSuccessByPreset: [String: Date] = [:]

    var currentPresetRun: AIDiagnosisRunSnapshot? {
        latestRunsByPreset[selectedPreset]
    }

    @Published var officialStatuses: [OfficialStatusSnapshot] = []
    @Published var isRefreshingStatuspage: Bool = false

    @Published var baselines: [String: AIGoodBaselineSnapshot] = [:]
    @Published var recoveryWatch: AIRecoveryWatchState? = nil

    @Published var timelineEvents: [AIGuardTimelineEvent] = []
    @Published var timelineRecordingEnabled: Bool {
        didSet {
            UserDefaults.standard.set(timelineRecordingEnabled, forKey: "nm.aiguard.diag.timelineEnabled")
        }
    }
    @Published var slowThresholdMs: Double {
        didSet {
            UserDefaults.standard.set(slowThresholdMs, forKey: "nm.aiguard.diag.slowThresholdMs")
        }
    }

    private var diagnosisGeneration: UInt64 = 0
    private var activeDiagnosisTask: Task<Void, Never>? = nil
    private var activeStatuspageTask: Task<Void, Never>? = nil
    private var activeRecoveryTask: Task<Void, Never>? = nil

    // 慢响应迟滞状态：连续 3 次超阈值告警，连续 2 次恢复关闭
    private var consecutiveSlowCounts: [String: Int] = [:]
    private var consecutiveNormalCounts: [String: Int] = [:]
    private var activeSlowAlertTargets: Set<String> = []

    private let appSupportDir: URL

    init(customStorageDir: URL? = nil) {
        if let dir = customStorageDir {
            self.appSupportDir = dir
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.appSupportDir = base.appendingPathComponent("NetMeter", isDirectory: true)
        }
        self.customServiceInput = UserDefaults.standard.string(forKey: "nm.aiguard.diag.customInput") ?? ""
        self.timelineRecordingEnabled = (UserDefaults.standard.object(forKey: "nm.aiguard.diag.timelineEnabled") as? Bool) ?? true
        let savedSlow = UserDefaults.standard.double(forKey: "nm.aiguard.diag.slowThresholdMs")
        self.slowThresholdMs = savedSlow >= 300 ? savedSlow : 1500

        loadPersistedState()
    }

    // MARK: - Public Lifecycle Hooks (called by AIGuardService / AppState)

    func handleNetworkInvalidation(reason: String, newGeneration: UInt64) {
        latestNetworkGeneration = newGeneration
        diagnosisGeneration &+= 1
        activeDiagnosisTask?.cancel()
        activeDiagnosisTask = nil
        isDiagnosing = false
        consecutiveSlowCounts.removeAll()
        consecutiveNormalCounts.removeAll()
        activeSlowAlertTargets.removeAll()

        // 切换网络后旧恢复观察作废，防止跨网污染
        if let watch = recoveryWatch, watch.networkGeneration != newGeneration {
            stopRecoveryWatch(reason: "网络已变化，停止旧网络恢复监听")
        }

        appendTimelineEvent(AIGuardTimelineEvent(
            kind: .networkChange,
            level: .notice,
            targetLabel: "本机网络",
            title: "网络环境变化",
            detail: Self.sanitizeText(reason)
        ))
    }

    func handleSystemWillSleep() {
        if var watch = recoveryWatch {
            watch.isPausedForSleep = true
            watch.lastOutcomeSummary = "系统休眠期间已暂停复测"
            recoveryWatch = watch
            activeRecoveryTask?.cancel()
            activeRecoveryTask = nil
        }
    }

    func handleSystemDidWake() {
        appendTimelineEvent(AIGuardTimelineEvent(
            kind: .systemWake,
            level: .notice,
            targetLabel: "本机电源",
            title: "Mac 唤醒恢复",
            detail: "系统从休眠唤醒，休眠期间未计入故障时长"
        ))
        // 唤醒后如果存在恢复监听且未过期，直接停止旧网络监听并让用户按需重启，避免唤醒瞬间误报
        if let watch = recoveryWatch, watch.isPausedForSleep {
            stopRecoveryWatch(reason: "系统唤醒后已停止休眠前的恢复监听，请按需重新发起")
        }
    }

    // MARK: - 1. 「为什么连不上」一键诊断

    func runOneClickDiagnosis(
        preset: AIDiagnosisPreset? = nil,
        locationId: String,
        locationName: String,
        physicalInterface: String,
        dnsServers: [String],
        proxyModeSummary: String,
        tunActive: Bool,
        configuredCLIBaseURL: String?,
        exitRegion: String,
        exitMaskedIP: String,
        networkGeneration: UInt64,
        alsoRefreshStatuspage: Bool = true
    ) {
        let targetPreset = preset ?? selectedPreset
        selectedPreset = targetPreset
        if networkGeneration > latestNetworkGeneration {
            latestNetworkGeneration = networkGeneration
        }
        diagnosisGeneration &+= 1
        let dGen = diagnosisGeneration

        activeDiagnosisTask?.cancel()
        isDiagnosing = true

        let probeSpecs = Self.buildProbeSpecs(
            preset: targetPreset,
            configuredCLIBaseURL: configuredCLIBaseURL,
            customInput: customServiceInput
        )
        let dnsSummary = dnsServers.isEmpty ? "系统默认" : dnsServers.prefix(2).joined(separator: ", ")
        let cliHostDisplay = configuredCLIBaseURL.flatMap { Self.sanitizedHostDisplay(from: $0) }
        let slowMs = slowThresholdMs

        if alsoRefreshStatuspage {
            refreshOfficialStatuspagesIfNeeded(force: false)
        }

        activeDiagnosisTask = Task { @MainActor [weak self] in
            var results: [AIDiagnosisEndpointReport] = []
            results.reserveCapacity(probeSpecs.count)

            await withTaskGroup(of: (Int, AIDiagnosisEndpointReport).self) { group in
                for (idx, spec) in probeSpecs.enumerated() {
                    group.addTask {
                        let report = await Self.probeEndpoint(
                            id: spec.id,
                            label: spec.label,
                            urlString: spec.url,
                            networkGeneration: networkGeneration,
                            slowThresholdMs: slowMs
                        )
                        return (idx, report)
                    }
                }
                var indexed: [(Int, AIDiagnosisEndpointReport)] = []
                for await pair in group {
                    indexed.append(pair)
                }
                results = indexed.sorted(by: { $0.0 < $1.0 }).map(\.1)
            }

            guard !Task.isCancelled, let self, self.diagnosisGeneration == dGen else { return }

            let snapshot = AIDiagnosisRunSnapshot(
                preset: targetPreset,
                sampledAt: Date(),
                networkGeneration: networkGeneration,
                locationId: locationId.isEmpty ? "default" : locationId,
                locationName: locationName.isEmpty ? "当前网络" : locationName,
                physicalInterface: physicalInterface.isEmpty ? "未知网卡" : physicalInterface,
                dnsSummary: dnsSummary,
                proxyModeSummary: proxyModeSummary.isEmpty ? "未检测到代理" : proxyModeSummary,
                tunActive: tunActive,
                configuredCLIHost: cliHostDisplay,
                exitRegion: exitRegion.isEmpty ? "待核验" : exitRegion,
                exitMaskedIP: exitMaskedIP.isEmpty ? "未测" : exitMaskedIP,
                endpoints: results
            )
            self.latestRun = snapshot
            self.latestRunsByPreset[targetPreset] = snapshot
            self.isDiagnosing = false

            if results.allSatisfy({ $0.outcome.isHealthyForRecovery }) && !results.isEmpty {
                self.lastSuccessByPreset[targetPreset.rawValue] = snapshot.sampledAt
                self.saveLastSuccessMap()
            }

            self.recordDiagnosisOutcomesToTimeline(snapshot: snapshot)
        }
    }

    // MARK: - Official Statuspage Public JSON (Claude / OpenAI / Gemini / Grok / Cursor / Copilot / DeepSeek)

    private enum StatusSourceKind: Sendable {
        case statuspageV2
        case googleCloudAI
    }

    func refreshOfficialStatuspagesIfNeeded(force: Bool) {
        if !force, let newest = officialStatuses.map(\.fetchedAt).max(),
           Date().timeIntervalSince(newest) < 180,
           officialStatuses.count >= 6,
           !officialStatuses.contains(where: \.isStaleCache) {
            return
        }

        activeStatuspageTask?.cancel()
        isRefreshingStatuspage = true

        let existingCache = Dictionary(uniqueKeysWithValues: officialStatuses.map { ($0.id, $0) })

        activeStatuspageTask = Task { @MainActor [weak self] in
            let sources: [(id: String, name: String, apiURL: String, pageURL: String, kind: StatusSourceKind)] = [
                ("claude", "Claude", "https://status.claude.com/api/v2/summary.json", "https://status.claude.com/", .statuspageV2),
                ("openai", "OpenAI", "https://status.openai.com/api/v2/summary.json", "https://status.openai.com/", .statuspageV2),
                ("gemini", "Gemini / Antigravity", "https://status.cloud.google.com/incidents.json", "https://aistudio.google.com/status", .googleCloudAI),
                ("grok", "Grok (xAI)", "https://status.x.ai/api/v2/summary.json", "https://status.x.ai/", .statuspageV2),
                ("cursor", "Cursor", "https://status.cursor.com/api/v2/summary.json", "https://status.cursor.com/", .statuspageV2),
                ("github", "GitHub Copilot", "https://www.githubstatus.com/api/v2/summary.json", "https://www.githubstatus.com/", .statuspageV2),
                ("deepseek", "DeepSeek", "https://status.deepseek.com/api/v2/summary.json", "https://status.deepseek.com/", .statuspageV2)
            ]

            var fetched: [OfficialStatusSnapshot] = []
            await withTaskGroup(of: (Int, OfficialStatusSnapshot?).self) { group in
                for (idx, src) in sources.enumerated() {
                    group.addTask {
                        let snap: OfficialStatusSnapshot?
                        switch src.kind {
                        case .statuspageV2:
                            snap = await Self.fetchOfficialStatuspage(
                                id: src.id,
                                providerName: src.name,
                                apiURL: src.apiURL,
                                pageURL: src.pageURL
                            )
                        case .googleCloudAI:
                            snap = await Self.fetchGoogleAIStatus(
                                id: src.id,
                                providerName: src.name,
                                apiURL: src.apiURL,
                                pageURL: src.pageURL
                            )
                        }
                        return (idx, snap)
                    }
                }
                var pairs: [(Int, OfficialStatusSnapshot?)] = []
                for await p in group { pairs.append(p) }
                for (idx, maybeSnap) in pairs.sorted(by: { $0.0 < $1.0 }) {
                    let src = sources[idx]
                    if let snap = maybeSnap {
                        fetched.append(snap)
                    } else if var cached = existingCache[src.id], cached.indicator != "link_only" {
                        cached.isStaleCache = true
                        fetched.append(cached)
                    } else {
                        // 官方状态页暂不提供开放 JSON 或被 Cloudflare 拦截时，保留直达入口而不静默隐藏
                        fetched.append(OfficialStatusSnapshot(
                            id: src.id,
                            providerName: src.name,
                            pageURL: src.pageURL,
                            indicator: "link_only",
                            descriptionText: "官方状态页暂未开放免鉴权 JSON，请点右侧直达",
                            affectedComponents: [],
                            pageUpdatedAt: "",
                            fetchedAt: Date(),
                            isStaleCache: false
                        ))
                    }
                }
            }

            guard !Task.isCancelled, let self else { return }
            self.isRefreshingStatuspage = false
            if !fetched.isEmpty {
                self.officialStatuses = fetched
                self.saveStatuspageCache()
            }
        }
    }

    // MARK: - 2. 「和上次正常时比」基线快照与逐项 Diff

    func baseline(for preset: AIDiagnosisPreset, locationId: String) -> AIGoodBaselineSnapshot? {
        let key = "\(preset.rawValue)|\(locationId.isEmpty ? "default" : locationId)"
        return baselines[key]
    }

    func saveCurrentRunAsBaseline() {
        guard let run = latestRun else { return }
        let rep = run.primaryRepresentativeEndpoint
        let host = run.configuredCLIHost ?? rep?.hostDisplay ?? run.preset.displayName
        let snap = AIGoodBaselineSnapshot(
            preset: run.preset,
            locationId: run.locationId,
            locationName: run.locationName,
            savedAt: Date(),
            physicalInterface: run.physicalInterface,
            dnsSummary: run.dnsSummary,
            proxyModeSummary: run.proxyModeSummary,
            tunActive: run.tunActive,
            configuredHost: host,
            exitRegion: run.exitRegion,
            exitMaskedIP: run.exitMaskedIP,
            dnsMs: rep?.metrics.dnsMs,
            tlsMs: rep?.metrics.tlsMs,
            ttfbMs: rep?.metrics.ttfbMs,
            totalMs: rep?.metrics.totalMs ?? 0
        )
        baselines[snap.id] = snap
        saveBaselines()

        appendTimelineEvent(AIGuardTimelineEvent(
            kind: .baselineSaved,
            level: .normal,
            targetLabel: run.preset.displayName,
            title: "已保存正常基线",
            detail: "网络位置「\(Self.sanitizeText(run.locationName))」· 主机 \(host) · 总耗时 \(Int(snap.totalMs)) ms"
        ))
    }

    func deleteBaseline(preset: AIDiagnosisPreset, locationId: String) {
        let key = "\(preset.rawValue)|\(locationId.isEmpty ? "default" : locationId)"
        baselines.removeValue(forKey: key)
        saveBaselines()
    }

    func currentBaselineDiffs() -> [AIBaselineDiffItem] {
        guard let run = latestRun,
              let base = baseline(for: run.preset, locationId: run.locationId) else {
            return []
        }
        return Self.computeBaselineDiff(baseline: base, current: run)
    }

    nonisolated static func computeBaselineDiff(
        baseline: AIGoodBaselineSnapshot,
        current: AIDiagnosisRunSnapshot
    ) -> [AIBaselineDiffItem] {
        var diffs: [AIBaselineDiffItem] = []

        if baseline.locationName != current.locationName {
            diffs.append(AIBaselineDiffItem(
                id: "location",
                fieldLabel: "网络位置",
                previousValue: baseline.locationName,
                currentValue: current.locationName,
                level: .notice
            ))
        }
        if baseline.physicalInterface != current.physicalInterface {
            diffs.append(AIBaselineDiffItem(
                id: "iface",
                fieldLabel: "物理网卡",
                previousValue: baseline.physicalInterface,
                currentValue: current.physicalInterface,
                level: .notice
            ))
        }
        if baseline.dnsSummary != current.dnsSummary {
            diffs.append(AIBaselineDiffItem(
                id: "dns",
                fieldLabel: "本机 DNS",
                previousValue: baseline.dnsSummary,
                currentValue: current.dnsSummary,
                level: .notice
            ))
        }
        if baseline.proxyModeSummary != current.proxyModeSummary || baseline.tunActive != current.tunActive {
            let prev = "\(baseline.proxyModeSummary) · TUN \(baseline.tunActive ? "开" : "关")"
            let cur = "\(current.proxyModeSummary) · TUN \(current.tunActive ? "开" : "关")"
            diffs.append(AIBaselineDiffItem(
                id: "proxy",
                fieldLabel: "代理 / TUN 状态",
                previousValue: prev,
                currentValue: cur,
                level: .anomaly
            ))
        }

        let currentHost = current.configuredCLIHost ?? current.primaryRepresentativeEndpoint?.hostDisplay ?? current.preset.displayName
        if baseline.configuredHost != currentHost {
            diffs.append(AIBaselineDiffItem(
                id: "host",
                fieldLabel: "目标服务主机",
                previousValue: baseline.configuredHost,
                currentValue: currentHost,
                level: .anomaly
            ))
        }
        if baseline.exitRegion != current.exitRegion {
            diffs.append(AIBaselineDiffItem(
                id: "exit_region",
                fieldLabel: "出口地区",
                previousValue: baseline.exitRegion,
                currentValue: current.exitRegion,
                level: .notice
            ))
        }
        if let rep = current.primaryRepresentativeEndpoint {
            if let bTTFB = baseline.ttfbMs, let cTTFB = rep.metrics.ttfbMs, cTTFB > max(bTTFB * 1.8, bTTFB + 300) {
                diffs.append(AIBaselineDiffItem(
                    id: "ttfb",
                    fieldLabel: "HTTP 首字节耗时",
                    previousValue: String(format: "%.0f ms", bTTFB),
                    currentValue: String(format: "%.0f ms", cTTFB),
                    level: .notice
                ))
            } else if baseline.totalMs > 0, rep.metrics.totalMs > max(baseline.totalMs * 1.8, baseline.totalMs + 400) {
                diffs.append(AIBaselineDiffItem(
                    id: "total_ms",
                    fieldLabel: "总耗时",
                    previousValue: String(format: "%.0f ms", baseline.totalMs),
                    currentValue: String(format: "%.0f ms", rep.metrics.totalMs),
                    level: .notice
                ))
            }
        }
        return diffs
    }

    // MARK: - 3. 「恢复时提醒我」轻量退避复测 (30s → 1m → 2m → 5m，连续 2 次成功提醒一次，30 分钟自动停止)

    func startRecoveryWatch(
        for endpoint: AIDiagnosisEndpointReport,
        preset: AIDiagnosisPreset,
        networkGeneration: UInt64
    ) {
        activeRecoveryTask?.cancel()
        activeRecoveryTask = nil

        let now = Date()
        let firstInterval = max(Self.backoffScheduleSeconds[0], endpoint.retryAfterSeconds ?? 0)
        let state = AIRecoveryWatchState(
            targetId: endpoint.id,
            preset: preset,
            displayName: "\(preset.shortName) · \(endpoint.label)",
            probeURL: endpoint.probeURL,
            startedAt: now,
            expiresAt: now.addingTimeInterval(Self.recoveryMaxDurationSeconds),
            networkGeneration: networkGeneration,
            attemptCount: 0,
            consecutiveSuccesses: 0,
            nextRetryDate: now.addingTimeInterval(TimeInterval(firstInterval)),
            currentIntervalSeconds: firstInterval,
            lastOutcomeSummary: endpoint.retryAfterSeconds != nil
                ? "已遵守服务 Retry-After，将于 \(firstInterval) 秒后轻量复测"
                : "将于 \(firstInterval) 秒后开始第 1 次轻量复测"
        )
        recoveryWatch = state
        scheduleNextRecoveryProbe()
    }

    func stopRecoveryWatch(reason: String? = nil) {
        activeRecoveryTask?.cancel()
        activeRecoveryTask = nil
        if let reason, let old = recoveryWatch {
            appendTimelineEvent(AIGuardTimelineEvent(
                kind: .networkChange,
                level: .notice,
                targetLabel: old.displayName,
                title: "已停止恢复提醒",
                detail: Self.sanitizeText(reason)
            ))
        }
        recoveryWatch = nil
    }

    private func scheduleNextRecoveryProbe() {
        activeRecoveryTask?.cancel()
        guard let watch = recoveryWatch, !watch.isPausedForSleep else { return }

        let delay = max(1.0, watch.nextRetryDate.timeIntervalSinceNow)
        let targetId = watch.targetId
        let probeURL = watch.probeURL
        let nGen = watch.networkGeneration
        let displayName = watch.displayName
        let slowMs = slowThresholdMs

        activeRecoveryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self, let current = self.recoveryWatch,
                  current.targetId == targetId, current.networkGeneration == nGen,
                  !current.isPausedForSleep else {
                return
            }

            if Date() >= current.expiresAt {
                self.stopRecoveryWatch(reason: "已达 30 分钟上限，自动停止恢复提醒")
                return
            }

            let report = await Self.probeEndpoint(
                id: targetId,
                label: displayName,
                urlString: probeURL,
                networkGeneration: nGen,
                slowThresholdMs: slowMs
            )

            guard !Task.isCancelled, var updated = self.recoveryWatch,
                  updated.targetId == targetId, updated.networkGeneration == nGen,
                  !updated.isPausedForSleep else {
                return
            }

            updated.attemptCount += 1
            if report.outcome.isHealthyForRecovery {
                updated.consecutiveSuccesses += 1
                updated.lastOutcomeSummary = "第 \(updated.consecutiveSuccesses)/2 次复测连通（\(report.headline)）"
                if updated.consecutiveSuccesses >= 2 {
                    self.recoveryWatch = nil
                    self.activeRecoveryTask = nil
                    self.appendTimelineEvent(AIGuardTimelineEvent(
                        kind: .recoveryWatchNotified,
                        level: .normal,
                        targetLabel: displayName,
                        title: "目标已连续 2 次恢复连通",
                        detail: "\(report.headline) · 共复测 \(updated.attemptCount) 次",
                        metrics: report.metrics,
                        httpStatus: report.httpStatus
                    ))
                    self.postRecoveryNotification(
                        title: "AI 护航：\(displayName) 已恢复",
                        body: "连续 2 次轻量复测均已连通（\(report.headline)），可继续使用。"
                    )
                    return
                }
                // 第 1 次成功后缩短 15 秒确认第 2 次
                updated.currentIntervalSeconds = 15
                updated.nextRetryDate = Date().addingTimeInterval(15)
            } else {
                updated.consecutiveSuccesses = 0
                let idx = min(updated.attemptCount, Self.backoffScheduleSeconds.count - 1)
                let baseBackoff = Self.backoffScheduleSeconds[idx]
                let effectiveInterval = max(baseBackoff, report.retryAfterSeconds ?? 0)
                updated.currentIntervalSeconds = effectiveInterval
                updated.nextRetryDate = Date().addingTimeInterval(TimeInterval(effectiveInterval))
                updated.lastOutcomeSummary = "仍未恢复（\(report.headline)），\(effectiveInterval) 秒后再测"
            }

            if updated.nextRetryDate >= updated.expiresAt {
                self.stopRecoveryWatch(reason: "已达 30 分钟上限，自动停止恢复提醒")
                return
            }

            self.recoveryWatch = updated
            self.scheduleNextRecoveryProbe()
        }
    }

    // MARK: - 4. 慢响应迟滞 + 7 天时间线 + 脱敏摘要

    private func recordDiagnosisOutcomesToTimeline(snapshot: AIDiagnosisRunSnapshot) {
        for ep in snapshot.endpoints {
            let targetName = "\(snapshot.preset.shortName) · \(ep.label)"
            let stateKey = ep.id == "custom_host" ? "custom:\(ep.hostDisplay)" : ep.id
            let effMs = ep.metrics.ttfbMs ?? ep.metrics.totalMs
            if !ep.outcome.isHealthyForRecovery && ep.outcome != .cancelled {
                consecutiveSlowCounts[stateKey] = 0
                consecutiveNormalCounts[stateKey] = 0
                appendTimelineEvent(AIGuardTimelineEvent(
                    kind: .diagnosisFailed,
                    level: ep.outcome.level,
                    targetLabel: targetName,
                    title: ep.headline,
                    detail: Self.sanitizeText(ep.explanation),
                    metrics: ep.metrics,
                    httpStatus: ep.httpStatus > 0 ? ep.httpStatus : nil
                ))
            } else if ep.outcome.isHealthyForRecovery {
                // 慢响应迟滞：连续 3 次超阈值才告警，连续 2 次正常才关闭
                if ep.isSlowResponse {
                    consecutiveSlowCounts[stateKey, default: 0] += 1
                    consecutiveNormalCounts[stateKey] = 0
                    if consecutiveSlowCounts[stateKey, default: 0] >= 3 && !activeSlowAlertTargets.contains(stateKey) {
                        activeSlowAlertTargets.insert(stateKey)
                        appendTimelineEvent(AIGuardTimelineEvent(
                            kind: .slowResponseAlert,
                            level: .notice,
                            targetLabel: targetName,
                            title: "持续慢响应（连续 3 次超阈值）",
                            detail: String(format: "响应耗时 %.0f ms（阈值 %.0f ms）", effMs, slowThresholdMs),
                            metrics: ep.metrics,
                            httpStatus: ep.httpStatus > 0 ? ep.httpStatus : nil
                        ))
                    }
                } else {
                    consecutiveSlowCounts[stateKey] = 0
                    consecutiveNormalCounts[stateKey, default: 0] += 1
                    if activeSlowAlertTargets.contains(stateKey) && consecutiveNormalCounts[stateKey, default: 0] >= 2 {
                        activeSlowAlertTargets.remove(stateKey)
                        appendTimelineEvent(AIGuardTimelineEvent(
                            kind: .slowResponseRecovered,
                            level: .normal,
                            targetLabel: targetName,
                            title: "慢响应已恢复正常",
                            detail: String(format: "连续 2 次恢复至 %.0f ms", effMs),
                            metrics: ep.metrics,
                            httpStatus: ep.httpStatus > 0 ? ep.httpStatus : nil
                        ))
                    }
                }
            }
        }
    }

    func appendTimelineEvent(_ event: AIGuardTimelineEvent) {
        guard timelineRecordingEnabled else { return }
        timelineEvents.insert(event, at: 0)
        pruneTimeline()
        saveTimeline()
    }

    func clearTimeline() {
        timelineEvents.removeAll()
        consecutiveSlowCounts.removeAll()
        consecutiveNormalCounts.removeAll()
        activeSlowAlertTargets.removeAll()
        saveTimeline()
    }

    private func pruneTimeline() {
        let cutoff = Date().addingTimeInterval(-Self.timelineRetentionSeconds)
        timelineEvents = timelineEvents.filter { $0.timestamp >= cutoff }
        if timelineEvents.count > Self.maxTimelineEntries {
            timelineEvents = Array(timelineEvents.prefix(Self.maxTimelineEntries))
        }
    }

    func buildRedactedDiagnosticSummary() -> String {
        Self.buildRedactedSummary(
            run: latestRun,
            diffs: currentBaselineDiffs(),
            statuses: officialStatuses,
            recentEvents: Array(timelineEvents.prefix(8))
        )
    }

    // MARK: - Pure Static Probe, Parsing & Sanitization Helpers (Regression-Testable)

    struct ProbeSpec: Equatable, Sendable {
        let id: String
        let label: String
        let url: String
    }

    nonisolated static func buildProbeSpecs(
        preset: AIDiagnosisPreset,
        configuredCLIBaseURL: String?,
        customInput: String
    ) -> [ProbeSpec] {
        switch preset {
        case .claudeCode:
            var specs = [
                ProbeSpec(id: "claude_web", label: "Claude 网页入口", url: "https://claude.ai/cdn-cgi/trace")
            ]
            if let custom = normalizeProbeURL(configuredCLIBaseURL ?? ""),
               let host = URL(string: custom)?.host?.lowercased(),
               host != "api.anthropic.com" {
                specs.append(ProbeSpec(id: "claude_cli_custom", label: "CLI 实际配置主机", url: custom))
            } else {
                specs.append(ProbeSpec(id: "claude_api", label: "Anthropic 官方 API", url: "https://api.anthropic.com"))
            }
            return specs

        case .codexOpenAI:
            return [
                ProbeSpec(id: "chatgpt_web", label: "ChatGPT 网页入口", url: "https://chatgpt.com/cdn-cgi/trace"),
                ProbeSpec(id: "openai_api", label: "OpenAI / Codex API", url: "https://api.openai.com/v1/models")
            ]

        case .cursor:
            return [
                ProbeSpec(id: "cursor_api", label: "Cursor API 网关", url: "https://api2.cursor.sh")
            ]

        case .gemini:
            return [
                ProbeSpec(id: "gemini_api", label: "Google Gemini API", url: "https://generativelanguage.googleapis.com")
            ]

        case .grok:
            return [
                ProbeSpec(id: "grok_web", label: "Grok 网页入口", url: "https://grok.com"),
                ProbeSpec(id: "xai_api", label: "xAI API 网关", url: "https://api.x.ai/v1/models")
            ]

        case .deepseek:
            return [
                ProbeSpec(id: "deepseek_api", label: "DeepSeek API 网关", url: "https://api.deepseek.com")
            ]

        case .copilot:
            return [
                ProbeSpec(id: "copilot_api", label: "GitHub Copilot API", url: "https://api.githubcopilot.com")
            ]

        case .custom:
            if let normalized = normalizeProbeURL(customInput) {
                return [ProbeSpec(id: "custom_host", label: "自定义服务", url: normalized)]
            }
            return [ProbeSpec(id: "custom_invalid", label: "自定义服务", url: customInput.trimmingCharacters(in: .whitespacesAndNewlines))]
        }
    }

    nonisolated static func normalizeProbeURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate: String
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            candidate = trimmed
        } else {
            candidate = "https://\(trimmed)"
        }
        guard var comps = URLComponents(string: candidate),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = comps.host, !host.isEmpty else {
            return nil
        }
        // 清理掉用户误粘贴的凭据与查询参数，避免无凭据探测外发敏感 token
        comps.user = nil
        comps.password = nil
        comps.query = nil
        comps.fragment = nil
        return comps.url?.absoluteString
    }

    nonisolated static func sanitizedHostDisplay(from rawURL: String) -> String {
        guard let normalized = normalizeProbeURL(rawURL),
              let comps = URLComponents(string: normalized),
              let host = comps.host else {
            return sanitizeText(rawURL)
        }
        if let port = comps.port {
            return "\(host):\(port)"
        }
        return host
    }

    nonisolated static func probeEndpoint(
        id: String,
        label: String,
        urlString: String,
        networkGeneration: UInt64,
        slowThresholdMs: Double
    ) async -> AIDiagnosisEndpointReport {
        let sampledAt = Date()
        guard let normalized = normalizeProbeURL(urlString),
              let url = URL(string: normalized) else {
            return AIDiagnosisEndpointReport(
                id: id,
                label: label,
                hostDisplay: sanitizeText(urlString),
                probeURL: urlString,
                usedAuthHeader: false,
                sampledAt: sampledAt,
                networkGeneration: networkGeneration,
                outcome: .invalidTarget,
                httpStatus: 0,
                retryAfterSeconds: nil,
                metrics: AIDiagnosisPhaseMetrics(dnsMs: nil, tcpMs: nil, tlsMs: nil, ttfbMs: nil, totalMs: 0, isReusedConnection: false),
                headline: "服务地址格式无效",
                explanation: "请输入合法的域名或 https:// 地址（例如 api.openai.com）。",
                nextStepHint: "检查自定义主机或 ~/.claude/settings.json 中的 BASE_URL 配置。",
                isSlowResponse: false
            )
        }

        let hostDisplay = sanitizedHostDisplay(from: normalized)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12.0
        cfg.timeoutIntervalForResource = 14.0
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpShouldSetCookies = false

        let delegate = DiagnosisMetricsDelegate()
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("NetMeter/3.5", forHTTPHeaderField: "User-Agent")

        let wallStart = DispatchTime.now().uptimeNanoseconds
        do {
            let (data, resp) = try await session.data(for: req)
            let wallMs = Double(DispatchTime.now().uptimeNanoseconds - wallStart) / 1_000_000.0
            let httpResp = resp as? HTTPURLResponse
            let code = httpResp?.statusCode ?? 0
            let retryAfter = parseRetryAfterSeconds(httpResp?.value(forHTTPHeaderField: "Retry-After"))
            let snippet = String(decoding: data.prefix(512), as: UTF8.self).lowercased()
            let metrics = extractMetrics(from: delegate.latestMetrics, wallMs: wallMs)

            let classification = classifyHTTPOutcome(
                statusCode: code,
                bodySnippetLowercased: snippet,
                retryAfterSeconds: retryAfter
            )
            let effMs = metrics.ttfbMs ?? metrics.totalMs
            let isSlow = classification.outcome.isHealthyForRecovery && effMs >= slowThresholdMs

            return AIDiagnosisEndpointReport(
                id: id,
                label: label,
                hostDisplay: hostDisplay,
                probeURL: normalized,
                usedAuthHeader: false,
                sampledAt: sampledAt,
                networkGeneration: networkGeneration,
                outcome: classification.outcome,
                httpStatus: code,
                retryAfterSeconds: retryAfter,
                metrics: metrics,
                headline: classification.headline,
                explanation: classification.explanation,
                nextStepHint: classification.nextStepHint,
                isSlowResponse: isSlow
            )
        } catch {
            let wallMs = Double(DispatchTime.now().uptimeNanoseconds - wallStart) / 1_000_000.0
            let metrics = extractMetrics(from: delegate.latestMetrics, wallMs: wallMs)
            let classification = classifyTransportError(error)

            return AIDiagnosisEndpointReport(
                id: id,
                label: label,
                hostDisplay: hostDisplay,
                probeURL: normalized,
                usedAuthHeader: false,
                sampledAt: sampledAt,
                networkGeneration: networkGeneration,
                outcome: classification.outcome,
                httpStatus: 0,
                retryAfterSeconds: nil,
                metrics: metrics,
                headline: classification.headline,
                explanation: classification.explanation,
                nextStepHint: classification.nextStepHint,
                isSlowResponse: false
            )
        }
    }

    nonisolated static func extractMetrics(from taskMetrics: URLSessionTaskMetrics?, wallMs: Double) -> AIDiagnosisPhaseMetrics {
        guard let tx = taskMetrics?.transactionMetrics.last else {
            return AIDiagnosisPhaseMetrics(
                dnsMs: nil, tcpMs: nil, tlsMs: nil, ttfbMs: nil,
                totalMs: max(0, wallMs),
                isReusedConnection: false
            )
        }

        func deltaMs(_ start: Date?, _ end: Date?) -> Double? {
            guard let s = start, let e = end else { return nil }
            let ms = e.timeIntervalSince(s) * 1000.0
            return ms >= 0 ? ms : nil
        }

        let reused = tx.isReusedConnection
        let dns = reused ? nil : deltaMs(tx.domainLookupStartDate, tx.domainLookupEndDate)
        let tcp = reused ? nil : deltaMs(tx.connectStartDate, tx.secureConnectionStartDate ?? tx.connectEndDate)
        let tls = reused ? nil : deltaMs(tx.secureConnectionStartDate, tx.secureConnectionEndDate)
        let ttfb = deltaMs(tx.requestStartDate, tx.responseStartDate)

        return AIDiagnosisPhaseMetrics(
            dnsMs: dns,
            tcpMs: tcp,
            tlsMs: tls,
            ttfbMs: ttfb,
            totalMs: max(0, wallMs),
            isReusedConnection: reused
        )
    }

    nonisolated static func classifyHTTPOutcome(
        statusCode: Int,
        bodySnippetLowercased: String,
        retryAfterSeconds: Int?
    ) -> (outcome: AIDiagnosisOutcomeKind, headline: String, explanation: String, nextStepHint: String) {
        if (200..<300).contains(statusCode) {
            return (
                .reachable,
                "HTTP \(statusCode) 正常可达",
                "本机经当前链路完成 DNS、TLS 与 HTTP 响应，网关工作正常。",
                "若客户端仍无输出，请检查终端是否在等待交互确认或本地会话状态。"
            )
        }
        if statusCode == 401 || statusCode == 404 || statusCode == 421 {
            return (
                .gatewayRespondedUnauth,
                "HTTP \(statusCode) 网关已响应（无凭据探测）",
                "未携带 API Key 探测收到 \(statusCode)，证明网络与 TLS 网关已连通，但不代表账号鉴权通过。",
                "若实际调用报 401，请检查客户端本地 API Key 或登录态是否过期。"
            )
        }
        if statusCode == 429 {
            let retryHint = retryAfterSeconds.map { "响应要求等待 \($0) 秒后重试。" } ?? ""
            return (
                .rateLimitedOrQuota,
                "HTTP 429 限流 / 配额响应",
                "网关返回 429，可能为共享出口 IP 频控或速率限制（不直接等于订阅用完）。\(retryHint)",
                "可点击「恢复时提醒我」轻量复测，或切换独享/低复用节点后再试。"
            )
        }
        if statusCode == 403 {
            let isRegion = bodySnippetLowercased.contains("unsupported_country")
                || bodySnippetLowercased.contains("country")
                || bodySnippetLowercased.contains("region")
            if isRegion {
                return (
                    .regionOrAccessDenied,
                    "HTTP 403 地区或风控拦截",
                    "响应体包含地区/国家限制字段，当前出口地区可能不受该服务支持。",
                    "请切换至受支持地区的出口节点，并确认未发生直连分流漏出。"
                )
            }
            return (
                .regionOrAccessDenied,
                "HTTP 403 拒绝访问",
                "网关返回 403（无凭据探测，未见明确地区字段），可能为 WAF 风控或路径访问限制。",
                "可对照「IP 体检」确认出口纯净度，并观察官方状态页是否有异常。"
            )
        }
        if (500...599).contains(statusCode) {
            return (
                .serverError,
                "HTTP \(statusCode) 服务端异常",
                "本机网络与代理链路已到达目标网关，但远端服务返回 \(statusCode) 服务端错误。",
                "优先查看上方官方状态页确认是否为服务端故障，可开启「恢复时提醒我」。"
            )
        }
        return (
            .serverError,
            "HTTP \(statusCode) 异常响应",
            "收到非预期状态码 \(statusCode)（无凭据探测）。",
            "请结合客户端实际报错信息与官方状态页排查。"
        )
    }

    nonisolated static func classifyTransportError(_ error: Error) -> (outcome: AIDiagnosisOutcomeKind, headline: String, explanation: String, nextStepHint: String) {
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain {
            switch nsErr.code {
            case URLError.cancelled.rawValue:
                return (.cancelled, "探测已取消", "网络环境变化或用户发起了新的探测。", "如需确认当前链路请重新点击诊断。")
            case URLError.cannotFindHost.rawValue, URLError.dnsLookupFailed.rawValue:
                return (
                    .dnsFailed,
                    "目标域名 DNS 解析失败",
                    "本机未能解析目标主机名（仅代表 DNS 解析失败，不代表账号或地区异常）。",
                    "建议检查代理 Fake-IP / DNS 配置，或前往「工具箱 → DNS 对比」核验。"
                )
            case URLError.timedOut.rawValue:
                return (
                    .timeout,
                    "连接或首包响应超时",
                    "在 12 秒超时窗口内未收到服务响应，可能为代理节点丢包、拥塞或链路中断。",
                    "可对比「和上次正常时比」查看代理/节点变化，或点击「恢复时提醒我」。"
                )
            case URLError.secureConnectionFailed.rawValue,
                 URLError.serverCertificateUntrusted.rawValue,
                 URLError.serverCertificateHasBadDate.rawValue,
                 URLError.serverCertificateNotYetValid.rawValue,
                 URLError.serverCertificateHasUnknownRoot.rawValue,
                 URLError.clientCertificateRejected.rawValue:
                return (
                    .tlsOrCertFailed,
                    "TLS 握手或证书异常",
                    "与目标主机的加密握手失败，可能存在代理 MITM 证书未信任、SNI 阻断或系统时间偏差。",
                    "请检查代理规则是否误拦截该域名，以及本机系统时间是否准确。"
                )
            default:
                return (
                    .tcpConnectFailed,
                    "无法建立网络连接",
                    "底层 TCP 连接建立失败或中途断开（错误码 \(nsErr.code)）。",
                    "检查本地代理端口/TUN 是否在线，以及物理网络是否通畅。"
                )
            }
        }
        return (
            .tcpConnectFailed,
            "网络连接失败",
            "无法完成目标探测（\(nsErr.domain) #\(nsErr.code)）。",
            "请检查当前代理与网络状态后重试。"
        )
    }

    nonisolated static func parseRetryAfterSeconds(_ headerValue: String?) -> Int? {
        guard let raw = headerValue?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let secs = Int(raw), secs > 0 {
            return min(secs, 600)
        }
        return nil
    }

    nonisolated static func parseStatuspageJSON(
        _ data: Data,
        id: String,
        providerName: String,
        pageURL: String,
        fetchedAt: Date = Date()
    ) -> OfficialStatusSnapshot? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let statusObj = obj["status"] as? [String: Any],
              let indicator = statusObj["indicator"] as? String else {
            return nil
        }
        let desc = (statusObj["description"] as? String) ?? ""
        let pageObj = obj["page"] as? [String: Any]
        let updatedAt = (pageObj?["updated_at"] as? String) ?? ""

        var affected: [OfficialStatusComponent] = []
        if let comps = obj["components"] as? [[String: Any]] {
            for c in comps {
                if (c["group"] as? Bool) == true { continue }
                guard let cid = c["id"] as? String,
                      let cname = c["name"] as? String,
                      let cstatus = c["status"] as? String,
                      cstatus != "operational" else {
                    continue
                }
                affected.append(OfficialStatusComponent(id: cid, name: cname, status: cstatus))
            }
        }

        return OfficialStatusSnapshot(
            id: id,
            providerName: providerName,
            pageURL: pageURL,
            indicator: indicator,
            descriptionText: desc,
            affectedComponents: affected,
            pageUpdatedAt: updatedAt,
            fetchedAt: fetchedAt,
            isStaleCache: false
        )
    }

    nonisolated private static func fetchOfficialStatuspage(
        id: String,
        providerName: String,
        apiURL: String,
        pageURL: String
    ) async -> OfficialStatusSnapshot? {
        guard let url = URL(string: apiURL) else { return nil }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8.0
        cfg.timeoutIntervalForResource = 10.0
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpShouldSetCookies = false

        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        // 严格只请求公共状态 JSON，不附加任何本地诊断头或查询参数
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return nil
        }
        return parseStatuspageJSON(data, id: id, providerName: providerName, pageURL: pageURL)
    }

    nonisolated private static func fetchGoogleAIStatus(
        id: String,
        providerName: String,
        apiURL: String,
        pageURL: String
    ) async -> OfficialStatusSnapshot? {
        guard let url = URL(string: apiURL) else { return nil }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8.0
        cfg.timeoutIntervalForResource = 10.0
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpShouldSetCookies = false

        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let incidents = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return nil
        }

        // 筛选仍在持续中（无 end 字段）且涉及 Gemini / Vertex AI 的公开事件
        var activeAffected: [OfficialStatusComponent] = []
        var highestSeverity = "none"
        for inc in incidents.prefix(30) {
            if let endStr = inc["end"] as? String, !endStr.isEmpty { continue }
            let products = (inc["affected_products"] as? [[String: Any]]) ?? []
            let titles = products.compactMap { $0["title"] as? String }
            let matched = titles.filter { t in
                let low = t.lowercased()
                return low.contains("vertex") || low.contains("gemini") || low.contains("ai ") || low.contains("generative")
            }
            if matched.isEmpty { continue }

            let sev = ((inc["severity"] as? String) ?? "medium").lowercased()
            let mappedStatus: String
            if sev == "high" {
                mappedStatus = "major_outage"
                highestSeverity = "major"
            } else {
                mappedStatus = "degraded_performance"
                if highestSeverity == "none" { highestSeverity = "minor" }
            }
            for name in matched {
                activeAffected.append(OfficialStatusComponent(id: name, name: name, status: mappedStatus))
            }
        }

        return OfficialStatusSnapshot(
            id: id,
            providerName: providerName,
            pageURL: pageURL,
            indicator: highestSeverity,
            descriptionText: activeAffected.isEmpty ? "Vertex AI / Gemini 无公开中断事件" : "检测到正在处理中的 AI 平台事件",
            affectedComponents: activeAffected,
            pageUpdatedAt: "",
            fetchedAt: Date(),
            isStaleCache: false
        )
    }

    /// 导出前脱敏：移除完整 IPv4/IPv6、MAC、/Users/<user> 目录路径、URL 凭据与查询参数
    nonisolated static func sanitizeText(_ raw: String) -> String {
        var text = raw
        // 1. 移除 URL user:pass@
        if let rx = try? NSRegularExpression(pattern: #"(https?://)[^/\s@]+@"#, options: .caseInsensitive) {
            text = rx.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1***@")
        }
        // 2. 移除 URL query 与 #fragment
        if let rx = try? NSRegularExpression(pattern: #"(https?://[^\s?#]+)[?#][^\s]*"#, options: .caseInsensitive) {
            text = rx.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1")
        }
        // 3. 脱敏 /Users/<username>
        if let rx = try? NSRegularExpression(pattern: #"/Users/[^/\s]+"#, options: []) {
            text = rx.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "~")
        }
        // 4. 脱敏 MAC 地址
        if let rx = try? NSRegularExpression(pattern: #"\b([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b"#, options: []) {
            text = rx.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "**:**:**:**:**:**")
        }
        // 5. 脱敏完整 IPv4 与 IPv6（统一复用 Fmt.maskIP）
        text = Fmt.maskIP(text, masked: true)
        return text
    }

    nonisolated static func buildRedactedSummary(
        run: AIDiagnosisRunSnapshot?,
        diffs: [AIBaselineDiffItem],
        statuses: [OfficialStatusSnapshot],
        recentEvents: [AIGuardTimelineEvent]
    ) -> String {
        var lines: [String] = []
        lines.append("# NetMeter AI 护航脱敏诊断摘要")
        lines.append("生成时间: \(Fmt.fullDateTimeFormatter.string(from: Date()))")
        lines.append("脱敏说明: 已自动移除完整 IP、SSID、MAC、本地用户目录、请求头与查询参数")
        lines.append("")

        if let run {
            lines.append("## 当前诊断目标: \(run.preset.displayName)")
            lines.append("- 采样时间: \(Fmt.timeHMSFormatter.string(from: run.sampledAt))")
            lines.append("- 物理网卡: \(run.physicalInterface) | 代理/TUN: \(sanitizeText(run.proxyModeSummary)) (TUN: \(run.tunActive ? "开" : "关"))")
            lines.append("- 出口地区: \(sanitizeText(run.exitRegion))")
            if let cliHost = run.configuredCLIHost {
                lines.append("- CLI 配置主机: \(sanitizeText(cliHost))")
            }
            for ep in run.endpoints {
                let dns = ep.metrics.formattedStage(ep.metrics.dnsMs, isConnectionStage: true)
                let tcp = ep.metrics.formattedStage(ep.metrics.tcpMs, isConnectionStage: true)
                let tls = ep.metrics.formattedStage(ep.metrics.tlsMs, isConnectionStage: true)
                let ttfb = ep.metrics.formattedStage(ep.metrics.ttfbMs, isConnectionStage: false)
                let totalLabel = ep.metrics.hasPrecisePhaseMetrics
                    ? String(format: "总耗时 %.0f ms", ep.metrics.totalMs)
                    : String(format: "总耗时 %.0f ms（缺精确分段指标）", ep.metrics.totalMs)
                lines.append("  * [\(ep.label)] \(ep.hostDisplay) -> \(ep.headline) | DNS \(dns) · TCP \(tcp) · TLS \(tls) · 首字节 \(ttfb) · \(totalLabel)")
            }
            lines.append("")
        }

        if !diffs.isEmpty {
            lines.append("## 与上次正常基线差异（仅陈述变化，不代表因果）")
            for d in diffs {
                lines.append("- \(d.fieldLabel): \(sanitizeText(d.previousValue)) -> \(sanitizeText(d.currentValue))")
            }
            lines.append("")
        }

        if !statuses.isEmpty {
            lines.append("## 官方服务状态页（公共状态，不代表个别账户体验）")
            for st in statuses {
                let stale = st.isStaleCache ? " [缓存已过期]" : ""
                let comps = st.affectedComponents.isEmpty ? "无受影响组件" : st.affectedComponents.map { "\($0.name)(\($0.statusDisplay))" }.joined(separator: ", ")
                lines.append("- \(st.providerName): \(st.badgeText)\(stale) | \(comps) | \(st.pageURL)")
            }
            lines.append("")
        }

        if !recentEvents.isEmpty {
            lines.append("## 最近事件时间线")
            for ev in recentEvents {
                lines.append("- [\(Fmt.timeHMSFormatter.string(from: ev.timestamp))] \(ev.targetLabel) · \(ev.title): \(sanitizeText(ev.detail))")
            }
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Persistence & Notifications

    private var baselinesURL: URL { appSupportDir.appendingPathComponent("ai_guard_baselines.json") }
    private var timelineURL: URL { appSupportDir.appendingPathComponent("ai_guard_timeline.json") }

    private func loadPersistedState() {
        let dec = JSONDecoder()
        if let data = try? Data(contentsOf: baselinesURL),
           let decoded = try? dec.decode([String: AIGoodBaselineSnapshot].self, from: data) {
            baselines = decoded
        }
        if let data = try? Data(contentsOf: timelineURL),
           let decoded = try? dec.decode([AIGuardTimelineEvent].self, from: data) {
            timelineEvents = decoded
            pruneTimeline()
        }
        if let data = UserDefaults.standard.data(forKey: "nm.aiguard.statuspage.cache.v1"),
           let decoded = try? dec.decode([OfficialStatusSnapshot].self, from: data) {
            officialStatuses = decoded
        }
        if let data = UserDefaults.standard.data(forKey: "nm.aiguard.diag.lastSuccess.v1"),
           let decoded = try? dec.decode([String: Date].self, from: data) {
            lastSuccessByPreset = decoded
        }
    }

    private func saveBaselines() {
        try? FileManager.default.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(baselines) {
            try? data.write(to: baselinesURL, options: .atomic)
        }
    }

    private func saveTimeline() {
        try? FileManager.default.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(timelineEvents) {
            try? data.write(to: timelineURL, options: .atomic)
        }
    }

    private func saveStatuspageCache() {
        if let data = try? JSONEncoder().encode(officialStatuses) {
            UserDefaults.standard.set(data, forKey: "nm.aiguard.statuspage.cache.v1")
        }
    }

    private func saveLastSuccessMap() {
        if let data = try? JSONEncoder().encode(lastSuccessByPreset) {
            UserDefaults.standard.set(data, forKey: "nm.aiguard.diag.lastSuccess.v1")
        }
    }

    private func postRecoveryNotification(title: String, body: String) {
        let safeBody = Self.sanitizeText(body)
        NetworkActivityLogStore.shared.record(
            category: .aiGuard,
            severity: .info,
            title: title,
            detail: safeBody
        )
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = safeBody
            content.sound = .default
            let req = UNNotificationRequest(identifier: "nm.aiguard.recovery.\(UUID().uuidString)", content: content, trigger: nil)
            UNUserNotificationCenter.current().add(req)
        }
    }
}

private final class DiagnosisMetricsDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    var latestMetrics: URLSessionTaskMetrics?
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        self.latestMetrics = metrics
    }
}
