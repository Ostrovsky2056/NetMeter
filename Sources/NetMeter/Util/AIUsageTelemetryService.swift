import Foundation
import SQLite3

// MARK: - Local Read-Only AI Usage & 5-Hour Window Telemetry (Claude Code + Codex CLI)
// 严格隐私边界：仅只读解析本机 JSONL 中的数值型 token usage、model、timestamp 与目录别名，
// 绝不读取、缓存或上报任何对话正文、代码、终端输出或 API Key。

enum AIUsageToolKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case antigravity = "Antigravity"
    case claudeCode = "Claude Code"
    case codex = "Codex CLI"
    case grok = "Grok CLI"
    case openCode = "OpenCode"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .antigravity: return "sparkles.rectangle.stack.fill"
        case .claudeCode: return "terminal.fill"
        case .codex: return "sparkles"
        case .grok: return "bolt.circle.fill"
        case .openCode: return "chevron.left.forwardslash.chevron.right"
        }
    }

    var localLogHintPath: String {
        switch self {
        case .antigravity: return "~/.gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl"
        case .claudeCode: return "~/.claude/projects/**/*.jsonl"
        case .codex: return "~/.codex/sessions/**/*.jsonl"
        case .grok: return "~/.grok/sessions/**/updates.jsonl"
        case .openCode: return "~/.local/share/opencode/storage/message/**/*.json"
        }
    }
}

enum AIUsageToolFilter: Hashable, Identifiable, Sendable {
    case all
    case tool(AIUsageToolKind)

    static var allCases: [AIUsageToolFilter] {
        [.all] + AIUsageToolKind.allCases.map { .tool($0) }
    }

    var id: String {
        switch self {
        case .all: return "all"
        case .tool(let t): return t.rawValue
        }
    }

    var displayName: String {
        switch self {
        case .all: return "全部 Agent"
        case .tool(let t): return t.rawValue
        }
    }

    var iconName: String {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .tool(let t): return t.iconName
        }
    }
}

struct AIUsageRecord: Equatable, Sendable {
    let dedupeKey: String
    let tool: AIUsageToolKind
    let timestamp: Date
    let model: String
    let projectAlias: String
    let inputTokens: Int
    let outputTokens: Int
    let cacheWriteTokens: Int
    let cacheReadTokens: Int
    let costUSD: Double

    var totalTokens: Int {
        inputTokens + outputTokens + cacheWriteTokens + cacheReadTokens
    }
}

struct AIUsageDailyBucket: Identifiable, Equatable, Sendable {
    let id: String              // "yyyy-MM-dd"
    let date: Date
    let shortLabel: String      // "12/14" 或 "今日"
    let costUSD: Double
    let totalTokens: Int
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let requestCount: Int
}

struct AIUsageModelSlice: Identifiable, Equatable, Sendable {
    var id: String { "\(tool.rawValue)|\(modelName)" }
    let tool: AIUsageToolKind
    let modelName: String
    let displayName: String
    let costUSD: Double
    let totalTokens: Int
    let requestCount: Int
    let shareRatio: Double
}

struct AIUsageProjectSlice: Identifiable, Equatable, Sendable {
    var id: String { "\(tool.rawValue)|\(projectAlias)" }
    let tool: AIUsageToolKind
    let projectAlias: String
    let costUSD: Double
    let totalTokens: Int
    let requestCount: Int
    let lastActiveAt: Date
    let primaryModel: String
}

struct AIUsageFiveHourBlock: Equatable, Sendable {
    let isActive: Bool
    let windowStart: Date?
    let windowResetAt: Date?
    let remainingSeconds: Int
    let elapsedProgress: Double          // 0.0 ... 1.0
    let blockTokens: Int
    let blockCostUSD: Double
    let blockRequests: Int
    let burnTokensPerMinute: Double
    let burnCostPerHourUSD: Double
    let activeToolNames: [String]
}

enum AIUsageRangeDays: Int, CaseIterable, Identifiable, Sendable {
    case seven = 7
    case fourteen = 14
    case thirty = 30

    var id: Int { rawValue }

    var shortLabel: String {
        switch self {
        case .seven: return "7 天"
        case .fourteen: return "14 天"
        case .thirty: return "30 天"
        }
    }

    var titlePrefix: String {
        "近 \(rawValue) 天"
    }
}

struct AIUsageSevenDayWindow: Equatable, Sendable {
    let isActive: Bool
    let windowStart: Date?
    let windowResetAt: Date?
    let remainingSeconds: Int
    let elapsedProgress: Double          // 0.0 ... 1.0（该 Agent 当前 7 天滚动窗口已过比例）
    let weekCostUSD: Double
    let weekTokens: Int
    let weekRequests: Int
    let dailyAverageCostUSD: Double
}

struct AIUsageTelemetrySnapshot: Equatable, Sendable {
    var lastScannedAt: Date? = nil
    var scannedFileCount: Int = 0
    var detectedTools: [AIUsageToolKind] = []

    var todayCostUSD: Double = 0
    var yesterdayCostUSD: Double = 0
    var todayTokens: Int = 0
    var todayRequests: Int = 0
    var todayInputTokens: Int = 0
    var todayOutputTokens: Int = 0
    var todayCacheReadTokens: Int = 0
    var todayCacheWriteTokens: Int = 0

    var weekCostUSD: Double = 0
    var weekTokens: Int = 0
    var weekRequests: Int = 0

    var rangeDays: Int = 14
    var rangeCostUSD: Double = 0
    var rangeTokens: Int = 0
    var rangeRequests: Int = 0

    var monthCostUSD: Double = 0
    var monthTokens: Int = 0

    /// 缓存命中率 = cacheRead / (input + cacheWrite + cacheRead)
    var cacheHitRate: Double = 0
    /// 今日因 Prompt 缓存节省的估算费用（相较于全量按普通 input 计费）
    var todayCacheSavedUSD: Double = 0

    var fiveHourBlock: AIUsageFiveHourBlock = AIUsageFiveHourBlock(
        isActive: false,
        windowStart: nil,
        windowResetAt: nil,
        remainingSeconds: 0,
        elapsedProgress: 0,
        blockTokens: 0,
        blockCostUSD: 0,
        blockRequests: 0,
        burnTokensPerMinute: 0,
        burnCostPerHourUSD: 0,
        activeToolNames: []
    )

    var sevenDayWindow: AIUsageSevenDayWindow = AIUsageSevenDayWindow(
        isActive: false,
        windowStart: nil,
        windowResetAt: nil,
        remainingSeconds: 0,
        elapsedProgress: 0,
        weekCostUSD: 0,
        weekTokens: 0,
        weekRequests: 0,
        dailyAverageCostUSD: 0
    )

    var dailySeries: [AIUsageDailyBucket] = []
    var modelBreakdown: [AIUsageModelSlice] = []
    var projectBreakdown: [AIUsageProjectSlice] = []

    var hasAnyData: Bool {
        weekRequests > 0 || rangeRequests > 0 || monthTokens > 0
    }
}

enum AIUsagePeriodFilter: String, CaseIterable, Identifiable, Sendable {
    case today = "今日"
    case sevenDays = "近 7 天"
    case thirtyDays = "近 30 天"

    var id: String { rawValue }
}

// MARK: - Official Public Pricing Table (USD per 1M tokens · 仅用于本地费用估算)

struct AIModelUnitPricing: Sendable {
    let inputPerM: Double
    let outputPerM: Double
    let cacheWritePerM: Double
    let cacheReadPerM: Double
}

enum AIModelPricingCatalog {
    static func pricing(for model: String) -> AIModelUnitPricing {
        let m = model.lowercased()

        // Anthropic Claude 系列
        if m.contains("opus-4-5") || m.contains("opus-4-6") || m.contains("opus-4.5") || m.contains("opus-4.6") {
            return AIModelUnitPricing(inputPerM: 5.0, outputPerM: 25.0, cacheWritePerM: 6.25, cacheReadPerM: 0.50)
        }
        if m.contains("opus") {
            return AIModelUnitPricing(inputPerM: 15.0, outputPerM: 75.0, cacheWritePerM: 18.75, cacheReadPerM: 1.50)
        }
        if m.contains("haiku-4-5") || m.contains("haiku-4.5") {
            return AIModelUnitPricing(inputPerM: 1.0, outputPerM: 5.0, cacheWritePerM: 1.25, cacheReadPerM: 0.10)
        }
        if m.contains("haiku") {
            return AIModelUnitPricing(inputPerM: 0.80, outputPerM: 4.0, cacheWritePerM: 1.00, cacheReadPerM: 0.08)
        }
        if m.contains("sonnet") || m.contains("claude") {
            return AIModelUnitPricing(inputPerM: 3.0, outputPerM: 15.0, cacheWritePerM: 3.75, cacheReadPerM: 0.30)
        }

        // OpenAI / Codex 系列
        if m.contains("gpt-5") || m.contains("codex") {
            if m.contains("mini") {
                return AIModelUnitPricing(inputPerM: 0.25, outputPerM: 2.0, cacheWritePerM: 0.25, cacheReadPerM: 0.025)
            }
            return AIModelUnitPricing(inputPerM: 1.25, outputPerM: 10.0, cacheWritePerM: 1.25, cacheReadPerM: 0.125)
        }
        if m.contains("o3-mini") || m.contains("o4-mini") || m.contains("o1-mini") {
            return AIModelUnitPricing(inputPerM: 1.10, outputPerM: 4.40, cacheWritePerM: 1.10, cacheReadPerM: 0.275)
        }
        if m.contains("o1") {
            return AIModelUnitPricing(inputPerM: 15.0, outputPerM: 60.0, cacheWritePerM: 15.0, cacheReadPerM: 7.50)
        }
        if m.contains("o3") {
            return AIModelUnitPricing(inputPerM: 2.0, outputPerM: 8.0, cacheWritePerM: 2.0, cacheReadPerM: 0.50)
        }
        if m.contains("gpt-4.1-mini") || m.contains("gpt-4o-mini") {
            return AIModelUnitPricing(inputPerM: 0.40, outputPerM: 1.60, cacheWritePerM: 0.40, cacheReadPerM: 0.10)
        }
        if m.contains("gpt-4.1") {
            return AIModelUnitPricing(inputPerM: 2.0, outputPerM: 8.0, cacheWritePerM: 2.0, cacheReadPerM: 0.50)
        }
        if m.contains("gpt-4") {
            return AIModelUnitPricing(inputPerM: 2.50, outputPerM: 10.0, cacheWritePerM: 2.50, cacheReadPerM: 1.25)
        }

        // Gemini / Antigravity 系列
        if m.contains("gemini") || m.contains("neon") || m.contains("antigravity") {
            if m.contains("flash") || m.contains("lite") {
                return AIModelUnitPricing(inputPerM: 0.15, outputPerM: 0.60, cacheWritePerM: 0.15, cacheReadPerM: 0.0375)
            }
            return AIModelUnitPricing(inputPerM: 1.25, outputPerM: 10.0, cacheWritePerM: 1.25, cacheReadPerM: 0.3125)
        }

        // xAI Grok 系列
        if m.contains("grok") {
            if m.contains("mini") || m.contains("fast") {
                return AIModelUnitPricing(inputPerM: 0.30, outputPerM: 0.50, cacheWritePerM: 0.30, cacheReadPerM: 0.075)
            }
            return AIModelUnitPricing(inputPerM: 3.0, outputPerM: 15.0, cacheWritePerM: 3.0, cacheReadPerM: 0.75)
        }

        // 未知模型兜底（按主流 Sonnet 级别估算）
        return AIModelUnitPricing(inputPerM: 3.0, outputPerM: 15.0, cacheWritePerM: 3.75, cacheReadPerM: 0.30)
    }

    static func estimateCostUSD(
        model: String,
        inputTokens: Int,
        outputTokens: Int,
        cacheWriteTokens: Int,
        cacheReadTokens: Int
    ) -> Double {
        let p = pricing(for: model)
        let inCost = Double(max(0, inputTokens)) * p.inputPerM / 1_000_000.0
        let outCost = Double(max(0, outputTokens)) * p.outputPerM / 1_000_000.0
        let cwCost = Double(max(0, cacheWriteTokens)) * p.cacheWritePerM / 1_000_000.0
        let crCost = Double(max(0, cacheReadTokens)) * p.cacheReadPerM / 1_000_000.0
        return inCost + outCost + cwCost + crCost
    }

    static func shortModelDisplayName(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "anthropic/", with: "")
            .replacingOccurrences(of: "openai/", with: "")
        // 去除尾部 8 位日期戳（如 -20250929）让 UI 更清爽
        if let rx = try? NSRegularExpression(pattern: #"-\d{8}$"#, options: []) {
            let range = NSRange(cleaned.startIndex..., in: cleaned)
            return rx.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "")
        }
        return cleaned.isEmpty ? "unknown" : cleaned
    }
}

// MARK: - Main Telemetry Service (Background Cached Incremental Scanner)

@MainActor
final class AIUsageTelemetryService: ObservableObject {
    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "nm.aiguard.usage.enabled")
            if isEnabled {
                refreshNow(force: true)
            } else {
                snapshot = AIUsageTelemetrySnapshot()
                perToolSnapshots = [:]
                lastRawRecords = []
                lastScanDate = nil
            }
        }
    }
    @Published var isScanning: Bool = false
    @Published var selectedFilter: AIUsageToolFilter = .all
    @Published var selectedRange: AIUsageRangeDays {
        didSet {
            UserDefaults.standard.set(selectedRange.rawValue, forKey: "nm.aiguard.usage.rangeDays")
            recomputeForCurrentRange()
        }
    }
    @Published var snapshot: AIUsageTelemetrySnapshot = AIUsageTelemetrySnapshot()
    @Published var perToolSnapshots: [AIUsageToolKind: AIUsageTelemetrySnapshot] = [:]

    private var lastRawRecords: [AIUsageRecord] = []
    private var lastFileCount: Int = 0
    private var lastFileCountByTool: [AIUsageToolKind: Int] = [:]
    private var lastDetectedTools: [AIUsageToolKind] = []
    private var lastScanDate: Date? = nil

    var activeSnapshot: AIUsageTelemetrySnapshot {
        switch selectedFilter {
        case .all:
            return snapshot
        case .tool(let kind):
            return perToolSnapshots[kind] ?? AIUsageTelemetrySnapshot(
                lastScannedAt: snapshot.lastScannedAt,
                scannedFileCount: 0,
                detectedTools: snapshot.detectedTools
            )
        }
    }

    private let scanQueue = DispatchQueue(label: "com.local.netmeter.aiusage.scanner", qos: .utility)
    private var scanGeneration: UInt64 = 0
    private var lastScanTimestamp: TimeInterval = 0

    // 文件级增量缓存（key = path, value = (mtime, size, parsedRecords)）
    private final class FileCacheBox: @unchecked Sendable {
        struct Entry {
            let mtime: TimeInterval
            let size: Int64
            let records: [AIUsageRecord]
        }
        var cache: [String: Entry] = [:]
    }
    private let cacheBox = FileCacheBox()

    init() {
        self.isEnabled = (UserDefaults.standard.object(forKey: "nm.aiguard.usage.enabled") as? Bool) ?? true
        let savedDays = UserDefaults.standard.integer(forKey: "nm.aiguard.usage.rangeDays")
        self.selectedRange = AIUsageRangeDays(rawValue: savedDays) ?? .fourteen
    }

    private func recomputeForCurrentRange() {
        guard let scanDate = lastScanDate else { return }
        let days = selectedRange.rawValue
        let records = lastRawRecords
        let fileCount = lastFileCount
        let fileCountByTool = lastFileCountByTool
        let detectedTools = lastDetectedTools

        let aggregated = Self.aggregateSnapshot(
            records: records,
            scannedFileCount: fileCount,
            detectedTools: detectedTools,
            rangeDays: days,
            now: scanDate
        )
        var byTool: [AIUsageToolKind: AIUsageTelemetrySnapshot] = [:]
        for kind in AIUsageToolKind.allCases {
            let toolRecs = records.filter { $0.tool == kind }
            byTool[kind] = Self.aggregateSnapshot(
                records: toolRecs,
                scannedFileCount: fileCountByTool[kind] ?? 0,
                detectedTools: detectedTools,
                rangeDays: days,
                now: scanDate
            )
        }
        snapshot = aggregated
        perToolSnapshots = byTool
    }

    func refreshIfNeeded(minIntervalSeconds: TimeInterval = 45) {
        guard isEnabled else { return }
        let now = Date().timeIntervalSince1970
        if snapshot.lastScannedAt != nil && (now - lastScanTimestamp) < minIntervalSeconds {
            return
        }
        refreshNow(force: false)
    }

    func refreshNow(force: Bool = true) {
        guard isEnabled else { return }
        if isScanning && !force { return }

        scanGeneration &+= 1
        let gen = scanGeneration
        isScanning = true
        lastScanTimestamp = Date().timeIntervalSince1970

        let box = cacheBox
        let targetDays = selectedRange.rawValue

        scanQueue.async { [weak self] in
            let now = Date()
            let (records, fileCount, fileCountByTool, detectedTools) = Self.scanLocalAILogsSync(
                now: now,
                cacheBox: box
            )
            let aggregated = Self.aggregateSnapshot(
                records: records,
                scannedFileCount: fileCount,
                detectedTools: detectedTools,
                rangeDays: targetDays,
                now: now
            )
            var byTool: [AIUsageToolKind: AIUsageTelemetrySnapshot] = [:]
            for kind in AIUsageToolKind.allCases {
                let toolRecs = records.filter { $0.tool == kind }
                byTool[kind] = Self.aggregateSnapshot(
                    records: toolRecs,
                    scannedFileCount: fileCountByTool[kind] ?? 0,
                    detectedTools: detectedTools,
                    rangeDays: targetDays,
                    now: now
                )
            }
            DispatchQueue.main.async {
                guard let self, self.scanGeneration == gen, self.isEnabled else { return }
                self.lastRawRecords = records
                self.lastFileCount = fileCount
                self.lastFileCountByTool = fileCountByTool
                self.lastDetectedTools = detectedTools
                self.lastScanDate = now
                self.snapshot = aggregated
                self.perToolSnapshots = byTool
                self.isScanning = false
            }
        }
    }

    func clearCacheAndReset() {
        scanGeneration &+= 1
        isScanning = false
        let box = cacheBox
        scanQueue.async {
            box.cache.removeAll()
        }
        lastRawRecords = []
        lastFileCount = 0
        lastFileCountByTool = [:]
        lastDetectedTools = []
        lastScanDate = nil
        snapshot = AIUsageTelemetrySnapshot()
        perToolSnapshots = [:]
    }

    // MARK: - Background File Discovery & Parsing

    private nonisolated static func scanLocalAILogsSync(
        now: Date,
        cacheBox: FileCacheBox
    ) -> (records: [AIUsageRecord], fileCount: Int, fileCountByTool: [AIUsageToolKind: Int], detectedTools: [AIUsageToolKind]) {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let cutoff30d = now.addingTimeInterval(-31 * 86_400)

        let antigravityBrainRoots = [
            "\(home)/.gemini/antigravity-cli/brain",
            "\(home)/.gemini/antigravity/brain"
        ]
        let claudeRoots = [
            "\(home)/.claude/projects",
            "\(home)/.config/claude/projects"
        ]
        let codexRoots = [
            "\(home)/.codex/sessions",
            "\(home)/.codex/archived_sessions"
        ]
        let grokRoots = [
            "\(home)/.grok",
            "\(home)/.config/grok"
        ]
        let openCodeRoots = [
            "\(home)/.local/share/opencode/storage/message"
        ]

        var filesToScan: [(url: URL, tool: AIUsageToolKind, mtime: TimeInterval, size: Int64)] = []
        var fileCountByTool: [AIUsageToolKind: Int] = [:]
        var detectedToolSet = Set<AIUsageToolKind>()

        func appendCandidate(url: URL, tool: AIUsageToolKind) {
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
                  vals.isRegularFile == true else { return }
            let mtimeDate = vals.contentModificationDate ?? Date.distantPast
            guard mtimeDate >= cutoff30d else { return }
            let size = Int64(vals.fileSize ?? 0)
            guard size > 0 && size <= 80 * 1024 * 1024 else { return }
            detectedToolSet.insert(tool)
            fileCountByTool[tool, default: 0] += 1
            filesToScan.append((url, tool, mtimeDate.timeIntervalSince1970, size))
        }

        // Antigravity: 直接定位 <brain>/<conversation-id>/.system_generated/logs/transcript.jsonl（不跳过隐藏目录 .system_generated）
        for brainRoot in antigravityBrainRoots where fm.fileExists(atPath: brainRoot) {
            let brainURL = URL(fileURLWithPath: brainRoot, isDirectory: true)
            if let convDirs = try? fm.contentsOfDirectory(at: brainURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for convDir in convDirs {
                    let transcriptURL = convDir
                        .appendingPathComponent(".system_generated", isDirectory: true)
                        .appendingPathComponent("logs", isDirectory: true)
                        .appendingPathComponent("transcript.jsonl", isDirectory: false)
                    if fm.fileExists(atPath: transcriptURL.path) {
                        appendCandidate(url: transcriptURL, tool: .antigravity)
                    }
                }
            }
        }

        func discover(roots: [String], tool: AIUsageToolKind, exts: Set<String>, requiredSubpath: String? = nil) {
            for root in roots where fm.fileExists(atPath: root) {
                let rootURL = URL(fileURLWithPath: root, isDirectory: true)
                guard let enumerator = fm.enumerator(
                    at: rootURL,
                    includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for case let fileURL as URL in enumerator {
                    guard exts.contains(fileURL.pathExtension.lowercased()) else { continue }
                    if let sub = requiredSubpath, !fileURL.path.contains(sub) { continue }
                    appendCandidate(url: fileURL, tool: tool)
                }
            }
        }

        // Grok CLI: 优先精准扫描 ~/.grok/sessions/**/updates.jsonl（单文件含完整 turn_completed 统计）
        for grokRoot in grokRoots where fm.fileExists(atPath: grokRoot) {
            let rootURL = URL(fileURLWithPath: grokRoot, isDirectory: true)
            guard let enumerator = fm.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let fileURL as URL in enumerator {
                let name = fileURL.lastPathComponent.lowercased()
                guard name == "updates.jsonl" || (fileURL.pathExtension.lowercased() == "jsonl" && !fileURL.path.contains("/downloads/")) else {
                    continue
                }
                appendCandidate(url: fileURL, tool: .grok)
            }
        }

        // 预加载 Antigravity 会话真实标题与工作区名（只读 immutable SQLite，零锁冲突）
        let agyMetaMap = loadAntigravityConversationTitles(home: home)

        discover(roots: claudeRoots, tool: .claudeCode, exts: ["jsonl"])
        discover(roots: codexRoots, tool: .codex, exts: ["jsonl"])
        discover(roots: openCodeRoots, tool: .openCode, exts: ["json"])

        var activePaths = Set<String>()
        var allRecords: [AIUsageRecord] = []
        var dedupeIndexByKey: [String: Int] = [:]

        for item in filesToScan {
            let path = item.url.path
            activePaths.insert(path)

            let parsed: [AIUsageRecord]
            if let cached = cacheBox.cache[path],
               abs(cached.mtime - item.mtime) < 0.001,
               cached.size == item.size {
                parsed = cached.records
            } else {
                switch item.tool {
                case .antigravity:
                    parsed = parseAntigravityTranscriptFile(at: item.url, metaMap: agyMetaMap, cutoff: cutoff30d)
                case .claudeCode:
                    parsed = parseClaudeJSONLFile(at: item.url, cutoff: cutoff30d)
                case .codex:
                    parsed = parseCodexJSONLFile(at: item.url, cutoff: cutoff30d)
                case .grok:
                    parsed = parseGrokLogFile(at: item.url, cutoff: cutoff30d)
                case .openCode:
                    parsed = parseOpenCodeMessageJSONFile(at: item.url, cutoff: cutoff30d)
                }
                cacheBox.cache[path] = FileCacheBox.Entry(mtime: item.mtime, size: item.size, records: parsed)
            }

            // 同 dedupeKey（如 Claude Code 流式多次写入同一 msgId:reqId）保留 token 更完整的末条记录，避免偏小低估
            for rec in parsed {
                if let existingIdx = dedupeIndexByKey[rec.dedupeKey] {
                    if rec.totalTokens >= allRecords[existingIdx].totalTokens {
                        allRecords[existingIdx] = rec
                    }
                } else {
                    dedupeIndexByKey[rec.dedupeKey] = allRecords.count
                    allRecords.append(rec)
                }
            }
        }

        // 清理已删除或过期文件的缓存项
        cacheBox.cache = cacheBox.cache.filter { activePaths.contains($0.key) }

        return (allRecords, filesToScan.count, fileCountByTool, Array(detectedToolSet).sorted(by: { $0.rawValue < $1.rawValue }))
    }

    // MARK: - Claude Code JSONL Parser (Testable Pure Static Core)

    nonisolated static func parseClaudeJSONLFile(at url: URL, cutoff: Date) -> [AIUsageRecord] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let content = String(data: data, encoding: .utf8) else {
            return []
        }
        let fallbackAlias = projectAliasFromClaudeFolder(url.deletingLastPathComponent().lastPathComponent)
        return parseClaudeJSONLText(content, fallbackProjectAlias: fallbackAlias, cutoff: cutoff)
    }

    nonisolated static func parseClaudeJSONLText(
        _ content: String,
        fallbackProjectAlias: String = "默认工作区",
        cutoff: Date = .distantPast
    ) -> [AIUsageRecord] {
        var results: [AIUsageRecord] = []
        let lines = content.split(separator: "\n", omittingEmptySubsequences: true)

        for (lineIdx, rawLine) in lines.enumerated() {
            // 快速预筛：跳过不含 usage 的行，大幅降低 JSON 解析开销
            guard rawLine.contains("\"usage\"") else { continue }
            guard let lineData = rawLine.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }

            guard let tsString = obj["timestamp"] as? String,
                  let ts = parseISO8601Date(tsString),
                  ts >= cutoff else {
                continue
            }

            let msg = obj["message"] as? [String: Any]
            guard let usage = (msg?["usage"] as? [String: Any]) ?? (obj["usage"] as? [String: Any]) else {
                continue
            }

            let inputTok = (usage["input_tokens"] as? Int) ?? 0
            let outputTok = (usage["output_tokens"] as? Int) ?? 0
            let cacheWriteTok = (usage["cache_creation_input_tokens"] as? Int) ?? 0
            let cacheReadTok = (usage["cache_read_input_tokens"] as? Int) ?? 0
            guard (inputTok + outputTok + cacheWriteTok + cacheReadTok) > 0 else { continue }

            let model = (msg?["model"] as? String) ?? (obj["model"] as? String) ?? "claude-sonnet"
            if model == "<synthetic>" { continue }

            let cwd = (obj["cwd"] as? String) ?? ""
            let alias = cwd.isEmpty ? fallbackProjectAlias : projectAliasFromPath(cwd)

            let msgId = (msg?["id"] as? String) ?? ""
            let reqId = (obj["requestId"] as? String) ?? ""
            let dedupeKey: String = {
                if !msgId.isEmpty && !reqId.isEmpty {
                    return "claude:\(msgId):\(reqId)"
                }
                if !reqId.isEmpty {
                    return "claude:req:\(reqId)"
                }
                return "claude:\(tsString):\(lineIdx):\(inputTok):\(outputTok)"
            }()

            let directCost = (obj["costUSD"] as? Double)
            let cost = (directCost != nil && directCost! > 0)
                ? directCost!
                : AIModelPricingCatalog.estimateCostUSD(
                    model: model,
                    inputTokens: inputTok,
                    outputTokens: outputTok,
                    cacheWriteTokens: cacheWriteTok,
                    cacheReadTokens: cacheReadTok
                )

            results.append(AIUsageRecord(
                dedupeKey: dedupeKey,
                tool: .claudeCode,
                timestamp: ts,
                model: model,
                projectAlias: alias,
                inputTokens: inputTok,
                outputTokens: outputTok,
                cacheWriteTokens: cacheWriteTok,
                cacheReadTokens: cacheReadTok,
                costUSD: cost
            ))
        }
        return results
    }

    // MARK: - Codex CLI JSONL Parser (Testable Pure Static Core)

    nonisolated static func parseCodexJSONLFile(at url: URL, cutoff: Date) -> [AIUsageRecord] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let content = String(data: data, encoding: .utf8) else {
            return []
        }
        return parseCodexJSONLText(content, sessionFallbackId: url.deletingPathExtension().lastPathComponent, cutoff: cutoff)
    }

    nonisolated static func parseCodexJSONLText(
        _ content: String,
        sessionFallbackId: String = "codex",
        cutoff: Date = .distantPast
    ) -> [AIUsageRecord] {
        var results: [AIUsageRecord] = []
        var currentProject = "Codex 工作区"
        var currentModel = "gpt-5-codex"
        var prevTotalInput = 0
        var prevTotalCached = 0
        var prevTotalOutput = 0

        let lines = content.split(separator: "\n", omittingEmptySubsequences: true)
        for (lineIdx, rawLine) in lines.enumerated() {
            guard rawLine.contains("session_meta") || rawLine.contains("turn_context") || rawLine.contains("token_count") else {
                continue
            }
            guard let lineData = rawLine.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }

            let lineType = (obj["type"] as? String) ?? ""
            let payload = obj["payload"] as? [String: Any]

            if lineType == "session_meta", let cwd = payload?["cwd"] as? String, !cwd.isEmpty {
                currentProject = projectAliasFromPath(cwd)
                continue
            }
            if lineType == "turn_context", let model = payload?["model"] as? String, !model.isEmpty {
                currentModel = model
                continue
            }

            guard lineType == "event_msg",
                  (payload?["type"] as? String) == "token_count",
                  let info = payload?["info"] as? [String: Any],
                  let tsString = obj["timestamp"] as? String,
                  let ts = parseISO8601Date(tsString) else {
                continue
            }

            var inTok = 0
            var cachedTok = 0
            var outTok = 0

            // 优先以 total_token_usage 增量去重（即便在 cutoff 之前也要先推进基线，彻底杜绝 Codex 重复 token_count 事件双倍计费与跨窗虚高）
            if let total = info["total_token_usage"] as? [String: Any] {
                let totIn = (total["input_tokens"] as? Int) ?? 0
                let totCached = (total["cached_input_tokens"] as? Int) ?? 0
                let totOut = (total["output_tokens"] as? Int) ?? 0
                let dIn = max(0, totIn - prevTotalInput)
                let dCached = max(0, totCached - prevTotalCached)
                let dOut = max(0, totOut - prevTotalOutput)
                prevTotalInput = max(prevTotalInput, totIn)
                prevTotalCached = max(prevTotalCached, totCached)
                prevTotalOutput = max(prevTotalOutput, totOut)
                guard ts >= cutoff else { continue }
                inTok = max(0, dIn - dCached)
                cachedTok = dCached
                outTok = dOut
            } else if let last = info["last_token_usage"] as? [String: Any] {
                guard ts >= cutoff else { continue }
                let rawInput = (last["input_tokens"] as? Int) ?? 0
                cachedTok = (last["cached_input_tokens"] as? Int) ?? 0
                inTok = max(0, rawInput - cachedTok)
                outTok = (last["output_tokens"] as? Int) ?? 0
            } else {
                continue
            }

            guard (inTok + cachedTok + outTok) > 0 else { continue }

            let cost = AIModelPricingCatalog.estimateCostUSD(
                model: currentModel,
                inputTokens: inTok,
                outputTokens: outTok,
                cacheWriteTokens: 0,
                cacheReadTokens: cachedTok
            )

            results.append(AIUsageRecord(
                dedupeKey: "codex:\(sessionFallbackId):\(tsString):\(lineIdx)",
                tool: .codex,
                timestamp: ts,
                model: currentModel,
                projectAlias: currentProject,
                inputTokens: inTok,
                outputTokens: outTok,
                cacheWriteTokens: 0,
                cacheReadTokens: cachedTok,
                costUSD: cost
            ))
        }
        return results
    }

    // MARK: - Gemini CLI Session JSON Parser (~/.gemini/tmp/*/chats/*.json)

    nonisolated static func parseGeminiSessionJSONFile(at url: URL, cutoff: Date) -> [AIUsageRecord] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        let fallbackAlias = url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
        return parseGeminiSessionJSONData(data, fallbackProjectAlias: fallbackAlias.isEmpty ? "Gemini 工作区" : fallbackAlias, cutoff: cutoff)
    }

    nonisolated static func parseGeminiSessionJSONData(
        _ data: Data,
        fallbackProjectAlias: String = "Gemini 工作区",
        cutoff: Date = .distantPast
    ) -> [AIUsageRecord] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let messages = root["messages"] as? [[String: Any]] else {
            return []
        }
        let sessionId = (root["sessionId"] as? String) ?? "gemini"
        var results: [AIUsageRecord] = []

        for (idx, msg) in messages.enumerated() {
            guard let tokens = msg["tokens"] as? [String: Any] else { continue }
            guard let tsString = msg["timestamp"] as? String,
                  let ts = parseISO8601Date(tsString),
                  ts >= cutoff else {
                continue
            }

            let rawInput = (tokens["input"] as? Int) ?? 0
            let cached = (tokens["cached"] as? Int) ?? 0
            let output = ((tokens["output"] as? Int) ?? 0) + ((tokens["thoughts"] as? Int) ?? 0)
            let input = max(0, rawInput - cached)
            guard (input + cached + output) > 0 else { continue }

            let model = (msg["model"] as? String) ?? "gemini-2.5-pro"
            let msgId = (msg["id"] as? String) ?? "\(idx)"
            let cost = AIModelPricingCatalog.estimateCostUSD(
                model: model,
                inputTokens: input,
                outputTokens: output,
                cacheWriteTokens: 0,
                cacheReadTokens: cached
            )

            results.append(AIUsageRecord(
                dedupeKey: "gemini:\(sessionId):\(msgId)",
                tool: .antigravity,
                timestamp: ts,
                model: model,
                projectAlias: fallbackProjectAlias,
                inputTokens: input,
                outputTokens: output,
                cacheWriteTokens: 0,
                cacheReadTokens: cached,
                costUSD: cost
            ))
        }
        return results
    }

    // MARK: - OpenCode Message JSON Parser (~/.local/share/opencode/storage/message/**/*.json)

    nonisolated static func parseOpenCodeMessageJSONFile(at url: URL, cutoff: Date) -> [AIUsageRecord] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        return parseOpenCodeMessageJSONData(data, fallbackId: url.deletingPathExtension().lastPathComponent, cutoff: cutoff)
    }

    nonisolated static func parseOpenCodeMessageJSONData(
        _ data: Data,
        fallbackId: String = "opencode",
        cutoff: Date = .distantPast
    ) -> [AIUsageRecord] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = obj["tokens"] as? [String: Any] else {
            return []
        }

        let input = (tokens["input"] as? Int) ?? 0
        let output = ((tokens["output"] as? Int) ?? 0) + ((tokens["reasoning"] as? Int) ?? 0)
        let cacheObj = tokens["cache"] as? [String: Any]
        let cacheRead = (cacheObj?["read"] as? Int) ?? 0
        let cacheWrite = (cacheObj?["write"] as? Int) ?? 0
        guard (input + output + cacheRead + cacheWrite) > 0 else { return [] }

        let parsedTs: Date? = {
            if let timeObj = obj["time"] as? [String: Any], let created = timeObj["created"] as? Double {
                let sec = created > 10_000_000_000 ? (created / 1000.0) : created
                return Date(timeIntervalSince1970: sec)
            }
            if let tsStr = obj["timestamp"] as? String, let d = parseISO8601Date(tsStr) {
                return d
            }
            return nil
        }()
        guard let ts = parsedTs, ts >= cutoff else { return [] }

        let model = (obj["modelID"] as? String) ?? (obj["model"] as? String) ?? "claude-sonnet"
        let msgId = (obj["id"] as? String) ?? fallbackId
        let pathObj = obj["path"] as? [String: Any]
        let cwd = (pathObj?["cwd"] as? String) ?? (obj["cwd"] as? String) ?? ""
        let alias = cwd.isEmpty ? "OpenCode 工作区" : projectAliasFromPath(cwd)

        let directCost = (obj["cost"] as? Double)
        let cost = (directCost != nil && directCost! > 0)
            ? directCost!
            : AIModelPricingCatalog.estimateCostUSD(
                model: model,
                inputTokens: input,
                outputTokens: output,
                cacheWriteTokens: cacheWrite,
                cacheReadTokens: cacheRead
            )

        return [AIUsageRecord(
            dedupeKey: "opencode:\(msgId)",
            tool: .openCode,
            timestamp: ts,
            model: model,
            projectAlias: alias,
            inputTokens: input,
            outputTokens: output,
            cacheWriteTokens: cacheWrite,
            cacheReadTokens: cacheRead,
            costUSD: cost
        )]
    }

    // MARK: - Antigravity Conversation Title Lookup (Read-Only Immutable SQLite)

    private nonisolated static func loadAntigravityConversationTitles(home: String) -> [String: String] {
        let dbPaths = [
            "\(home)/.gemini/antigravity-cli/conversation_summaries.db",
            "\(home)/.gemini/antigravity/conversation_summaries.db"
        ]
        var result: [String: String] = [:]
        for path in dbPaths where FileManager.default.fileExists(atPath: path) {
            let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
            let uri = "file:\(encoded)?mode=ro&immutable=1"
            var db: OpaquePointer?
            guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK, let db else {
                continue
            }
            defer { sqlite3_close(db) }

            let sql = "SELECT conversation_id, title, workspace_uris FROM conversation_summaries;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
            defer { sqlite3_finalize(stmt) }

            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idPtr = sqlite3_column_text(stmt, 0) else { continue }
                let convId = String(cString: idPtr)
                let rawTitle = sqlite3_column_text(stmt, 1).map { String(cString: $0) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let rawURIs = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""

                let wsName = extractWorkspaceBasename(from: rawURIs)
                if !rawTitle.isEmpty {
                    let cleanTitle = rawTitle.count > 28 ? String(rawTitle.prefix(27)) + "…" : rawTitle
                    result[convId] = wsName.isEmpty ? cleanTitle : "\(wsName) · \(cleanTitle)"
                } else if !wsName.isEmpty {
                    result[convId] = wsName
                }
            }
        }
        return result
    }

    private nonisolated static func extractWorkspaceBasename(from rawURIs: String) -> String {
        let trimmed = rawURIs.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        // 可能是 JSON 数组 ["file:///Users/.../NetMeter"] 或逗号分隔 URI
        if let data = trimmed.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [String],
           let first = arr.first,
           let url = URL(string: first) {
            let base = url.lastPathComponent
            if !base.isEmpty && base != "/" { return base }
        }
        if let url = URL(string: trimmed.components(separatedBy: ",").first ?? "") {
            let base = url.lastPathComponent
            if !base.isEmpty && base != "/" { return base }
        }
        return ""
    }

    // MARK: - Antigravity Transcript JSONL Parser (~/.gemini/antigravity-cli/brain/<id>/.system_generated/logs/transcript.jsonl)

    nonisolated static func parseAntigravityTranscriptFile(
        at url: URL,
        metaMap: [String: String] = [:],
        cutoff: Date
    ) -> [AIUsageRecord] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let content = String(data: data, encoding: .utf8) else {
            return []
        }
        // 路径结构: .../brain/<conv-id>/.system_generated/logs/transcript.jsonl
        let convId = url
            .deletingLastPathComponent() // logs
            .deletingLastPathComponent() // .system_generated
            .deletingLastPathComponent() // <conv-id>
            .lastPathComponent
        let shortId = convId.isEmpty ? "session" : String(convId.prefix(8))
        let displayTitle = metaMap[convId] ?? "Antigravity (\(shortId))"
        return parseAntigravityTranscriptText(
            content,
            conversationShortId: shortId,
            displayTitle: displayTitle,
            cutoff: cutoff
        )
    }

    nonisolated static func parseAntigravityTranscriptText(
        _ content: String,
        conversationShortId: String = "session",
        displayTitle: String? = nil,
        cutoff: Date = .distantPast
    ) -> [AIUsageRecord] {
        var results: [AIUsageRecord] = []
        let lines = content.split(separator: "\n", omittingEmptySubsequences: true)
        let resolvedAlias = (displayTitle?.isEmpty == false) ? displayTitle! : "Antigravity (\(conversationShortId))"

        for (lineIdx, rawLine) in lines.enumerated() {
            // 快速预筛：仅解析包含数值 token 统计的步骤，完全跳过对话正文
            guard rawLine.contains("\"input_tokens\"") || rawLine.contains("\"output_tokens\"") else { continue }
            guard let lineData = rawLine.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }

            let tsString = (obj["created_at"] as? String) ?? (obj["timestamp"] as? String) ?? ""
            guard let ts = parseISO8601Date(tsString), ts >= cutoff else { continue }

            let inputTok = (obj["input_tokens"] as? Int) ?? 0
            let cacheReadTok = (obj["cache_read_tokens"] as? Int) ?? 0
            let cacheWriteTok = (obj["cache_write_tokens"] as? Int) ?? 0
            let outputTok = (obj["output_tokens"] as? Int) ?? 0
            guard (inputTok + cacheReadTok + cacheWriteTok + outputTok) > 0 else { continue }

            let model = (obj["model"] as? String) ?? "gemini-pro"
            let stepIdx = (obj["step_index"] as? Int) ?? lineIdx
            let cost = AIModelPricingCatalog.estimateCostUSD(
                model: model,
                inputTokens: inputTok,
                outputTokens: outputTok,
                cacheWriteTokens: cacheWriteTok,
                cacheReadTokens: cacheReadTok
            )

            results.append(AIUsageRecord(
                dedupeKey: "antigravity:\(conversationShortId):\(stepIdx):\(tsString)",
                tool: .antigravity,
                timestamp: ts,
                model: model,
                projectAlias: resolvedAlias,
                inputTokens: inputTok,
                outputTokens: outputTok,
                cacheWriteTokens: cacheWriteTok,
                cacheReadTokens: cacheReadTok,
                costUSD: cost
            ))
        }
        return results
    }

    // MARK: - Grok CLI Log Parser (~/.grok/sessions/**/updates.jsonl + summary.json)

    nonisolated static func parseGrokLogFile(at url: URL, cutoff: Date) -> [AIUsageRecord] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let content = String(data: data, encoding: .utf8) else {
            return []
        }

        // 尝试读取同目录 summary.json 获取项目名与会话标题（仅读 git_root_dir / generated_title / current_model_id）
        var sessionAlias = "Grok CLI"
        var defaultModel = "grok-3"
        let summaryURL = url.deletingLastPathComponent().appendingPathComponent("summary.json")
        if let sData = try? Data(contentsOf: summaryURL),
           let sObj = try? JSONSerialization.jsonObject(with: sData) as? [String: Any] {
            if let m = sObj["current_model_id"] as? String, !m.isEmpty {
                defaultModel = m
            }
            let gitRoot = (sObj["git_root_dir"] as? String) ?? ""
            let wsBase = gitRoot.isEmpty ? "" : projectAliasFromPath(gitRoot)
            let genTitle = ((sObj["generated_title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !genTitle.isEmpty {
                let shortT = genTitle.count > 26 ? String(genTitle.prefix(25)) + "…" : genTitle
                sessionAlias = wsBase.isEmpty ? shortT : "\(wsBase) · \(shortT)"
            } else if !wsBase.isEmpty {
                sessionAlias = wsBase
            }
        }

        let sessionId = url.deletingLastPathComponent().lastPathComponent
        return parseGrokLogText(
            content,
            fileId: sessionId.isEmpty ? url.deletingPathExtension().lastPathComponent : sessionId,
            defaultModel: defaultModel,
            defaultProjectAlias: sessionAlias,
            cutoff: cutoff
        )
    }

    nonisolated static func parseGrokLogText(
        _ content: String,
        fileId: String = "grok",
        defaultModel: String = "grok-3",
        defaultProjectAlias: String = "Grok CLI",
        cutoff: Date = .distantPast
    ) -> [AIUsageRecord] {
        var results: [AIUsageRecord] = []
        let lines = content.split(separator: "\n", omittingEmptySubsequences: true)

        for (lineIdx, rawLine) in lines.enumerated() {
            // 1. 优先匹配 Grok CLI updates.jsonl 的 turn_completed 事件（包含精确 modelUsage 与 costUsdTicks）
            if rawLine.contains("\"turn_completed\"") {
                guard let lineData = rawLine.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                      let params = obj["params"] as? [String: Any],
                      let update = params["update"] as? [String: Any],
                      (update["sessionUpdate"] as? String) == "turn_completed",
                      let usage = update["usage"] as? [String: Any] else {
                    continue
                }

                let tsString = (obj["timestamp"] as? String) ?? ""
                let ts: Date = {
                    if let d = parseISO8601Date(tsString) { return d }
                    if let meta = params["_meta"] as? [String: Any], let ms = meta["agentTimestampMs"] as? Double {
                        return Date(timeIntervalSince1970: ms / 1000.0)
                    }
                    return Date.distantPast
                }()
                guard ts >= cutoff else { continue }

                let promptId = (update["prompt_id"] as? String) ?? "\(lineIdx)"
                let sessionId = (params["sessionId"] as? String) ?? fileId

                if let modelUsage = usage["modelUsage"] as? [String: Any], !modelUsage.isEmpty {
                    for (modelName, rawVal) in modelUsage {
                        guard let mObj = rawVal as? [String: Any] else { continue }
                        let rawIn = (mObj["inputTokens"] as? Int) ?? 0
                        let cachedRead = (mObj["cachedReadTokens"] as? Int) ?? 0
                        let cacheCreate = (mObj["cacheCreationTokens"] as? Int) ?? 0
                        let outTok = (mObj["outputTokens"] as? Int) ?? 0
                        let inTok = max(0, rawIn - cachedRead)
                        guard (inTok + cachedRead + cacheCreate + outTok) > 0 else { continue }

                        let ticks = (mObj["costUsdTicks"] as? Double) ?? Double((mObj["costUsdTicks"] as? Int64) ?? 0)
                        let cost = ticks > 0
                            ? (ticks / 10_000_000_000.0)
                            : AIModelPricingCatalog.estimateCostUSD(
                                model: modelName,
                                inputTokens: inTok,
                                outputTokens: outTok,
                                cacheWriteTokens: cacheCreate,
                                cacheReadTokens: cachedRead
                            )

                        results.append(AIUsageRecord(
                            dedupeKey: "grok:\(sessionId):\(promptId):\(modelName)",
                            tool: .grok,
                            timestamp: ts,
                            model: modelName,
                            projectAlias: defaultProjectAlias,
                            inputTokens: inTok,
                            outputTokens: outTok,
                            cacheWriteTokens: cacheCreate,
                            cacheReadTokens: cachedRead,
                            costUSD: cost
                        ))
                    }
                } else {
                    let rawIn = (usage["inputTokens"] as? Int) ?? 0
                    let cachedRead = (usage["cachedReadTokens"] as? Int) ?? 0
                    let cacheCreate = (usage["cacheCreationTokens"] as? Int) ?? 0
                    let outTok = (usage["outputTokens"] as? Int) ?? 0
                    let inTok = max(0, rawIn - cachedRead)
                    guard (inTok + cachedRead + cacheCreate + outTok) > 0 else { continue }

                    let ticks = (usage["costUsdTicks"] as? Double) ?? Double((usage["costUsdTicks"] as? Int64) ?? 0)
                    let cost = ticks > 0
                        ? (ticks / 10_000_000_000.0)
                        : AIModelPricingCatalog.estimateCostUSD(
                            model: defaultModel,
                            inputTokens: inTok,
                            outputTokens: outTok,
                            cacheWriteTokens: cacheCreate,
                            cacheReadTokens: cachedRead
                        )

                    results.append(AIUsageRecord(
                        dedupeKey: "grok:\(sessionId):\(promptId)",
                        tool: .grok,
                        timestamp: ts,
                        model: defaultModel,
                        projectAlias: defaultProjectAlias,
                        inputTokens: inTok,
                        outputTokens: outTok,
                        cacheWriteTokens: cacheCreate,
                        cacheReadTokens: cachedRead,
                        costUSD: cost
                    ))
                }
                continue
            }

            // 2. 兼容通用 OpenAI/xAI JSONL 格式（如旧版 Grok CLI）
            guard rawLine.contains("\"prompt_tokens\"") || rawLine.contains("\"completion_tokens\"") else { continue }
            guard let lineData = rawLine.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }

            let usage = (obj["usage"] as? [String: Any]) ?? obj
            let promptTok = (usage["prompt_tokens"] as? Int) ?? (usage["input_tokens"] as? Int) ?? 0
            let cachedTok = ((usage["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int)
                ?? (usage["cached_input_tokens"] as? Int)
                ?? (usage["cache_read_tokens"] as? Int) ?? 0
            let outTok = (usage["completion_tokens"] as? Int) ?? (usage["output_tokens"] as? Int) ?? 0
            let inTok = max(0, promptTok - cachedTok)
            guard (inTok + cachedTok + outTok) > 0 else { continue }

            let tsString = (obj["timestamp"] as? String) ?? (obj["created_at"] as? String) ?? ""
            guard let ts = parseISO8601Date(tsString), ts >= cutoff else { continue }

            let model = (obj["model"] as? String) ?? defaultModel
            let cwd = (obj["cwd"] as? String) ?? ""
            let alias = cwd.isEmpty ? defaultProjectAlias : projectAliasFromPath(cwd)
            let cost = AIModelPricingCatalog.estimateCostUSD(
                model: model,
                inputTokens: inTok,
                outputTokens: outTok,
                cacheWriteTokens: 0,
                cacheReadTokens: cachedTok
            )

            results.append(AIUsageRecord(
                dedupeKey: "grok:\(fileId):\(lineIdx):\(tsString)",
                tool: .grok,
                timestamp: ts,
                model: model,
                projectAlias: alias,
                inputTokens: inTok,
                outputTokens: outTok,
                cacheWriteTokens: 0,
                cacheReadTokens: cachedTok,
                costUSD: cost
            ))
        }
        return results
    }

    // MARK: - Aggregation & 5-Hour Rolling Block Calculator (Pure Static & Testable)

    nonisolated static func aggregateSnapshot(
        records: [AIUsageRecord],
        scannedFileCount: Int,
        detectedTools: [AIUsageToolKind],
        rangeDays: Int = 14,
        now: Date = Date()
    ) -> AIUsageTelemetrySnapshot {
        let clampedDays = max(7, min(30, rangeDays))
        var snap = AIUsageTelemetrySnapshot()
        snap.lastScannedAt = now
        snap.scannedFileCount = scannedFileCount
        snap.detectedTools = detectedTools
        snap.rangeDays = clampedDays

        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: now)
        let startOfYesterday = cal.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday.addingTimeInterval(-86_400)
        let startOf7d = cal.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday.addingTimeInterval(-6 * 86_400)
        let startOfRange = cal.date(byAdding: .day, value: -(clampedDays - 1), to: startOfToday) ?? startOfToday.addingTimeInterval(-Double(clampedDays - 1) * 86_400)
        let startOf30d = cal.date(byAdding: .day, value: -29, to: startOfToday) ?? startOfToday.addingTimeInterval(-29 * 86_400)

        var dailyMap: [String: (date: Date, cost: Double, tokens: Int, input: Int, output: Int, cacheRead: Int, reqs: Int)] = [:]
        for offset in 0..<clampedDays {
            if let d = cal.date(byAdding: .day, value: -((clampedDays - 1) - offset), to: startOfToday) {
                let key = dayKey(for: d)
                dailyMap[key] = (d, 0, 0, 0, 0, 0, 0)
            }
        }

        struct ModelAgg {
            let tool: AIUsageToolKind
            let model: String
            var cost: Double = 0
            var tokens: Int = 0
            var reqs: Int = 0
        }
        struct ProjectAgg {
            let tool: AIUsageToolKind
            let alias: String
            var cost: Double = 0
            var tokens: Int = 0
            var reqs: Int = 0
            var lastActive: Date = .distantPast
            var modelCounts: [String: Int] = [:]
        }

        var modelMap: [String: ModelAgg] = [:]
        var projectMap: [String: ProjectAgg] = [:]

        for rec in records {
            if rec.timestamp >= startOf30d {
                snap.monthCostUSD += rec.costUSD
                snap.monthTokens += rec.totalTokens
            }

            if rec.timestamp >= startOfToday {
                snap.todayCostUSD += rec.costUSD
                snap.todayTokens += rec.totalTokens
                snap.todayRequests += 1
                snap.todayInputTokens += rec.inputTokens
                snap.todayOutputTokens += rec.outputTokens
                snap.todayCacheReadTokens += rec.cacheReadTokens
                snap.todayCacheWriteTokens += rec.cacheWriteTokens
                if rec.cacheReadTokens > 0 {
                    let p = AIModelPricingCatalog.pricing(for: rec.model)
                    let saved = Double(rec.cacheReadTokens) * max(0, p.inputPerM - p.cacheReadPerM) / 1_000_000.0
                    snap.todayCacheSavedUSD += saved
                }
            } else if rec.timestamp >= startOfYesterday && rec.timestamp < startOfToday {
                snap.yesterdayCostUSD += rec.costUSD
            }

            if rec.timestamp >= startOf7d {
                snap.weekCostUSD += rec.costUSD
                snap.weekTokens += rec.totalTokens
                snap.weekRequests += 1
            }

            if rec.timestamp >= startOfRange {
                snap.rangeCostUSD += rec.costUSD
                snap.rangeTokens += rec.totalTokens
                snap.rangeRequests += 1

                let dk = dayKey(for: rec.timestamp)
                if var bucket = dailyMap[dk] {
                    bucket.cost += rec.costUSD
                    bucket.tokens += rec.totalTokens
                    bucket.input += rec.inputTokens
                    bucket.output += rec.outputTokens
                    bucket.cacheRead += rec.cacheReadTokens
                    bucket.reqs += 1
                    dailyMap[dk] = bucket
                }

                let mKey = "\(rec.tool.rawValue)|\(AIModelPricingCatalog.shortModelDisplayName(rec.model))"
                var mAgg = modelMap[mKey] ?? ModelAgg(tool: rec.tool, model: AIModelPricingCatalog.shortModelDisplayName(rec.model))
                mAgg.cost += rec.costUSD
                mAgg.tokens += rec.totalTokens
                mAgg.reqs += 1
                modelMap[mKey] = mAgg

                let pKey = "\(rec.tool.rawValue)|\(rec.projectAlias)"
                var pAgg = projectMap[pKey] ?? ProjectAgg(tool: rec.tool, alias: rec.projectAlias)
                pAgg.cost += rec.costUSD
                pAgg.tokens += rec.totalTokens
                pAgg.reqs += 1
                if rec.timestamp > pAgg.lastActive { pAgg.lastActive = rec.timestamp }
                let shortM = AIModelPricingCatalog.shortModelDisplayName(rec.model)
                pAgg.modelCounts[shortM, default: 0] += 1
                projectMap[pKey] = pAgg
            }
        }

        // 缓存命中率优先取今日，若今日暂无则取当前选定区间
        let todayDenom = snap.todayInputTokens + snap.todayCacheWriteTokens + snap.todayCacheReadTokens
        if todayDenom > 0 {
            snap.cacheHitRate = Double(snap.todayCacheReadTokens) / Double(todayDenom)
        } else {
            let rangeCacheRead = dailyMap.values.reduce(0) { $0 + $1.cacheRead }
            let rangeInput = dailyMap.values.reduce(0) { $0 + $1.input }
            let denom = rangeInput + rangeCacheRead
            snap.cacheHitRate = denom > 0 ? Double(rangeCacheRead) / Double(denom) : 0
        }

        // 多天柱图序列（按日期升序：7 / 14 / 30 天）
        let todayKey = dayKey(for: startOfToday)
        snap.dailySeries = dailyMap.sorted(by: { $0.key < $1.key }).map { (key, val) in
            let label = (key == todayKey) ? "今日" : shortMonthDay(val.date)
            return AIUsageDailyBucket(
                id: key,
                date: val.date,
                shortLabel: label,
                costUSD: val.cost,
                totalTokens: val.tokens,
                inputTokens: val.input,
                outputTokens: val.output,
                cacheReadTokens: val.cacheRead,
                requestCount: val.reqs
            )
        }

        // 模型占比（按费用降序）
        let totalModelCost = max(0.000001, modelMap.values.reduce(0.0) { $0 + $1.cost })
        snap.modelBreakdown = modelMap.values
            .sorted(by: { $0.cost > $1.cost })
            .prefix(6)
            .map { m in
                AIUsageModelSlice(
                    tool: m.tool,
                    modelName: m.model,
                    displayName: m.model,
                    costUSD: m.cost,
                    totalTokens: m.tokens,
                    requestCount: m.reqs,
                    shareRatio: min(1.0, max(0.0, m.cost / totalModelCost))
                )
            }

        // 项目排行（按费用降序）
        snap.projectBreakdown = projectMap.values
            .sorted(by: { $0.cost > $1.cost })
            .prefix(8)
            .map { p in
                let topModel = p.modelCounts.max(by: { $0.value < $1.value })?.key ?? "—"
                return AIUsageProjectSlice(
                    tool: p.tool,
                    projectAlias: p.alias,
                    costUSD: p.cost,
                    totalTokens: p.tokens,
                    requestCount: p.reqs,
                    lastActiveAt: p.lastActive,
                    primaryModel: topModel
                )
            }

        // 5 小时滚动窗口计算（按该 Agent 自身记录）
        snap.fiveHourBlock = computeActiveFiveHourBlock(records: records, now: now)
        // 7 天滚动窗口计算（按该 Agent 自身首次活跃记录起算 7×24h，不同 Agent 各自独立！）
        snap.sevenDayWindow = computeSevenDayWindow(records: records, now: now)
        return snap
    }

    /// 按该 Agent 自身实际调用记录切分 7 天（7×86400s）滚动周期，确保每个 Agent 都有自己独立的 7 天重置倒计时
    nonisolated static func computeSevenDayWindow(
        records: [AIUsageRecord],
        now: Date = Date()
    ) -> AIUsageSevenDayWindow {
        let weekDuration: TimeInterval = 7 * 86_400
        let sorted = records
            .filter { now.timeIntervalSince($0.timestamp) <= 31 * 86_400 && $0.timestamp <= now.addingTimeInterval(60) }
            .sorted(by: { $0.timestamp < $1.timestamp })

        guard !sorted.isEmpty else {
            return AIUsageSevenDayWindow(
                isActive: false, windowStart: nil, windowResetAt: nil,
                remainingSeconds: 0, elapsedProgress: 0,
                weekCostUSD: 0, weekTokens: 0, weekRequests: 0, dailyAverageCostUSD: 0
            )
        }

        let cal = Calendar.current
        var currentStart: Date? = nil
        var currentRecords: [AIUsageRecord] = []

        for rec in sorted {
            if let start = currentStart {
                if rec.timestamp.timeIntervalSince(start) < weekDuration {
                    currentRecords.append(rec)
                } else {
                    currentStart = floorToHour(rec.timestamp, calendar: cal)
                    currentRecords = [rec]
                }
            } else {
                currentStart = floorToHour(rec.timestamp, calendar: cal)
                currentRecords = [rec]
            }
        }

        guard let start = currentStart else {
            return AIUsageSevenDayWindow(
                isActive: false, windowStart: nil, windowResetAt: nil,
                remainingSeconds: 0, elapsedProgress: 0,
                weekCostUSD: 0, weekTokens: 0, weekRequests: 0, dailyAverageCostUSD: 0
            )
        }

        let resetAt = start.addingTimeInterval(weekDuration)
        let remaining = resetAt.timeIntervalSince(now)
        guard remaining > 0 else {
            return AIUsageSevenDayWindow(
                isActive: false, windowStart: start, windowResetAt: resetAt,
                remainingSeconds: 0, elapsedProgress: 1.0,
                weekCostUSD: 0, weekTokens: 0, weekRequests: 0, dailyAverageCostUSD: 0
            )
        }

        let elapsed = max(3600.0, now.timeIntervalSince(start))
        let progress = min(1.0, max(0.0, elapsed / weekDuration))
        let cost = currentRecords.reduce(0.0) { $0 + $1.costUSD }
        let tokens = currentRecords.reduce(0) { $0 + $1.totalTokens }
        let elapsedDays = max(1.0, elapsed / 86_400.0)

        return AIUsageSevenDayWindow(
            isActive: true,
            windowStart: start,
            windowResetAt: resetAt,
            remainingSeconds: Int(remaining),
            elapsedProgress: progress,
            weekCostUSD: cost,
            weekTokens: tokens,
            weekRequests: currentRecords.count,
            dailyAverageCostUSD: cost / min(7.0, elapsedDays)
        )
    }

    /// 按 5 小时（18000 秒）连续会话块规则计算当前活跃窗口与重置倒计时
    nonisolated static func computeActiveFiveHourBlock(
        records: [AIUsageRecord],
        now: Date = Date()
    ) -> AIUsageFiveHourBlock {
        let blockDuration: TimeInterval = 5 * 3600
        let sorted = records
            .filter { now.timeIntervalSince($0.timestamp) <= 24 * 3600 && $0.timestamp <= now.addingTimeInterval(60) }
            .sorted(by: { $0.timestamp < $1.timestamp })

        guard !sorted.isEmpty else {
            return AIUsageFiveHourBlock(
                isActive: false, windowStart: nil, windowResetAt: nil,
                remainingSeconds: 0, elapsedProgress: 0,
                blockTokens: 0, blockCostUSD: 0, blockRequests: 0,
                burnTokensPerMinute: 0, burnCostPerHourUSD: 0, activeToolNames: []
            )
        }

        // 将记录切分为 5 小时块（每块起点向下取整至整点小时，贴近 Anthropic 5h window 习惯）
        let cal = Calendar.current
        var currentBlockStart: Date? = nil
        var currentBlockRecords: [AIUsageRecord] = []

        for rec in sorted {
            if let start = currentBlockStart {
                if rec.timestamp.timeIntervalSince(start) < blockDuration {
                    currentBlockRecords.append(rec)
                } else {
                    currentBlockStart = floorToHour(rec.timestamp, calendar: cal)
                    currentBlockRecords = [rec]
                }
            } else {
                currentBlockStart = floorToHour(rec.timestamp, calendar: cal)
                currentBlockRecords = [rec]
            }
        }

        guard let start = currentBlockStart else {
            return AIUsageFiveHourBlock(
                isActive: false, windowStart: nil, windowResetAt: nil,
                remainingSeconds: 0, elapsedProgress: 0,
                blockTokens: 0, blockCostUSD: 0, blockRequests: 0,
                burnTokensPerMinute: 0, burnCostPerHourUSD: 0, activeToolNames: []
            )
        }

        let resetAt = start.addingTimeInterval(blockDuration)
        let remaining = resetAt.timeIntervalSince(now)
        guard remaining > 0 else {
            return AIUsageFiveHourBlock(
                isActive: false, windowStart: start, windowResetAt: resetAt,
                remainingSeconds: 0, elapsedProgress: 1.0,
                blockTokens: 0, blockCostUSD: 0, blockRequests: 0,
                burnTokensPerMinute: 0, burnCostPerHourUSD: 0, activeToolNames: []
            )
        }

        let elapsed = max(60.0, now.timeIntervalSince(start))
        let progress = min(1.0, max(0.0, elapsed / blockDuration))
        let tokens = currentBlockRecords.reduce(0) { $0 + $1.totalTokens }
        let cost = currentBlockRecords.reduce(0.0) { $0 + $1.costUSD }
        let tools = Array(Set(currentBlockRecords.map(\.tool.rawValue))).sorted()

        return AIUsageFiveHourBlock(
            isActive: true,
            windowStart: start,
            windowResetAt: resetAt,
            remainingSeconds: Int(remaining),
            elapsedProgress: progress,
            blockTokens: tokens,
            blockCostUSD: cost,
            blockRequests: currentBlockRecords.count,
            burnTokensPerMinute: Double(tokens) / (elapsed / 60.0),
            burnCostPerHourUSD: cost / (elapsed / 3600.0),
            activeToolNames: tools
        )
    }

    // MARK: - Formatting & Parsing Helpers

    nonisolated static func formatTokensCompact(_ count: Int) -> String {
        if count >= 1_000_000_000 {
            return String(format: "%.2fB", Double(count) / 1_000_000_000.0)
        }
        if count >= 1_000_000 {
            return String(format: "%.2fM", Double(count) / 1_000_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    nonisolated static func formatUSD(_ usd: Double) -> String {
        if usd >= 100 {
            return String(format: "$%.1f", usd)
        }
        if usd >= 0.01 || usd == 0 {
            return String(format: "$%.2f", usd)
        }
        return String(format: "$%.3f", usd)
    }

    nonisolated static func formatCountdown(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600
        let m = (s % 3600) / 60
        if h > 0 {
            return "\(h)h \(String(format: "%02d", m))m"
        }
        return "\(m)m"
    }

    nonisolated static func formatDaysCountdown(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let d = s / 86_400
        let h = (s % 86_400) / 3600
        if d > 0 {
            return "\(d)d \(h)h"
        }
        return formatCountdown(s)
    }

    private nonisolated static func floorToHour(_ date: Date, calendar: Calendar) -> Date {
        let comps = calendar.dateComponents([.year, .month, .day, .hour], from: date)
        return calendar.date(from: comps) ?? date
    }

    private nonisolated static func projectAliasFromPath(_ path: String) -> String {
        let name = URL(fileURLWithPath: path).lastPathComponent
        if name.isEmpty || name == "/" { return "根目录" }
        return name
    }

    private nonisolated static func projectAliasFromClaudeFolder(_ folder: String) -> String {
        // Claude Code 文件夹名类似 "-Users-sue-Developer-NetMeter"，只取末段作为项目别名，不暴露用户名
        let parts = folder.split(separator: "-").filter { !$0.isEmpty }
        if let last = parts.last {
            return String(last)
        }
        return "默认工作区"
    }

    private nonisolated static func dayKey(for date: Date) -> String {
        let cal = Calendar.current
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private nonisolated static func shortMonthDay(_ date: Date) -> String {
        let cal = Calendar.current
        let c = cal.dateComponents([.month, .day], from: date)
        return String(format: "%d/%d", c.month ?? 0, c.day ?? 0)
    }

    private nonisolated static func parseISO8601Date(_ raw: String) -> Date? {
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: raw) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: raw)
    }
}
