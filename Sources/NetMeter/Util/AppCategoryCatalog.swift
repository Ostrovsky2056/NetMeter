import SwiftUI

/// A5 应用十大分类定义（内置自动识别 + 支持用户手动覆盖）
enum AppCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case cloudSync = "云同步与备份"
    case browser = "浏览器"
    case aiTool = "AI 工具"
    case communication = "通讯"
    case videoLive = "视频直播"
    case game = "游戏"
    case devTool = "开发工具"
    case systemService = "系统服务"
    case proxyVPN = "代理/VPN"
    case other = "其他"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .cloudSync: return "icloud.and.arrow.up"
        case .browser: return "safari"
        case .aiTool: return "sparkles"
        case .communication: return "bubble.left.and.bubble.right"
        case .videoLive: return "play.tv"
        case .game: return "gamecontroller"
        case .devTool: return "hammer"
        case .systemService: return "gearshape.2"
        case .proxyVPN: return "network.badge.shield.half.filled"
        case .other: return "square.grid.2x2"
        }
    }

    var tint: Color {
        switch self {
        case .cloudSync: return DS.Colors.download
        case .browser: return DS.Colors.categoryBrowser
        case .aiTool: return DS.Colors.categoryAI
        case .communication: return DS.Colors.statusNormal
        case .videoLive: return DS.Colors.categoryVideo
        case .game: return DS.Colors.statusNotice
        case .devTool: return DS.Colors.upload
        case .systemService: return DS.Colors.unclassified
        case .proxyVPN: return DS.Colors.lan
        case .other: return Color.secondary
        }
    }
}

struct DSCategoryBadge: View {
    let category: AppCategory
    var fixedHorizontal: Bool = false

    var body: some View {
        HStack(spacing: 3.5) {
            Image(systemName: category.symbol)
                .font(.system(size: 8.5, weight: .semibold))
            Text(verbatim: category.rawValue)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(category.tint)
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2)
        .background(category.tint.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(category.tint.opacity(0.24), lineWidth: 0.8))
        .fixedSize(horizontal: fixedHorizontal, vertical: false)
    }
}

enum AppCategoryCatalog {
    static func classify(
        process: String,
        displayName: String,
        bundleId: String,
        overrides: [String: AppCategory] = [:]
    ) -> AppCategory {
        if !bundleId.isEmpty, let hit = overrides[bundleId] { return hit }
        if let hit = overrides[displayName] { return hit }
        if let hit = overrides[process] { return hit }

        let p = process.lowercased()
        let d = displayName.lowercased()
        let b = bundleId.lowercased()

        // 1. 代理 / VPN
        if ProxyDetector.isProxyCore(process) || ProxyDetector.isProxyControllerGUI(process)
            || p.contains("tailscale") || p.contains("wireguard") || p.contains("openvpn")
            || p.contains("zerotier") || p.contains("mihomo") || p.contains("sing-box") || p.contains("v2ray") || p.contains("xray")
            || b.contains("clash") || b.contains("surge") || b.contains("tailscale") || b.contains("shadowrocket")
            || b.contains("stash") || b.contains("loon") || b.contains("quantumult") || b.contains("flclash") {
            return .proxyVPN
        }

        // 2. AI 工具
        if p.hasPrefix("codex") || p.hasPrefix("grok") || p == "agy" || p == "opencode" || p == "claude" || p == "gemini"
            || d.contains("chatgpt") || d.contains("claude") || d.contains("antigravity") || d.contains("grok")
            || d.contains("gemini") || d.contains("cursor") || d.contains("windsurf") || d.contains("opencode")
            || d.contains("perplexity") || d.contains("cherry studio") || d.contains("deepseek") || d.contains("kimi") || d.contains("豆包")
            || p.contains("ollama") || p.contains("lm studio") || p.contains("lmstudio")
            || b.contains("openai") || b.contains("anthropic") || b.contains("antigravity") || b.contains("cursor")
            || b.contains("xai") || b.contains("grok") || b.contains("gemini") || b.contains("perplexity") {
            return .aiTool
        }

        // 3. 浏览器
        if b.contains("chrome") || b.contains("safari") || b.contains("firefox") || b.contains("edgemac")
            || b.contains("company.thebrowser.browser") || b.contains("brave") || b.contains("vivaldi") || b.contains("opera") || b.contains("zen-browser")
            || p.contains("webkit") || p.contains("safari") || p.contains("chrome") || p.contains("firefox") || p == "arc" || p == "dia"
            || d.contains("浏览器") || d.contains("safari") || d.contains("chrome") || d.contains("edge") || d.contains("firefox") {
            return .browser
        }

        // 4. 云同步与备份
        if p == "cloudd" || p == "bird" || p == "nsurlsessiond" || p == "photolibraryd" || p == "itunescloudd"
            || p.contains("onedrive") || p.contains("dropbox") || p.contains("baidunetdisk") || p.contains("aliyundrive")
            || p.contains("synology") || p.contains("timemachine") || p.contains("backupd") || p.contains("googledrive")
            || p.contains("wpscloud") || p.contains("wpsoffice") || d.contains("wps")
            || d.contains("creative cloud") || p.contains("adobe desktop") || b.contains("adobe.acc")
            || d.contains("icloud") || d.contains("网盘") || d.contains("云同步") || d.contains("云盘") || d.contains("坚果云") {
            return .cloudSync
        }

        // 4.5 输入法优先归入系统服务（避免「微信输入法」被误匹配为「通讯」）
        if p == "wetype" || d.contains("输入法") || b.contains("inputmethod") || b.contains("wetype") {
            return .systemService
        }

        // 5. 通讯与远程协助
        if b.contains("tencent.xinwechat") || b.contains("tencent.qq") || b.contains("telegram")
            || b.contains("discord") || b.contains("slack") || b.contains("lark") || b.contains("feishu") || b.contains("dingtalk")
            || b.contains("whatsapp") || b.contains("signal") || b.contains("mail") || b.contains("spark")
            || p.contains("wechat") || p.contains("telegram") || p.contains("feishu") || p.contains("slack") || p.contains("discord")
            || p.contains("uuremote") || p.contains("rustdesk") || p.contains("teamviewer") || p.contains("sunlogin") || p.contains("todesk")
            || d.contains("微信") || d.contains("飞书") || d.contains("钉钉") || d.contains("远程桌面") || d.contains("uu远程") {
            return .communication
        }

        // 6. 视频直播与媒体
        if p == "avconferenced" || p == "screensharingd" || p.contains("obs") || p.contains("bilibili")
            || p.contains("douyin") || p.contains("aweme") || p.contains("iina") || p.contains("vlc") || p.contains("zoom")
            || p.contains("spotify") || p.contains("neteasemusic") || p.contains("qqmusic") || p.contains("tencentvideo")
            || b.contains("zoom.us") || b.contains("bilibili") || b.contains("douyin") || b.contains("spotify") || b.contains("tencent.meeting")
            || d.contains("抖音") || d.contains("哔哩哔哩") || d.contains("腾讯视频") || d.contains("腾讯会议")
            || d.contains("爱奇艺") || d.contains("网易云音乐") || d.contains("qq音乐") || d.contains("facetime") || d.contains("屏幕共享") {
            return .videoLive
        }

        // 7. 游戏
        if p.contains("steam") || p.contains("battle.net") || p.contains("minecraft") || p.contains("roblox")
            || b.contains("valvesoftware") || b.contains("epicgames") || b.contains("riotgames") || b.contains("blizzard") {
            return .game
        }

        // 8. 开发工具
        if p.contains("docker") || p.contains("orbstack") || p == "node" || p == "bun" || p == "deno" || p == "npm" || p == "pnpm" || p == "yarn"
            || p.hasPrefix("python") || p == "uv" || p == "pip" || p == "pip3" || p == "git" || p.hasPrefix("git-") || p == "gh"
            || p == "curl" || p == "wget" || p == "brew" || p == "ruby" || p == "java" || p == "swift" || p == "swiftc" || p == "xcodebuild"
            || p.contains("ssh") || p.contains("xcode") || p == "go" || p.contains("cargo") || p.contains("rustc")
            || p.contains("termius") || p.contains("warp") || p.contains("ghostty") || p.contains("kitty") || p.contains("alacritty")
            || p.contains("postman") || p.contains("insomnia") || p.contains("tableplus") || p.contains("proxyman") || p.contains("charles")
            || d.contains("termius") || d.contains("github") || d.contains("vs code") || d.contains("vscode") || d.contains("zed")
            || b.contains("docker") || b.contains("jetbrains") || b.contains("microsoft.vscode") || b.contains("iterm")
            || b.contains("termius") || b.contains("warp") || b.contains("ghostty") || b.contains("zed.zed") {
            return .devTool
        }

        // 9. 系统服务、诊断与工具
        if p == "kernel_task" || p == "mdnsresponder" || p == "rapportd" || p == "sharingd" || p == "netbiosd"
            || p == "apsd" || p == "trustd" || p == "softwareupdated" || p == "timed" || p == "helpd"
            || p == "syspolicyd" || p.hasPrefix("parsec") || p.hasPrefix("networkservice") || p == "mobileassetd"
            || p.hasPrefix("amp") || p == "akd" || p == "findmydeviced" || p == "appstoreagent"
            || p == "networkquality" || p == ".mlhost" || p == "mlhost" || p == "dataaccessd" || p == "amsaccountsd"
            || p == "adprivacyd" || p == "photoanalysisd" || p == "ciphermld" || p == "remotepairingd"
            || p == "accountsd" || p == "geod" || p == "biomesyncd" || p == "triald" || p == "cloudd"
            || p == "identityservicesd" || p == "imagent" || p == "commcenter" || p == "locationd" || p == "symptomsd"
            || p == "nsurlstoraged" || p == "cfnetworkagent" || p == "cloudd" || p == "assetcachelocatorservice"
            || p == "netmeter" || d.contains("netmeter") || d.contains("istat menus") || p.contains("istat")
            || d.contains("autoupdate") || p.contains("autoupdate") || d.contains("updater") || p.contains("updater")
            || p == "wetype" || d.contains("输入法") || b.hasPrefix("com.apple.") || b.contains("bjango.istatmenus") {
            return .systemService
        }

        return .other
    }
}
