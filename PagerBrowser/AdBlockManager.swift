import Foundation
import WebKit

/// 国内外广告平台屏蔽：通过 WKContentRuleList 在网络层拦截第三方广告/追踪域名，
/// 配合 JSAssets.adBlockCSS 隐藏常见广告容器。
final class AdBlockManager {
    static let shared = AdBlockManager()

    struct Group {
        let key: String
        let title: String
        let domains: [String]
    }

    static let allGroups: [Group] = [
        Group(key: "cn", title: "国内广告联盟", domains: [
            "pos.baidu.com", "cpro.baidu.com", "dup.baidustatic.com", "cbjs.baidu.com", "ad.baidu.com",
            "hm.baidu.com", "gdt.qq.com", "ad.qq.com", "e.qq.com", "pgdt.qq.com", "ad.gtimg.com",
            "ad.alimama.com", "acm.alimama.com", "acl.alimama.com", "ad.taobao.com", "ad.tmall.com",
            "ad.sina.com.cn", "dmp.sina.com.cn", "ad.sohu.com", "ad.163.com", "ad.360.cn",
            "s.union.360.cn", "ad.58.com", "pangolin-sniffer.bytedance.com", "sf1-scmcdn.com",
            "sf3-scmcdn2-tos.pstatp.com", "ad.toutiao.com", "snssdk.com", "csj.ad",
            "ad.xiaomi.com", "ad.mi.com", "ad.oppo.com", "ad.vivo.com", "union.baidu.com"
        ]),
        Group(key: "global", title: "国外广告平台", domains: [
            "googlesyndication.com", "googleads.g.doubleclick.net", "doubleclick.net",
            "adservice.google.com", "ads.google.com", "googleadservices.com",
            "amazon-adsystem.com", "ads.amazon.com", "ad.Adservice.amazon.com",
            "connect.facebook.net", "facebook.net", "ads.facebook.com", "pixel.facebook.com",
            "adnxs.com", "rubiconproject.com", "casalemedia.com", "pubmatic.com",
            "openx.net", "criteo.com", "criteo.net", "taboola.com", "outbrain.com",
            "adtechus.com", "smartadserver.com", "indexww.com", "yieldmo.com",
            "media.net", "revcontent.com", "mgid.com", "zedo.com", "burst.net",
            "ads.twitter.com", "ads.linkedin.com", "ads.pinterest.com"
        ]),
        Group(key: "feed", title: "信息流与弹窗推广", domains: [
            "ad.douyin.com", "ad.kuaishou.com", "ad.bilibili.com", "cm.bilibili.com",
            "ad.weibo.com", "ad.zhihu.com", "promotion.zhihu.com", "ad.xiaohongshu.com",
            "popupad.com", "adpop.org", "push.ad", "adpush.com", "admaster.com.cn"
        ]),
        Group(key: "tracking", title: "统计与行为追踪（可选）", domains: [
            "google-analytics.com", "googletagmanager.com", "analytics.google.com",
            "static.hotjar.com", "script.hotjar.com", "mixpanel.com", "segment.io",
            "cnzz.com", "umeng.com", "growingio.com", "sensorsdata.cn", "talkingdata.com",
            "scorecardresearch.com", "quantserve.com", "bat.bing.com", "clarity.ms"
        ])
    ]

    static var allGroupKeys: [String] { allGroups.map { $0.key } }

    var enabledGroupKeys: Set<String> { AppSettings.shared.adBlockGroups }

    private var cached: WKContentRuleList?
    private var cachedSignature = ""
    private let lock = NSLock()

    var enabledDomainCount: Int {
        var set = Set<String>()
        for g in Self.allGroups where enabledGroupKeys.contains(g.key) {
            set.formUnion(g.domains)
        }
        set.formUnion(AppSettings.shared.adBlockCustomDomains)
        return set.count
    }

    private var signature: String {
        let groups = enabledGroupKeys.sorted().joined(separator: ",")
        let custom = AppSettings.shared.adBlockCustomDomains.joined(separator: ",")
        return "\(AppSettings.shared.adBlockEnabled)|\(groups)|\(custom)"
    }

    private var ruleJSON: String {
        var domains = Set<String>()
        for g in Self.allGroups where enabledGroupKeys.contains(g.key) {
            domains.formUnion(g.domains)
        }
        for raw in AppSettings.shared.adBlockCustomDomains {
            let d = raw.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                .lowercased()
            if !d.isEmpty { domains.insert(d) }
        }
        let rules: [[String: Any]] = domains.sorted().compactMap { domain in
            let escaped = NSRegularExpression.escapedPattern(for: domain)
            return [
                "trigger": [
                    "url-filter": #"^https?://([a-z0-9-]+\.)*\#(escaped)([:/?]|$)"#,
                    "load-type": ["third-party"]
                ],
                "action": ["type": "block"]
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    /// 编译（或取缓存）内容拦截规则；切换开关后下次加载立即生效
    func currentRuleList() -> WKContentRuleList? {
        let sig = signature
        lock.lock()
        if let c = cached, cachedSignature == sig { lock.unlock(); return c }
        lock.unlock()

        var result: WKContentRuleList?
        let sem = DispatchSemaphore(value: 0)
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "pager-adblock-rules",
            encodedContentRuleList: ruleJSON
        ) { list, error in
            if let error = error {
                AppSettings.shared.addLog("广告规则编译失败：\(error.localizedDescription)", source: "AdBlock")
            }
            result = list
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 5)
        if let r = result {
            lock.lock()
            cached = r
            cachedSignature = sig
            lock.unlock()
        }
        return result
    }
}
