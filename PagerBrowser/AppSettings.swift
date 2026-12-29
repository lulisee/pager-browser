import Foundation

final class AppSettings {
    static let shared = AppSettings()

    /// 搜索框与工具条的位置
    enum ToolbarPosition: String {
        case top, bottom
    }

    enum SearchEngine: String, CaseIterable {
        case bing, baidu, google, sogou

        var title: String {
            switch self {
            case .bing: return "Bing"
            case .baidu: return "百度"
            case .google: return "Google"
            case .sogou: return "搜狗"
            }
        }

        var homeURL: URL {
            switch self {
            case .bing: return URL(string: "https://www.bing.com/")!
            case .baidu: return URL(string: "https://m.baidu.com/")!
            case .google: return URL(string: "https://www.google.com/")!
            case .sogou: return URL(string: "https://m.sogou.com/")!
            }
        }

        func searchURL(_ query: String) -> URL? {
            var cs = CharacterSet.urlQueryAllowed
            cs.remove(charactersIn: "&=+?#%")
            let encoded = query.addingPercentEncoding(withAllowedCharacters: cs) ?? query
            switch self {
            case .bing: return URL(string: "https://www.bing.com/search?q=" + encoded)
            case .baidu: return URL(string: "https://m.baidu.com/s?word=" + encoded)
            case .google: return URL(string: "https://www.google.com/search?q=" + encoded)
            case .sogou: return URL(string: "https://m.sogou.com/web/searchList.jsp?keyword=" + encoded)
            }
        }
    }

    private let ud = UserDefaults.standard
    private let lock = NSRecursiveLock()

    enum Key: String {
        case desktopMode = "pager_desktop_mode"
        case customUA = "pager_custom_ua"
        case useCustomUA = "pager_use_custom_ua"
        case bingPagination = "pager_bing_pagination"
        case bingMobileCSS = "pager_bing_mobile_css"
        case csdnBlock = "pager_csdn_block"
        case elementBlock = "pager_element_block"
        case privateMode = "pager_private_mode"
        case bookmarks = "pager_bookmarks"
        case history = "pager_history"
        case logs = "pager_logs"
        case gmValues = "pager_gm_values"
        case showImages = "pager_show_images"
        case toolbarPosition = "pager_toolbar_position"
        case sniffEnabled = "pager_sniff_enabled"
        case zhihuBlock = "pager_zhihu_block"
        case adBlockEnabled = "pager_adblock_enabled"
        case adBlockGroups = "pager_adblock_groups"
        case adBlockCustomDomains = "pager_adblock_custom_domains"
        case iconBgColor = "pager_icon_bg_color"
        case iconSymbol = "pager_icon_symbol"
        case nightMode = "pager_night_mode"
        case searchEngine = "pager_search_engine"
    }

    /// 图标背景色与内部符号的可选组合（与 Assets.xcassets 中的备用图标一一对应）
    static let iconBgColors: [(key: String, title: String, hex: String)] = [
        ("edge", "Edge 蓝绿", "#0B6BCB"),
        ("ocean", "深海蓝", "#12477A"),
        ("forest", "松林绿", "#0E7C66"),
        ("sunset", "霞光红", "#C4443C")
    ]
    static let iconSymbols: [(key: String, title: String)] = [
        ("swirl", "Edge 涡旋"),
        ("p", "字母 P"),
        ("bolt", "闪电")
    ]

    static let uaPresets: [(title: String, value: String)] = [
        ("iPhone Safari 15.2 默认",
         "Mozilla/5.0 (iPhone; CPU iPhone OS 15_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.2 Mobile/15E148 Safari/604.1"),
        ("iPhone Chrome 移动版",
         "Mozilla/5.0 (iPhone; CPU iPhone OS 15_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/120.0.6099.119 Mobile/15E148 Safari/604.1"),
        ("Mac Safari 桌面版",
         "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.2 Safari/605.1.15"),
        ("Windows Chrome 桌面版",
         "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"),
        ("微信内置浏览器（iPhone）",
         "Mozilla/5.0 (iPhone; CPU iPhone OS 15_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 MicroMessenger/8.0.40(0x1800282b) NetType/WIFI Language/zh_CN")
    ]

    static let homeURL = URL(string: "https://www.bing.com/")!

    static func bingSearchURL(_ query: String) -> URL? {
        SearchEngine.bing.searchURL(query)
    }

    var desktopMode: Bool {
        get { ud.object(forKey: Key.desktopMode.rawValue) == nil ? true : ud.bool(forKey: Key.desktopMode.rawValue) }
        set { ud.set(newValue, forKey: Key.desktopMode.rawValue) }
    }
    var customUA: String {
        get { ud.string(forKey: Key.customUA.rawValue) ?? AppSettings.uaPresets[2].value }
        set { ud.set(newValue, forKey: Key.customUA.rawValue) }
    }
    var useCustomUA: Bool {
        get { ud.bool(forKey: Key.useCustomUA.rawValue) }
        set { ud.set(newValue, forKey: Key.useCustomUA.rawValue) }
    }
    var bingPagination: Bool {
        get { ud.object(forKey: Key.bingPagination.rawValue) == nil ? true : ud.bool(forKey: Key.bingPagination.rawValue) }
        set { ud.set(newValue, forKey: Key.bingPagination.rawValue) }
    }
    var bingMobileCSS: Bool {
        get { ud.object(forKey: Key.bingMobileCSS.rawValue) == nil ? true : ud.bool(forKey: Key.bingMobileCSS.rawValue) }
        set { ud.set(newValue, forKey: Key.bingMobileCSS.rawValue) }
    }
    var csdnBlock: Bool {
        get { ud.object(forKey: Key.csdnBlock.rawValue) == nil ? true : ud.bool(forKey: Key.csdnBlock.rawValue) }
        set { ud.set(newValue, forKey: Key.csdnBlock.rawValue) }
    }
    var elementBlock: Bool {
        get { ud.object(forKey: Key.elementBlock.rawValue) == nil ? true : ud.bool(forKey: Key.elementBlock.rawValue) }
        set { ud.set(newValue, forKey: Key.elementBlock.rawValue) }
    }
    var privateMode: Bool {
        get { ud.bool(forKey: Key.privateMode.rawValue) }
        set { ud.set(newValue, forKey: Key.privateMode.rawValue) }
    }
    var showImages: Bool {
        get { ud.object(forKey: Key.showImages.rawValue) == nil ? true : ud.bool(forKey: Key.showImages.rawValue) }
        set { ud.set(newValue, forKey: Key.showImages.rawValue) }
    }
    var toolbarPosition: ToolbarPosition {
        get { ToolbarPosition(rawValue: ud.string(forKey: Key.toolbarPosition.rawValue) ?? "") ?? .bottom }
        set { ud.set(newValue.rawValue, forKey: Key.toolbarPosition.rawValue) }
    }
    var sniffEnabled: Bool {
        get { ud.object(forKey: Key.sniffEnabled.rawValue) == nil ? true : ud.bool(forKey: Key.sniffEnabled.rawValue) }
        set { ud.set(newValue, forKey: Key.sniffEnabled.rawValue) }
    }
    var zhihuBlock: Bool {
        get { ud.object(forKey: Key.zhihuBlock.rawValue) == nil ? true : ud.bool(forKey: Key.zhihuBlock.rawValue) }
        set { ud.set(newValue, forKey: Key.zhihuBlock.rawValue) }
    }
    var adBlockEnabled: Bool {
        get { ud.object(forKey: Key.adBlockEnabled.rawValue) == nil ? true : ud.bool(forKey: Key.adBlockEnabled.rawValue) }
        set { ud.set(newValue, forKey: Key.adBlockEnabled.rawValue) }
    }
    /// 启用的广告平台分类 key，默认全部启用
    var adBlockGroups: Set<String> {
        get {
            guard let arr = ud.array(forKey: Key.adBlockGroups.rawValue) as? [String] else {
                // 默认启用国内/国外广告平台与信息流推广，统计追踪可由用户手动开启
                return Set(AdBlockManager.allGroups.filter { $0.key != "tracking" }.map { $0.key })
            }
            return Set(arr)
        }
        set { ud.set(Array(newValue), forKey: Key.adBlockGroups.rawValue) }
    }
    var adBlockCustomDomains: [String] {
        get { ud.array(forKey: Key.adBlockCustomDomains.rawValue) as? [String] ?? [] }
        set { ud.set(newValue, forKey: Key.adBlockCustomDomains.rawValue) }
    }
    var iconBgColor: String {
        get {
            let v = ud.string(forKey: Key.iconBgColor.rawValue) ?? "edge"
            return Self.iconBgColors.contains(where: { $0.key == v }) ? v : "edge"
        }
        set { ud.set(newValue, forKey: Key.iconBgColor.rawValue) }
    }
    var iconSymbol: String {
        get {
            let v = ud.string(forKey: Key.iconSymbol.rawValue) ?? "swirl"
            return Self.iconSymbols.contains(where: { $0.key == v }) ? v : "swirl"
        }
        set { ud.set(newValue, forKey: Key.iconSymbol.rawValue) }
    }
    var nightMode: Bool {
        get { ud.bool(forKey: Key.nightMode.rawValue) }
        set { ud.set(newValue, forKey: Key.nightMode.rawValue) }
    }
    var searchEngine: SearchEngine {
        get { SearchEngine(rawValue: ud.string(forKey: Key.searchEngine.rawValue) ?? "") ?? .bing }
        set { ud.set(newValue.rawValue, forKey: Key.searchEngine.rawValue) }
    }
    static var alternateIconName: String? {
        let s = shared
        if s.iconBgColor == "edge" && s.iconSymbol == "swirl" { return nil }
        return "icon_\(s.iconBgColor)_\(s.iconSymbol)"
    }
    static var versionString: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "未知"
    }
    static var buildString: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "未知"
    }

    var bookmarks: [Bookmark] {
        get { decode([Bookmark].self, key: .bookmarks) ?? [] }
        set { encode(newValue, key: .bookmarks) }
    }
    var history: [HistoryItem] {
        get { decode([HistoryItem].self, key: .history) ?? [] }
        set { encode(newValue, key: .history) }
    }
    var logs: [LogEntry] {
        get { decode([LogEntry].self, key: .logs) ?? [] }
        set { encode(newValue, key: .logs) }
    }
    var gmValues: [String: String] {
        get {
            guard let raw = ud.dictionary(forKey: Key.gmValues.rawValue) else { return [:] }
            var out: [String: String] = [:]
            for (k, v) in raw {
                if let s = v as? String { out[k] = s }
                else if let n = v as? NSNumber { out[k] = n.stringValue }
            }
            return out
        }
        set { ud.set(newValue, forKey: Key.gmValues.rawValue) }
    }

    func addHistory(title: String, url: String) {
        guard !privateMode, let u = URL(string: url), u.scheme?.hasPrefix("http") == true else { return }
        lock.lock(); defer { lock.unlock() }
        var list = history
        list.removeAll { $0.url == url }
        list.insert(HistoryItem(title: title, url: url, date: Date()), at: 0)
        history = Array(list.prefix(300))
    }

    func addLog(_ message: String, source: String = "System") {
        let text = String(message.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        guard !text.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        var list = logs
        list.insert(LogEntry(date: Date(), message: text, source: source), at: 0)
        logs = Array(list.prefix(200))
    }

    func clearHistory() { lock.lock(); history = []; lock.unlock() }
    func clearLogs() { lock.lock(); logs = []; lock.unlock() }

    private func decode<T: Decodable>(_ type: T.Type, key: Key) -> T? {
        lock.lock(); defer { lock.unlock() }
        guard let data = ud.data(forKey: key.rawValue) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
    private func encode<T: Encodable>(_ value: T, key: Key) {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? JSONEncoder().encode(value) else { return }
        ud.set(data, forKey: key.rawValue)
    }
}
