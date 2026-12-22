import Foundation

/// 统一网络活动事件分类（用于事件页时间线与类型筛选）
enum NetworkActivityCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case networkChange = "网络变更"
    case notification = "系统通知"
    case aiGuard = "AI 护航"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .networkChange: return "wifi.router"
        case .notification: return "bell.badge"
        case .aiGuard: return "shield.lefthalf.filled"
        }
    }
}

enum NetworkActivitySeverity: String, Codable, Sendable {
    case info
    case notice
    case warning
}

struct NetworkActivityEvent: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let timestamp: Int
    let category: NetworkActivityCategory
    let severity: NetworkActivitySeverity
    let title: String
    let detail: String

    var date: Date { Date(timeIntervalSince1970: TimeInterval(timestamp)) }
}

/// 轻量持久化网络活动日志仓库（记录网络切换、IP/出口变化、系统通知与 AI 护航告警，最近 300 条）
@MainActor
final class NetworkActivityLogStore: ObservableObject {
    static let shared = NetworkActivityLogStore()

    @Published private(set) var events: [NetworkActivityEvent] = []

    private let maxCount = 300
    private let fileURL: URL
    private var lastSignatureTs: [String: Int] = [:]

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("NetMeter", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("activity_log.json")
        self.events = Self.loadFromDisk(url: fileURL)
    }

    func record(
        category: NetworkActivityCategory,
        severity: NetworkActivitySeverity = .info,
        title: String,
        detail: String,
        dedupeWindowSeconds: Int = 30
    ) {
        let nowTs = Int(Date().timeIntervalSince1970)
        let sig = "\(category.rawValue)|\(title)|\(detail)"
        if let lastTs = lastSignatureTs[sig], nowTs - lastTs < dedupeWindowSeconds {
            return
        }
        lastSignatureTs[sig] = nowTs

        let item = NetworkActivityEvent(
            id: UUID(),
            timestamp: nowTs,
            category: category,
            severity: severity,
            title: title,
            detail: detail
        )
        events.insert(item, at: 0)
        if events.count > maxCount {
            events.removeLast(events.count - maxCount)
        }
        saveToDiskAsync(snapshot: events)
    }

    func clearAll() {
        events = []
        lastSignatureTs = [:]
        saveToDiskAsync(snapshot: [])
    }

    private nonisolated static func loadFromDisk(url: URL) -> [NetworkActivityEvent] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([NetworkActivityEvent].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.timestamp > $1.timestamp }
    }

    private func saveToDiskAsync(snapshot: [NetworkActivityEvent]) {
        let url = fileURL
        DispatchQueue.global(qos: .utility).async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }
}
