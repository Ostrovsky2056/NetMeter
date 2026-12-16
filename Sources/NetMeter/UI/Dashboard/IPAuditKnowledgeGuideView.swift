import SwiftUI

// MARK: - IP 体检「拓展阅读 · 指标解读与排查指南」双栏折叠卡片区

struct IPAuditKnowledgeItem: Identifiable {
    let id: String
    let section: IPAuditPageView.AuditSectionFilter
    let tag: String
    let question: String
    let whatItIs: String
    let impact: String
    let howToFix: String
}

struct IPAuditKnowledgeGuideView: View {
    let activeFilter: IPAuditPageView.AuditSectionFilter
    @Environment(\.colorScheme) private var colorScheme
    @State private var expandedIDs: Set<String> = []

    private var visibleItems: [IPAuditKnowledgeItem] {
        if activeFilter == .all || activeFilter == .batchScan {
            return Self.allItems
        }
        return Self.allItems.filter { $0.section == activeFilter }
    }

    var body: some View {
        let items = visibleItems
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "book.pages.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(DS.Colors.download)
                    Text("拓展阅读 · 指标解读")
                        .font(.system(size: 14, weight: .bold))
                    Text(verbatim: activeFilter == .all ? "点击展开查看各项指标的含义、影响与修复建议" : "与当前分区相关的指标解读")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()

                    if !expandedIDs.isEmpty {
                        Button("全部收起") {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                expandedIDs.removeAll()
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .dsPointingHand()
                    }
                }
                .padding(.horizontal, 2)

                // 双栏独立瀑布排布，展开左列卡片不会把右列撑出空白
                let leftItems = items.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
                let rightItems = items.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)

                HStack(alignment: .top, spacing: DS.Space.sm) {
                    VStack(spacing: 8) {
                        ForEach(leftItems) { item in
                            knowledgeAccordionCard(item)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    if !rightItems.isEmpty {
                        VStack(spacing: 8) {
                            ForEach(rightItems) { item in
                                knowledgeAccordionCard(item)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.top, 6)
        }
    }

    private func knowledgeAccordionCard(_ item: IPAuditKnowledgeItem) -> some View {
        let isExpanded = expandedIDs.contains(item.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    if isExpanded {
                        expandedIDs.remove(item.id)
                    } else {
                        expandedIDs.insert(item.id)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(verbatim: item.question)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.94))
                        .multilineTextAlignment(.leading)
                        .lineSpacing(2)

                    Spacer(minLength: 6)

                    if activeFilter == .all || activeFilter == .batchScan {
                        Text(verbatim: item.tag)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(DS.Colors.subtleFill(colorScheme), in: Capsule())
                            .fixedSize()
                    }

                    Image(systemName: "arrowtriangle.right.fill")
                        .font(.system(size: 7.5))
                        .foregroundStyle(isExpanded ? DS.Colors.download : .secondary.opacity(0.75))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .dsPointingHand()

            if isExpanded {
                Divider()
                    .opacity(0.22)
                    .padding(.horizontal, 14)

                VStack(alignment: .leading, spacing: 8) {
                    guideDetailRow(label: "是什么", text: item.whatItIs, tint: DS.Colors.download)
                    guideDetailRow(label: "影响什么", text: item.impact, tint: DS.Colors.statusNotice)
                    guideDetailRow(label: "怎么修", text: item.howToFix, tint: DS.Colors.statusNormal)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(isExpanded ? 0.045 : 0.025) : Color.black.opacity(isExpanded ? 0.035 : 0.02))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isExpanded
                        ? DS.Colors.download.opacity(0.35)
                        : DS.Colors.cardBorder(colorScheme).opacity(0.75),
                    lineWidth: isExpanded ? 0.9 : 0.7
                )
        )
    }

    private func guideDetailRow(label: String, text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(verbatim: label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 44, alignment: .leading)
                .padding(.top, 1.5)
            Text(verbatim: text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 覆盖全部体检指标的通俗知识库

    static let allItems: [IPAuditKnowledgeItem] = [
        IPAuditKnowledgeItem(
            id: "dns_leak_what",
            section: .privacyLeaks,
            tag: "泄露检测",
            question: "DNS 泄露与 EDNS 子网暴露是什么？为什么你应该在意？",
            whatItIs: "访问网站前系统需要先向 DNS 查询域名对应的 IP。如果你开了代理访问海外站点，但域名解析请求却发给了国内运营商的本地 DNS，就叫 DNS 泄露；EDNS 暴露则是解析服务器把你的真实网段前缀透传给了上游。",
            impact: "海外网站或风控系统会看到你的出口 IP 在美国、但 DNS 解析来自国内，触发地区不一致风控（如 AI 拒绝服务、流媒体锁区），同时本地运营商也能看到你访问了哪些域名。",
            howToFix: "在代理客户端开启 Fake-IP 或远端 DNS 解析（TUN 模式 / dns.enable），并在本应用「网络控制 → DNS」切到纯净加密 DNS（如 Cloudflare / Quad9）。"
        ),
        IPAuditKnowledgeItem(
            id: "dns_leak_why",
            section: .privacyLeaks,
            tag: "泄露检测",
            question: "为什么开了代理，DNS 还是会泄露？怎么修？",
            whatItIs: "浏览器和系统底层（如 macOS mDNSResponder、Safari/Chrome 安全 DNS）有时会绕过系统 HTTP 代理，直接向网卡默认 DNS 发 UDP 53 查询；或者分流规则未覆盖新域名，命中了直连解析。",
            impact: "即使网页流量走代理，首跳域名解析仍可能落到国内节点，导致解析到错误的 CDN 节点、延迟变高或暴露访问记录。",
            howToFix: "优先启用代理客户端的 TUN 接管模式并开启 DNS 劫持（dns-hijack: any:53），同时检查「AI 护航 → 规则与配置」补齐分流规则。"
        ),
        IPAuditKnowledgeItem(
            id: "webrtc_leak",
            section: .privacyLeaks,
            tag: "泄露检测",
            question: "WebRTC 与 UDP STUN 泄露又是什么？会影响什么？",
            whatItIs: "WebRTC 是浏览器用于音视频通话的点对点协议，为了建立直连会向公共 STUN 服务器发 UDP 探测包来拿你的真实公网 IP，这类 UDP 流量经常绕过普通 HTTP/SOCKS 代理。",
            impact: "开启代理后，某些风控严格的网站（AI 平台、银行、跨境业务）可通过 WebRTC 拿到你真实宽带 IP，直接识别你在挂代理并触发封禁或验证码。",
            howToFix: "在代理客户端开启 UDP 转发 + TUN 全局接管，或在浏览器隐私设置中限制 WebRTC 仅使用代理路由（mDNS 隐藏内网地址）。"
        ),
        IPAuditKnowledgeItem(
            id: "doh_dot_diff",
            section: .privacyLeaks,
            tag: "泄露检测",
            question: "DoH、DoT 和普通 DNS 有什么区别？哪个更安全？",
            whatItIs: "普通 DNS 用明文 UDP 53 端口传输，中间网络随时可窥探或篡改；DoT（DNS over TLS）走加密的 853 端口；DoH（DNS over HTTPS）把查询伪装成普通 443 HTTPS 流量。",
            impact: "明文 DNS 容易遭遇域名污染（返回假 IP）或运营商劫持广告；加密 DNS 能防止本地网络窃听与污染。",
            howToFix: "日常优先推荐 DoH（443 端口不易被企业/校园网防火墙封锁），其次是 DoT；尽量不要在公共 Wi-Fi 下裸奔明文 DNS。"
        ),
        IPAuditKnowledgeItem(
            id: "dual_isp_purity",
            section: .ipPurity,
            tag: "纯净黑名单",
            question: "什么是「双 ISP / 真家宽 / 机房 IP」？为什么影响 AI 和流媒体？",
            whatItIs: "IP 按所属机构分为家庭宽带（ISP/住宅）和云服务器机房（Hosting/IDC）。「双 ISP」指 ASN 归属与公司性质两个维度同时被识别为住宅运营商，是最接近真实家庭网络的出口。",
            impact: "机房 IP（如常见 VPS）通常被大量用户共享，极易触发 ChatGPT/Claude 降智、频繁弹 Cloudflare 盾、Netflix 仅看自制剧或直接拒登。",
            howToFix: "高风控场景（AI 账号、海外流媒体、跨境电商）尽量选用低风控住宅/原生家宽节点，并用本页「节点对比」挑选最干净的线路。"
        ),
        IPAuditKnowledgeItem(
            id: "ip_blacklist_geo",
            section: .ipPurity,
            tag: "纯净黑名单",
            question: "IP 纯净度评分、黑名单（DNSBL）与五源 GeoIP 不一致代表什么？",
            whatItIs: "DNSBL 黑名单记录曾发垃圾邮件或被滥用的高危 IP；五源 GeoIP 同时比对多个权威地理库，检查当前出口 IP 在不同数据库里是否指向同一个国家/城市。",
            impact: "命中黑名单的 IP 容易被网站直接拦截；如果多个 GeoIP 库显示的国家不一致（俗称“送中”或广播漂移），AI 平台可能误判你在不支持的地区。",
            howToFix: "若出现黑名单命中或 GeoIP 跨国漂移，建议切换其他地区/运营商的节点，并用本页重新复测确认。"
        ),
        IPAuditKnowledgeItem(
            id: "unlock_ai_streaming",
            section: .unlock,
            tag: "流媒体解锁",
            question: "为什么能正常打开网页，AI 或流媒体还是提示地区不可用？",
            whatItIs: "常规测速只看能不能连上服务器，而 Claude、ChatGPT、Gemini、Netflix、Disney+ 会对出口 IP 做额外的风控、账号归属地和版权区校验。",
            impact: "哪怕延迟很低、带宽很高，只要当前节点 IP 段被平台拉黑或识别为受限地区，就会出现 403、区域不可用或仅限自制内容。",
            howToFix: "查看「流媒体解锁」里标红的平台，更换支持该平台原生解锁的节点，或为特定平台单独配置分流策略组。"
        ),
        IPAuditKnowledgeItem(
            id: "protocol_ports",
            section: .protocolPorts,
            tag: "协议与端口",
            question: "HTTP/3 (QUIC)、TLS 1.3 和常用端口检测有什么用？",
            whatItIs: "HTTP/3 基于 UDP 传输，能在弱网和丢包环境下大幅减少建连等待；端口检测用于确认 SSH (22)、Git、邮件或海外常用服务端口是否被当前网络或代理拦掉。",
            impact: "如果 HTTP/3 不通，现代网站会回退到较慢的 HTTP/2；如果 22/443 等端口受限，会导致 `git push` 超时、SSH 断连或部分开发工具无法工作。",
            howToFix: "若 UDP/HTTP/3 持续不通，检查代理是否开启 UDP 转发，或在校园网/公司网环境下切换走 443 端口的加密代理协议。"
        ),
        IPAuditKnowledgeItem(
            id: "multi_split_check",
            section: .splitAndMulti,
            tag: "多源分流",
            question: "为什么要同时测国内与海外出口？分流失效会怎样？",
            whatItIs: "多源分流核验会同时访问国内网站和海外/AI 站点，验证你的代理规则是否真正做到「国内直连、海外走代理」。",
            impact: "如果国内站点误走代理，会导致刷视频/网银变慢且白白消耗代理流量；如果海外或 AI 站点误走直连，则会直接连不上或触发账号区域告警。",
            howToFix: "检查代理客户端是否处于「规则模式（Rule）」且 GeoIP/GeoSite 规则库为最新；AI 域名可在「AI 护航 → 规则与配置」一键导出专用分流规则。"
        ),
        IPAuditKnowledgeItem(
            id: "nat_type_meaning",
            section: .natAndIPv6,
            tag: "NAT/IPv6",
            question: "NAT 类型（Full Cone / Symmetric / UDP Blocked）有什么影响？",
            whatItIs: "NAT 决定你的内网设备如何通过路由器映射公网 UDP 端口。Full Cone（NAT A/1）最宽松；Symmetric（对称型 NAT D）最严格；UDP Blocked 表示当前网络或代理直接丢弃了 UDP 包。",
            impact: "对称型 NAT 或 UDP 被阻断会导致 Switch/PS5 联机失败、P2P 下载没速度、语音通话延迟高或频繁断线，但普通网页浏览不受影响。",
            howToFix: "游戏/语音场景建议在路由器开启 UPnP 或 Full Cone NAT；若走代理时显示 UDP Blocked，请在代理客户端开启 UDP 转发，或为游戏进程配置直连。"
        ),
        IPAuditKnowledgeItem(
            id: "ipv6_score_meaning",
            section: .natAndIPv6,
            tag: "NAT/IPv6",
            question: "IPv6 双栈就绪度只有 4/10 或 0/10 正常吗？会影响上网吗？",
            whatItIs: "IPv6 就绪度评估本机是否拿到公网 IPv6 地址、能否直连 IPv6 站点以及双栈优先策略（Happy Eyeballs）是否正常。",
            impact: "当前绝大多数互联网服务都支持 IPv4，单栈环境完全不影响日常上网；但如果你要用 IPv6 直连家里 NAS、PT 站或校园网资源，就需要完整的双栈连通。",
            howToFix: "如需启用 IPv6，在光猫/路由器后台开启 IPv6（DHCPv6/SLAAC）；如果你为了防止 AI 代理旁路泄露而主动关闭了 IPv6，则 0~4 分反而是预期安全状态。"
        ),
        IPAuditKnowledgeItem(
            id: "bufferbloat_meaning",
            section: .bufferbloat,
            tag: "缓冲膨胀",
            question: "Bufferbloat（缓冲膨胀 A+ ~ F）是什么？为什么带宽很大还是卡？",
            whatItIs: "缓冲膨胀指大文件下载或上传把宽带占满时，路由器缓存队列积压过多数据包，导致其他小包（游戏操作、语音、SSH 按键）被迫排队，延迟从 20ms 暴涨到 200ms+。",
            impact: "表现为家里只要有人下载文件或网盘同步，打游戏就跳 Ping、视频会议卡顿断音、终端输入发粘。评级 A/A+ 表示满载下依然丝滑，D/F 表示严重排队拥堵。",
            howToFix: "在路由器开启 SQM / CAKE / FQ-CoDel 智能队列管理（将限速设为实际带宽的 85%~90%），或给网盘/下载器设置上传限速，即可立竿见影改善。"
        ),
        IPAuditKnowledgeItem(
            id: "vps_bench_meaning",
            section: .vpsBench,
            tag: "VPS 验机",
            question: "回程线路（CN2 GIA / 9929 / CMIN2 / 163）与晚高峰丢包怎么看？",
            whatItIs: "服务器发回国内经过的运营商骨干网决定真实体验：电信 CN2 GIA、联通 9929、移动 CMIN2 属于低拥堵精品线路，普通 163 / 4837 在晚高峰（20:00–23:30）容易国际出口拥塞。",
            impact: "白天测速满速的机器，如果晚高峰丢包率 > 3% 或延迟翻倍，实际用来写代码、看 4K 或跑代理依然会频繁断流转圈。",
            howToFix: "选购或验收 VPS 时重点在晚高峰跑一次直连基准测速与抖动/丢包测试，优先看满载丢包率和稳定延迟，不要只看单次峰值带宽。"
        )
    ]
}
