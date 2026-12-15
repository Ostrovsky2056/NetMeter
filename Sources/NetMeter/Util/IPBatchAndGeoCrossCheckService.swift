import Foundation

// MARK: - 1. 智能输入清洗器（自动提取 IPv4 / IPv6 / 域名，支持 http://、:port、ip:port:user:pass 代理串）

enum IPTargetParser {
    static let maxBatchCount = 20

    /// 从单条原始输入中提取干净的主机名或 IP
    static func extractHost(from raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }

        // 剥离 scheme（http://, https://, socks5://, vless:// 等）
        if let range = s.range(of: "://") {
            s = String(s[range.upperBound...])
        }
        // 剥离路径/查询/锚点
        if let idx = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            s = String(s[..<idx])
        }
        // 剥离 user:pass@ 前缀
        if let atIdx = s.lastIndex(of: "@") {
            s = String(s[s.index(after: atIdx)...])
        }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'<>(),;"))
        guard !s.isEmpty else { return nil }

        // 方括号 IPv6: [2001:db8::1]:8080
        if s.hasPrefix("["), let close = s.firstIndex(of: "]") {
            let inner = String(s[s.index(after: s.startIndex)..<close])
            return isValidIPv6(inner) ? inner : nil
        }

        // 纯 IPv6（多个冒号且合法）
        if isValidIPv6(s) {
            return s
        }

        // 处理 ip:port 或 ip:port:user:pass 或 host:port
        if let colon = s.firstIndex(of: ":") {
            let candidate = String(s[..<colon])
            if isValidIPv4(candidate) || isValidDomain(candidate) {
                return candidate.lowercased()
            }
        }

        if isValidIPv4(s) || isValidDomain(s) {
            return s.lowercased()
        }
        return nil
    }

    static func isValidIPv4(_ s: String) -> Bool {
        var addr = in_addr()
        return s.withCString { inet_pton(AF_INET, $0, &addr) == 1 }
    }

    static func isValidIPv6(_ s: String) -> Bool {
        guard s.contains(":") else { return false }
        var addr = in6_addr()
        return s.withCString { inet_pton(AF_INET6, $0, &addr) == 1 }
    }

    static func isValidDomain(_ s: String) -> Bool {
        let lower = s.lowercased()
        guard lower.contains("."), lower.count <= 253, !lower.hasPrefix("."), !lower.hasSuffix(".") else { return false }
        let labels = lower.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2, tld.allSatisfy(\.isLetter) else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        return labels.allSatisfy { label in
            !label.isEmpty && label.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.unicodeScalars.allSatisfy { allowed.contains($0) }
        }
    }

    private static func isPublicRoutableIPv4HostOrder(_ h: UInt32) -> Bool {
        let b0 = (h >> 24) & 0xFF
        let b1 = (h >> 16) & 0xFF
        let b2 = (h >> 8) & 0xFF
        if b0 == 0 || b0 == 10 || b0 == 127 { return false }
        if b0 == 100 && (b1 >= 64 && b1 <= 127) { return false }      // CGNAT 100.64.0.0/10
        if b0 == 169 && b1 == 254 { return false }                    // Link-local 169.254.0.0/16
        if b0 == 172 && (b1 >= 16 && b1 <= 31) { return false }       // RFC1918 172.16.0.0/12
        if b0 == 192 && b1 == 0 && b2 == 0 { return false }           // IETF Protocol 192.0.0.0/24
        if b0 == 192 && b1 == 0 && b2 == 2 { return false }           // TEST-NET-1 192.0.2.0/24
        if b0 == 192 && b1 == 168 { return false }                    // RFC1918 192.168.0.0/16
        if b0 == 198 && (b1 == 18 || b1 == 19) { return false }       // RFC2544 / Clash Fake-IP 198.18.0.0/15
        if b0 == 198 && b1 == 51 && b2 == 100 { return false }        // TEST-NET-2 198.51.100.0/24
        if b0 == 203 && b1 == 0 && b2 == 113 { return false }         // TEST-NET-3 203.0.113.0/24
        if b0 >= 224 { return false }                                 // Multicast / Reserved
        return true
    }

    /// 判断是否为公网可路由 IP（拦截回环、私网、链路本地、CGNAT、Fake-IP、文档测试段与 IPv4 映射 IPv6，修复 #21）
    static func isPublicRoutableIP(_ ip: String) -> Bool {
        var v4 = in_addr()
        if ip.withCString({ inet_pton(AF_INET, $0, &v4) == 1 }) {
            return isPublicRoutableIPv4HostOrder(UInt32(bigEndian: v4.s_addr))
        }
        var v6 = in6_addr()
        if ip.withCString({ inet_pton(AF_INET6, $0, &v6) == 1 }) {
            let bytes = withUnsafeBytes(of: &v6) { Array($0) }
            guard bytes.count == 16 else { return false }
            let allZero = bytes.allSatisfy { $0 == 0 }
            let isLoopback = bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1
            if allZero || isLoopback { return false }
            // IPv4-mapped IPv6 (::ffff:0:0/96) 按对应 IPv4 规则校验
            let isV4Mapped = bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF
            if isV4Mapped {
                let embeddedV4 = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
                return isPublicRoutableIPv4HostOrder(embeddedV4)
            }
            if (bytes[0] & 0xFE) == 0xFC { return false }            // ULA fc00::/7
            if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return false } // Link-local fe80::/10
            if bytes[0] == 0xFF { return false }                     // Multicast ff00::/8
            if bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x0D && bytes[3] == 0xB8 {
                return false                                          // Documentation 2001:db8::/32
            }
            if bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xFF && bytes[3] == 0x9B {
                return false                                          // NAT64 64:ff9b::/96
            }
            return true
        }
        return false
    }

    /// 批量提取最多 20 个去重有效公网目标（自动剔除私网/回环 IP 与非法域名）
    static func parseBatchTargets(from text: String, limit: Int = maxBatchCount) -> [String] {
        let separators = CharacterSet.newlines.union(CharacterSet(charactersIn: ",; \t"))
        let tokens = text.components(separatedBy: separators)
        var seen = Set<String>()
        var result: [String] = []
        for tok in tokens {
            guard let host = extractHost(from: tok) else { continue }
            // 若本身是 IP 字面量，直接拦截私网/回环/保留段
            if isValidIPv4(host) || isValidIPv6(host) {
                guard isPublicRoutableIP(host) else { continue }
            }
            if seen.insert(host).inserted {
                result.append(host)
                if result.count >= limit { break }
            }
        }
        return result
    }
}

// MARK: - 2. 双 ISP 住宅 / 单 ISP / 机房三态分类与风控光谱模型

enum DualISPClass: String, Equatable, Sendable {
    case dualISP = "双 ISP 住宅"
    case singleISP = "单 ISP 宽带"
    case datacenter = "机房 / IDC"
    case mobile = "移动蜂窝"
    case unknown = "待核验"

    var level: InsightLevel {
        switch self {
        case .dualISP, .mobile: return .normal
        case .singleISP, .unknown: return .notice
        case .datacenter: return .anomaly
        }
    }
}

struct GeoCrossCheckRow: Identifiable, Equatable, Sendable {
    let id: String
    let sourceName: String
    let countryCode: String
    let locationText: String
    let isDomesticSource: Bool
    let isRIRSource: Bool

    var flagEmoji: String {
        guard countryCode.count == 2 else { return "🌐" }
        let base: UInt32 = 127397
        var s = ""
        for scalar in countryCode.uppercased().unicodeScalars {
            if let f = UnicodeScalar(base + scalar.value) {
                s.unicodeScalars.append(f)
            }
        }
        return s.isEmpty ? "🌐" : s
    }
}

struct IPPurityEnhancedDossier: Equatable, Sendable {
    var targetIP: String = ""
    var isLoaded: Bool = false
    var isRiskVerified: Bool = false
    var failureNote: String = ""
    var dualISPClass: DualISPClass = .unknown
    var asnType: String = ""
    var companyType: String = ""
    var abuserScoreText: String = ""
    var riskScore: Int? = nil               // nil 表示未取得足够证据，绝不默认判 6% / A 级（修复 #2）
    var cleanPercent: Double = 0.0
    var riskPercent: Double = 0.0
    var isVPNOrProxy: Bool = false
    var isAbuser: Bool = false
    var isTor: Bool = false
    var rirRegistry: String = ""
    var rirCountryCode: String = ""
    var isNativeIP: Bool? = nil
    var geoRows: [GeoCrossCheckRow] = []
    var currentExitBilibiliRow: GeoCrossCheckRow? = nil  // 独立展示当前本机出口的国内视角，不与代理 IP 混比误报送中（修复 #14）
    var hasCountryDrift: Bool = false
    var isSuspectedCNDrift: Bool = false
    var driftSummary: String = ""

    var riskGrade: String {
        guard isRiskVerified, let score = riskScore else { return "未核实" }
        switch score {
        case ..<15: return "A 级 · 极净"
        case 15..<30: return "B 级 · 优质"
        case 30..<55: return "C 级 · 留意"
        case 55..<75: return "D 级 · 偏高"
        default: return "E 级 · 高危"
        }
    }

    var riskLevel: InsightLevel {
        guard isRiskVerified, let score = riskScore else { return .notice }
        switch score {
        case ..<30: return .normal
        case 30..<55: return .notice
        default: return .anomaly
        }
    }
}

// MARK: - 3. 批量 IP / 节点并发体检模型

struct BatchIPAuditItem: Identifiable, Equatable, Sendable {
    let id: String
    let rawTarget: String
    var resolvedIP: String = ""
    var countryCode: String = ""
    var locationText: String = "检测中…"
    var asnText: String = "—"
    var orgName: String = "—"
    var dualISPClass: DualISPClass = .unknown
    var isNativeIP: Bool? = nil
    var riskScore: Int? = nil
    var isCompleted: Bool = false
    var errorMessage: String? = nil

    var flagEmoji: String {
        guard countryCode.count == 2 else { return "🌐" }
        let base: UInt32 = 127397
        var s = ""
        for scalar in countryCode.uppercased().unicodeScalars {
            if let f = UnicodeScalar(base + scalar.value) {
                s.unicodeScalars.append(f)
            }
        }
        return s.isEmpty ? "🌐" : s
    }

    var gradeShort: String {
        guard isCompleted, errorMessage == nil, let score = riskScore else { return "—" }
        switch score {
        case ..<15: return "A"
        case 15..<30: return "B"
        case 30..<55: return "C"
        case 55..<75: return "D"
        default: return "E"
        }
    }

    var riskLevel: InsightLevel {
        guard let score = riskScore else { return .notice }
        switch score {
        case ..<30: return .normal
        case 30..<55: return .notice
        default: return .anomaly
        }
    }
}

// MARK: - 4. 核心并发探测引擎（免付费 API Key：ipapi.is + IPInfo + ip-api + ipwho.is + Bilibili + RIPEstat）

enum IPBatchAndGeoEngine {
    private static func makeSession(timeout: TimeInterval = 6.5) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 1.5
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }

    struct IPAPIIsPayload {
        var countryCode: String = ""
        var locationText: String = ""
        var asn: String = ""
        var org: String = ""
        var asnType: String = ""
        var companyType: String = ""
        var isDatacenter: Bool = false
        var isMobile: Bool = false
        var isProxy: Bool = false
        var isVPN: Bool = false
        var isAbuser: Bool = false
        var isTor: Bool = false
        var abuserScoreFloat: Double = 0
        var abuserScoreLabel: String = ""
    }

    private static func fetchIPAPIIs(ip: String, session: URLSession) async -> IPAPIIsPayload? {
        guard let encoded = ip.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://api.ipapi.is/?q=\(encoded)") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("NetMeter/3.5", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return parseIPAPIIsJSON(obj, expectedIP: ip)
    }

    /// 严格校验 ipapi.is 返回体：空对象 `{}`、含 `error` 字段或缺失身份/核心分类字段一律返回 nil（未核实，修复 #2）
    nonisolated static func parseIPAPIIsJSON(_ obj: [String: Any], expectedIP: String) -> IPAPIIsPayload? {
        if obj["error"] != nil { return nil }
        guard let returnedIP = (obj["ip"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !returnedIP.isEmpty else {
            return nil
        }
        if !expectedIP.isEmpty && !sameCanonicalIP(returnedIP, expectedIP) {
            return nil
        }
        let asnDict = obj["asn"] as? [String: Any]
        let compDict = obj["company"] as? [String: Any]
        let locDict = obj["location"] as? [String: Any]
        let hasASN = (asnDict?.isEmpty == false)
        let hasCompany = (compDict?.isEmpty == false)
        let hasLocation = (locDict?.isEmpty == false)
        guard hasASN || hasCompany || hasLocation else {
            return nil
        }

        var out = IPAPIIsPayload()
        out.isDatacenter = (obj["is_datacenter"] as? Bool) ?? false
        out.isMobile = (obj["is_mobile"] as? Bool) ?? false
        out.isProxy = (obj["is_proxy"] as? Bool) ?? false
        out.isVPN = (obj["is_vpn"] as? Bool) ?? false
        out.isAbuser = (obj["is_abuser"] as? Bool) ?? false
        out.isTor = (obj["is_tor"] as? Bool) ?? false

        if let loc = obj["location"] as? [String: Any] {
            out.countryCode = ((loc["country_code"] as? String) ?? "").uppercased()
            let parts = [
                loc["country"] as? String,
                loc["state"] as? String,
                loc["city"] as? String
            ].compactMap { $0 }.filter { !$0.isEmpty }
            var seen = Set<String>()
            out.locationText = parts.filter { seen.insert($0).inserted }.joined(separator: " · ")
        }

        if let asnObj = obj["asn"] as? [String: Any] {
            if let num = asnObj["asn"] as? Int {
                out.asn = "AS\(num)"
            } else if let numStr = asnObj["asn"] as? String, !numStr.isEmpty {
                out.asn = numStr.hasPrefix("AS") ? numStr : "AS\(numStr)"
            }
            out.asnType = ((asnObj["type"] as? String) ?? "").lowercased()
            if let org = asnObj["org"] as? String, !org.isEmpty {
                out.org = org
            }
        }

        if let comp = obj["company"] as? [String: Any] {
            out.companyType = ((comp["type"] as? String) ?? "").lowercased()
            if out.org.isEmpty, let name = comp["name"] as? String {
                out.org = name
            }
            if let scoreRaw = comp["abuser_score"] as? String, !scoreRaw.isEmpty {
                out.abuserScoreLabel = scoreRaw
                if let firstNum = scoreRaw.split(separator: " ").first, let v = Double(firstNum) {
                    out.abuserScoreFloat = min(1.0, max(0.0, v))
                }
            }
        }
        return out
    }

    private static func fetchRIPEstatRIR(ip: String, session: URLSession) async -> (registry: String, countryCode: String)? {
        // 必须带 &lod=2，否则 RIPEstat 默认响应不包含 country 字段
        guard let encoded = ip.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://stat.ripe.net/data/rir/data.json?resource=\(encoded)&lod=2") else { return nil }
        guard let (data, resp) = try? await session.data(from: url),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = obj["data"] as? [String: Any],
              let rirs = d["rirs"] as? [[String: Any]],
              let first = rirs.first else {
            return nil
        }
        let reg = ((first["rir"] as? String) ?? "").uppercased()
        let cc = ((first["country"] as? String) ?? "").uppercased()
        guard !reg.isEmpty || !cc.isEmpty else { return nil }
        return (reg, cc)
    }

    private static func fetchIPInfoGeo(ip: String, session: URLSession) async -> GeoCrossCheckRow? {
        guard let encoded = ip.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://ipinfo.io/\(encoded)/json") else { return nil }
        guard let (data, resp) = try? await session.data(from: url),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let cc = ((obj["country"] as? String) ?? "").uppercased()
        let parts = [cc, obj["region"] as? String, obj["city"] as? String].compactMap { $0 }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        return GeoCrossCheckRow(id: "ipinfo", sourceName: "IPInfo.io", countryCode: cc, locationText: parts.joined(separator: " · "), isDomesticSource: false, isRIRSource: false)
    }

    private static func fetchIPAPIcoGeo(ip: String, session: URLSession) async -> GeoCrossCheckRow? {
        guard let encoded = ip.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://ipapi.co/\(encoded)/json/") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("NetMeter/3.5", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["error"] as? Bool) != true else { return nil }
        let cc = ((obj["country_code"] as? String) ?? "").uppercased()
        let parts = [obj["country_name"] as? String, obj["region"] as? String, obj["city"] as? String].compactMap { $0 }.filter { !$0.isEmpty }
        var seen = Set<String>()
        let loc = parts.filter { seen.insert($0).inserted }.joined(separator: " · ")
        guard !loc.isEmpty else { return nil }
        return GeoCrossCheckRow(id: "ipapi_co", sourceName: "ipapi.co", countryCode: cc, locationText: loc, isDomesticSource: false, isRIRSource: false)
    }

    private static func fetchIPWhoIsGeo(ip: String, session: URLSession) async -> GeoCrossCheckRow? {
        guard let encoded = ip.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://ipwho.is/\(encoded)") else { return nil }
        guard let (data, resp) = try? await session.data(from: url),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["success"] as? Bool) == true else { return nil }
        let cc = ((obj["country_code"] as? String) ?? "").uppercased()
        let parts = [obj["country"] as? String, obj["region"] as? String, obj["city"] as? String].compactMap { $0 }.filter { !$0.isEmpty }
        var seen = Set<String>()
        let loc = parts.filter { seen.insert($0).inserted }.joined(separator: " · ")
        guard !loc.isEmpty else { return nil }
        return GeoCrossCheckRow(id: "ipwhois", sourceName: "ipwho.is", countryCode: cc, locationText: loc, isDomesticSource: false, isRIRSource: false)
    }

    private static func fetchBilibiliZoneGeo(session: URLSession) async -> GeoCrossCheckRow? {
        guard let url = URL(string: "https://api.bilibili.com/x/web-interface/zone") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = obj["data"] as? [String: Any] else { return nil }
        let country = (d["country"] as? String) ?? ""
        let province = (d["province"] as? String) ?? ""
        let city = (d["city"] as? String) ?? ""
        let parts = [country, province, city].filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        let cc: String = {
            if country.contains("中国") || country.contains("香港") || country.contains("澳门") || country.contains("台湾") {
                if country.contains("香港") || province.contains("香港") { return "HK" }
                if country.contains("澳门") || province.contains("澳门") { return "MO" }
                if country.contains("台湾") || province.contains("台湾") { return "TW" }
                return "CN"
            }
            if country.contains("美国") { return "US" }
            if country.contains("日本") { return "JP" }
            if country.contains("新加坡") { return "SG" }
            if country.contains("英国") { return "GB" }
            if country.contains("德国") { return "DE" }
            if country.contains("韩国") { return "KR" }
            return ""
        }()
        return GeoCrossCheckRow(id: "bilibili", sourceName: "Bilibili 国内库", countryCode: cc, locationText: parts.joined(separator: " · "), isDomesticSource: true, isRIRSource: false)
    }

    private static func sameCanonicalIP(_ a: String, _ b: String) -> Bool {
        if a.caseInsensitiveCompare(b) == .orderedSame { return true }
        var a4 = in_addr()
        var b4 = in_addr()
        if inet_pton(AF_INET, a, &a4) == 1 && inet_pton(AF_INET, b, &b4) == 1 {
            return a4.s_addr == b4.s_addr
        }
        var a6 = in6_addr()
        var b6 = in6_addr()
        if inet_pton(AF_INET6, a, &a6) == 1 && inet_pton(AF_INET6, b, &b6) == 1 {
            return withUnsafeBytes(of: a6) { ba in
                withUnsafeBytes(of: b6) { bb in ba.elementsEqual(bb) }
            }
        }
        return false
    }

    static func classifyDualISP(from p: IPAPIIsPayload?) -> DualISPClass {
        guard let p else { return .unknown }
        if p.isMobile { return .mobile }
        if p.isDatacenter || (p.asnType == "hosting" && p.companyType == "hosting") {
            return .datacenter
        }
        if p.asnType == "isp" && p.companyType == "isp" {
            return .dualISP
        }
        if p.asnType == "isp" || p.companyType == "isp" {
            return .singleISP
        }
        // 明确区分 hosting 与 business/education/government/未知，避免把非机房宽带/企业网误判为机房（+34 罚分）
        if p.asnType == "hosting" || p.companyType == "hosting" {
            return .datacenter
        }
        return .unknown
    }

    private static func computeRiskScore(
        payload: IPAPIIsPayload?,
        dualISP: DualISPClass,
        isNativeIP: Bool?,
        dnsblHitCount: Int
    ) -> Int? {
        // 缺少核心风控数据源时绝不默认打低分/A 级（修复 #2）
        guard let p = payload else { return nil }
        var score: Double = 6.0
        if dualISP == .datacenter { score += 34 }
        else if dualISP == .singleISP { score += 12 }
        if p.isVPN || p.isProxy { score += 26 }
        if p.isAbuser { score += 18 }
        if p.isTor { score += 24 }
        score += min(18.0, p.abuserScoreFloat * 400.0)
        if isNativeIP == false {
            score += 10
        }
        if dnsblHitCount > 0 {
            score += Double(min(30, dnsblHitCount * 12))
        }
        return min(100, max(2, Int(round(score))))
    }

    /// 执行当前出口 IP 的完整增强体检（全 HTTPS 多源地理比对 + 双 ISP 鉴别 + 综合风控光谱）
    static func evaluateEnhancedDossier(
        targetIP: String,
        includeBilibiliCurrentExit: Bool,
        dnsblHitCount: Int
    ) async -> IPPurityEnhancedDossier {
        guard IPTargetParser.isPublicRoutableIP(targetIP) else {
            var invalid = IPPurityEnhancedDossier()
            invalid.targetIP = targetIP
            invalid.isLoaded = true
            invalid.isRiskVerified = false
            invalid.failureNote = "目标地址非公网可路由 IP，已跳过外部查询"
            invalid.driftSummary = "未执行外部地理查询"
            return invalid
        }

        let session = makeSession(timeout: 6.5)
        defer { session.finishTasksAndInvalidate() }
        async let ipapiTask = fetchIPAPIIs(ip: targetIP, session: session)
        async let rirTask = fetchRIPEstatRIR(ip: targetIP, session: session)
        async let ipinfoTask = fetchIPInfoGeo(ip: targetIP, session: session)
        async let ipapiCoTask = fetchIPAPIcoGeo(ip: targetIP, session: session)
        async let ipwhoisTask = fetchIPWhoIsGeo(ip: targetIP, session: session)
        async let biliTask: GeoCrossCheckRow? = includeBilibiliCurrentExit ? fetchBilibiliZoneGeo(session: session) : nil

        let (ipapi, rir, ipinfo, ipapiCo, ipwhois, bili) = await (ipapiTask, rirTask, ipinfoTask, ipapiCoTask, ipwhoisTask, biliTask)

        // 仅把查询同一 targetIP 的独立地理源纳入一致/漂移比对（Bilibili 查的是当前本机分流出口，独立展示不混比，修复 #14）
        var sameIPRows: [GeoCrossCheckRow] = []
        if let ipapi, !ipapi.locationText.isEmpty {
            sameIPRows.append(
                GeoCrossCheckRow(id: "ipapi_is", sourceName: "ipapi.is", countryCode: ipapi.countryCode, locationText: ipapi.locationText, isDomesticSource: false, isRIRSource: false)
            )
        }
        if let ipinfo { sameIPRows.append(ipinfo) }
        if let ipapiCo { sameIPRows.append(ipapiCo) }
        if let ipwhois { sameIPRows.append(ipwhois) }
        if let rir {
            sameIPRows.append(
                GeoCrossCheckRow(
                    id: "rir",
                    sourceName: "RIR 注册归属",
                    countryCode: rir.countryCode,
                    locationText: [rir.registry, rir.countryCode].filter { !$0.isEmpty }.joined(separator: " · "),
                    isDomesticSource: false,
                    isRIRSource: true
                )
            )
        }

        let primaryCC = ipapi?.countryCode.isEmpty == false
            ? (ipapi?.countryCode ?? "")
            : (ipinfo?.countryCode ?? ipapiCo?.countryCode ?? ipwhois?.countryCode ?? "")
        let isNative: Bool? = {
            guard let rirCC = rir?.countryCode, !rirCC.isEmpty, !primaryCC.isEmpty else { return nil }
            return rirCC.uppercased() == primaryCC.uppercased()
        }()

        let nonRIRRows = sameIPRows.filter { !$0.isRIRSource && !$0.countryCode.isEmpty }
        let nonRIRCCs = Set(nonRIRRows.map(\.countryCode))
        let hasEnoughGeoSources = nonRIRRows.count >= 2
        let hasDrift = hasEnoughGeoSources && nonRIRCCs.count > 1
        let hasCNOrHK = nonRIRCCs.contains("CN") || nonRIRCCs.contains("HK")
        let hasOverseas = nonRIRCCs.contains(where: { $0 != "CN" && $0 != "HK" && $0 != "MO" })
        let suspectedCNDrift = hasDrift && hasCNOrHK && hasOverseas

        let driftText: String = {
            if !hasEnoughGeoSources {
                return nonRIRRows.isEmpty ? "外部地理库均未返回有效结果（未核实）" : "仅 1 个地理库返回结果，样本不足暂不判定一致性"
            }
            if suspectedCNDrift {
                return "同一 IP 在多个海外地理库中同时出现中国/香港与海外国家码（疑似定位漂移/送中）"
            }
            if hasDrift {
                return "同一 IP 在多个地理库返回了不同国家码（\(nonRIRCCs.sorted().joined(separator: " / "))）"
            }
            return "\(nonRIRRows.count) 个独立地理库对同一 IP 定位一致"
        }()

        let dualClass = classifyDualISP(from: ipapi)
        let risk = computeRiskScore(
            payload: ipapi,
            dualISP: dualClass,
            isNativeIP: isNative,
            dnsblHitCount: dnsblHitCount
        )

        var d = IPPurityEnhancedDossier()
        d.targetIP = targetIP
        d.isLoaded = true
        d.isRiskVerified = (risk != nil)
        if risk == nil {
            d.failureNote = "风控情报源（ipapi.is）超时或限流，暂不给出风险评分与等级"
        }
        d.dualISPClass = dualClass
        d.asnType = ipapi?.asnType ?? ""
        d.companyType = ipapi?.companyType ?? ""
        d.abuserScoreText = ipapi?.abuserScoreLabel ?? ""
        d.riskScore = risk
        if let r = risk {
            d.riskPercent = Double(r)
            d.cleanPercent = Double(100 - r)
        }
        d.isVPNOrProxy = (ipapi?.isVPN ?? false) || (ipapi?.isProxy ?? false)
        d.isAbuser = ipapi?.isAbuser ?? false
        d.isTor = ipapi?.isTor ?? false
        d.rirRegistry = rir?.registry ?? ""
        d.rirCountryCode = rir?.countryCode ?? ""
        d.isNativeIP = isNative
        d.geoRows = sameIPRows
        d.currentExitBilibiliRow = bili
        d.hasCountryDrift = hasDrift
        d.isSuspectedCNDrift = suspectedCNDrift
        d.driftSummary = driftText
        return d
    }

    /// 单个批量目标探测（解析后再次核验公网可路由性，风控源失败时明确标记错误绝不给 A 级）
    static func probeSingleBatchTarget(_ rawTarget: String) async -> BatchIPAuditItem {
        var item = BatchIPAuditItem(id: rawTarget, rawTarget: rawTarget)
        guard let resolved = await IPDeepIntelligenceEngine.resolveInputToIP(rawTarget) else {
            item.isCompleted = true
            item.locationText = "解析失败"
            item.errorMessage = "无法解析为有效 IP"
            item.riskScore = nil
            return item
        }
        guard IPTargetParser.isPublicRoutableIP(resolved) else {
            item.resolvedIP = resolved
            item.isCompleted = true
            item.locationText = "私网/保留地址"
            item.errorMessage = "非公网可路由 IP（已跳过外查）"
            item.riskScore = nil
            return item
        }
        item.resolvedIP = resolved

        let session = makeSession(timeout: 6.0)
        defer { session.finishTasksAndInvalidate() }
        async let ipapiTask = fetchIPAPIIs(ip: resolved, session: session)
        async let rirTask = fetchRIPEstatRIR(ip: resolved, session: session)
        let (ipapi, rir) = await (ipapiTask, rirTask)

        guard let ipapi else {
            item.isCompleted = true
            item.locationText = rir?.countryCode ?? "查询超时"
            item.errorMessage = "风控源超时/不可达"
            item.riskScore = nil
            return item
        }

        let dualClass = classifyDualISP(from: ipapi)
        let primaryCC = ipapi.countryCode
        let isNative: Bool? = {
            guard let rirCC = rir?.countryCode, !rirCC.isEmpty, !primaryCC.isEmpty else { return nil }
            return rirCC.uppercased() == primaryCC.uppercased()
        }()
        let risk = computeRiskScore(payload: ipapi, dualISP: dualClass, isNativeIP: isNative, dnsblHitCount: 0)

        item.countryCode = primaryCC
        item.locationText = !ipapi.locationText.isEmpty ? ipapi.locationText : (primaryCC.isEmpty ? "未知地区" : primaryCC)
        item.asnText = !ipapi.asn.isEmpty ? ipapi.asn : "—"
        item.orgName = !ipapi.org.isEmpty ? ipapi.org : "—"
        item.dualISPClass = dualClass
        item.isNativeIP = isNative
        item.riskScore = risk
        item.isCompleted = true
        return item
    }
}
