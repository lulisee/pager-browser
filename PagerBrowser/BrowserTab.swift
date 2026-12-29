import Foundation
import UIKit
import WebKit

protocol BrowserTabDelegate: AnyObject {
    func tabDidUpdate(_ tab: BrowserTab)
    func tab(_ tab: BrowserTab, didRequestNewTab url: URL)
    func tab(_ tab: BrowserTab, didPickBlockSelector selector: String, host: String, text: String)
    func tab(_ tab: BrowserTab, didScanTokens items: [[String: String]])
    func tab(_ tab: BrowserTab, didTriggerShare fileURL: URL)
    func tab(_ tab: BrowserTab, didFindVideos items: [[String: String]])
    func tab(_ tab: BrowserTab, didRequestVideoPlayer url: URL, name: String)
    func tabDidReplaceWebView(_ tab: BrowserTab)
}

/// 避免 WKUserContentController 强持有 BrowserTab 造成循环引用
private final class BridgeReceiver: NSObject, WKScriptMessageHandler {
    weak var tab: BrowserTab?
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        tab?.handle(message: message)
    }
}

final class BrowserTab: NSObject, WKNavigationDelegate, WKUIDelegate {

    let id = UUID().uuidString
    var webView: WKWebView
    weak var delegate: BrowserTabDelegate?

    var title: String = "新标签页"
    var url: URL = AppSettings.homeURL
    var isLoading: Bool = false
    var estimatedProgress: Double = 0
    var nextPageURL: URL?
    var prevPageURL: URL?
    var pickerActive: Bool = false
    private var nextPageNeedsXHR = false   // 手机版 Bing 翻页需带 X-Requested-With
    private var prevPageNeedsXHR = false

    private let receiver = BridgeReceiver()
    private var didAddRuleList = false
    private var injectedHost: String?   // 最近一次注入脚本所针对的 host，避免重复重建
    private var injectionRetriedURL: String?   // 注入自检重试记录，防止死循环
    private var scopedFileURL: URL?     // loadFileURL 期间保持安全作用域访问

    private static func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = AppSettings.shared.privateMode ? .nonPersistent() : .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.preferences.minimumFontSize = 0
        let cc = WKUserContentController()
        config.userContentController = cc
        let wv = WKWebView(frame: .zero, configuration: config)
        // 由 ViewController 的自定义边缘手势统一提供「右→左返回 / 左→右前进」，避免与原生手势方向冲突或双重触发
        wv.allowsBackForwardNavigationGestures = false
        wv.allowsLinkPreview = true
        wv.scrollView.contentInsetAdjustmentBehavior = .automatic
        return wv
    }

    init(delegate: BrowserTabDelegate?, initialURL: URL? = nil) {
        self.delegate = delegate
        let wv = Self.makeWebView()
        self.webView = wv
        let start = initialURL ?? AppSettings.homeURL
        self.url = start
        super.init()
        attach(webView: wv)
        load(start)
    }

    /// 绑定消息桥、代理与进度监听（init 与重建 WKWebView 共用）
    private func attach(webView wv: WKWebView) {
        let liveCC = wv.configuration.userContentController
        liveCC.add(receiver, name: "pagerPicker")
        liveCC.add(receiver, name: "pagerBridge")
        receiver.tab = self
        wv.navigationDelegate = self
        wv.uiDelegate = self
        addProgressObserver(for: wv)
    }

    /// 重建 WKWebView：iOS 15 上对已有 WKWebView 改 customUserAgent 或内容拦截规则后 reload 可能不生效
    func rebuildWebView() {
        let target = webView.url ?? url
        stopPicker()
        webView.removeObserver(self, forKeyPath: #keyPath(WKWebView.estimatedProgress))
        webView.configuration.userContentController.removeAllUserScripts()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "pagerPicker")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "pagerBridge")
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.stopLoading()
        webView.removeFromSuperview()

        let wv = Self.makeWebView()
        webView = wv
        didAddRuleList = false
        attach(webView: wv)
        delegate?.tabDidReplaceWebView(self)
        load(target)
    }

    deinit {
        webView.removeObserver(self, forKeyPath: #keyPath(WKWebView.estimatedProgress))
        webView.configuration.userContentController.removeAllUserScripts()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "pagerPicker")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "pagerBridge")
        scopedFileURL?.stopAccessingSecurityScopedResource()
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                               change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        if keyPath == #keyPath(WKWebView.estimatedProgress) {
            estimatedProgress = webView.estimatedProgress
            delegate?.tabDidUpdate(self)
        }
    }

    private func addProgressObserver(for wv: WKWebView) {
        wv.addObserver(self, forKeyPath: #keyPath(WKWebView.estimatedProgress), options: .new, context: nil)
    }

    // MARK: - 导航

    func load(_ target: URL, xhrHeader: Bool = false) {
        let allowed = ["http", "https", "file", "about", "data", "blob"]
        let scheme = target.scheme?.lowercased() ?? ""
        let u: URL
        if allowed.contains(scheme) {
            u = target
        } else {
            u = URL(string: "https://" + target.absoluteString) ?? target
        }
        url = u
        nextPageURL = nil
        prevPageURL = nil
        nextPageNeedsXHR = false
        prevPageNeedsXHR = false
        pickerActive = false
        reloadInjectedScripts(for: u)
        // 原生 ALook 风格首页：不加载 Bing，交给 ViewController 的 HomeView 展示
        if u.absoluteString == AppSettings.homeURL.absoluteString {
            webView.stopLoading()
            delegate?.tabDidUpdate(self)
            return
        }
        if u.isFileURL {
            // WKWebView 不能直接 load(URLRequest) 本地文件，必须 loadFileURL 且保持安全作用域访问
            scopedFileURL?.stopAccessingSecurityScopedResource()
            scopedFileURL = u.startAccessingSecurityScopedResource() ? u : nil
            webView.loadFileURL(u, allowingReadAccessTo: u.deletingLastPathComponent())
        } else {
            scopedFileURL?.stopAccessingSecurityScopedResource()
            scopedFileURL = nil
            var req = URLRequest(url: u)
            if xhrHeader {
                req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            }
            webView.load(req)
        }
        delegate?.tabDidUpdate(self)
    }

    func loadNextPage() {
        guard let u = nextPageURL else { return }
        let xhr = nextPageNeedsXHR
        load(u, xhrHeader: xhr)
    }

    func loadPrevPage() {
        guard let u = prevPageURL else { return }
        let xhr = prevPageNeedsXHR
        load(u, xhrHeader: xhr)
    }

    func search(_ query: String) {
        guard let u = AppSettings.shared.searchEngine.searchURL(query) else { return }
        load(u)
    }

    func goBack() { if webView.canGoBack { webView.goBack() } }
    func goForward() { if webView.canGoForward { webView.goForward() } }
    func reloadPage() {
        guard url.absoluteString != AppSettings.homeURL.absoluteString else {
            delegate?.tabDidUpdate(self)
            return
        }
        reloadInjectedScripts(for: url)
        webView.reload()
    }

    func currentUA() -> String? {
        let s = AppSettings.shared
        if s.useCustomUA {
            let custom = s.customUA.trimmingCharacters(in: .whitespacesAndNewlines)
            if !custom.isEmpty { return custom }
        }
        if s.desktopMode { return AppSettings.uaPresets[2].value }
        return AppSettings.uaPresets[0].value
    }

    func applyUA() {
        webView.customUserAgent = currentUA()
    }

    func applySettingsAndReload() {
        applyUA()
        reloadInjectedScripts(for: url)
        webView.reload()
    }

    /// 广告规则异步编译完成后补挂到当前 WKWebView，不重载页面也不清空已注入脚本
    func applyAdBlockRulesIfNeeded() {
        guard AppSettings.shared.adBlockEnabled, !didAddRuleList,
              let list = AdBlockManager.shared.cachedRuleList() else { return }
        webView.configuration.userContentController.add(list)
        didAddRuleList = true
    }

    // MARK: - 脚本注入

    private static func host(_ host: String, matches domain: String) -> Bool {
        let h = host.lowercased()
        return h == domain || h.hasSuffix("." + domain)
    }

    private var isBing: Bool {
        Self.host(url.host ?? "", matches: "bing.com")
    }

    func reloadInjectedScripts(for target: URL) {
        applyUA()
        let cc = webView.configuration.userContentController
        cc.removeAllUserScripts()
        let s = AppSettings.shared
        let host = (target.host ?? "").lowercased()
        injectedHost = host
        injectionRetriedURL = nil

        cc.addUserScript(WKUserScript(source: JSAssets.bridgeJS(gmValues: s.gmValues),
                                      injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cc.addUserScript(WKUserScript(source: JSAssets.downloadHookJS,
                                      injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cc.addUserScript(WKUserScript(source: JSAssets.videoScanJS,
                                      injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        if s.nightMode {
            cc.addUserScript(WKUserScript(source: JSAssets.nightModeCSS,
                                          injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        if s.adBlockEnabled {
            cc.addUserScript(WKUserScript(source: JSAssets.adBlockCSS,
                                          injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            if let ruleList = AdBlockManager.shared.cachedRuleList() {
                cc.add(ruleList)
                didAddRuleList = true
            } else {
                didAddRuleList = false
                AdBlockManager.shared.ensureRuleList()
            }
        }
        if s.zhihuBlock && Self.host(host, matches: "zhihu.com") {
            cc.addUserScript(WKUserScript(source: JSAssets.zhihuBlockJS,
                                          injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        if s.sniffEnabled {
            cc.addUserScript(WKUserScript(source: JSAssets.sniffJS,
                                          injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }

        if s.csdnBlock && Self.host(host, matches: "csdn.net") {
            cc.addUserScript(WKUserScript(source: JSAssets.csdnBlockJS,
                                          injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if s.elementBlock {
            let css = JSAssets.elementBlockCSS(RuleManager.shared.selectors(forHost: host))
            if !css.isEmpty {
                cc.addUserScript(WKUserScript(source: css,
                                              injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            }
        }
        if s.bingMobileCSS && Self.host(host, matches: "bing.com") && s.desktopMode {
            cc.addUserScript(WKUserScript(source: JSAssets.bingMobileCSS,
                                          injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        // 无论电脑版还是手机版 Bing，只要底部翻页栏开启，就隐藏页面自带分页，避免两套「下一页」重复
        if s.bingPagination && Self.host(host, matches: "bing.com") {
            cc.addUserScript(WKUserScript(source: JSAssets.bingHidePaginationJS,
                                          injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            cc.addUserScript(WKUserScript(source: JSAssets.bingPaginationJS,
                                          injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }

        for script in ScriptManager.shared.scripts(forURL: target.absoluteString) {
            let wrapped = JSAssets.wrapUserScript(script)
            cc.addUserScript(WKUserScript(source: wrapped.source,
                                          injectionTime: wrapped.injectionTime,
                                          forMainFrameOnly: true))
        }
    }

    // MARK: - 对外功能

    func togglePicker() {
        if pickerActive {
            stopPicker()
            return
        }
        pickerActive = true
        webView.evaluateJavaScript(JSAssets.pickerJS) { [weak self] _, error in
            if let error = error {
                self?.pickerActive = false
                AppSettings.shared.addLog("点选模式失败：\(error)", source: "Picker")
            }
        }
    }

    func stopPicker() {
        guard pickerActive else { return }
        pickerActive = false
        webView.evaluateJavaScript("if(window.__pagerPicker) window.__pagerPicker.off();",
                                   completionHandler: nil)
    }

    func scanTokens() {
        webView.evaluateJavaScript(JSAssets.tokenScanJS, completionHandler: nil)
    }

    /// 页内查找：高亮全部匹配并定位第一条，返回 (命中总数, 当前序号从 1 起)
    func findInPage(_ keyword: String, completion: ((Int, Int) -> Void)? = nil) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clearFind()
            completion?(0, 0)
            return
        }
        let escaped = trimmed
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        let js = #"""
        (function(){
          document.querySelectorAll('mark.pager-find').forEach(function(m){
            m.replaceWith(document.createTextNode(m.textContent));
          });
          document.normalize();
          var q = '@@KEY@@';
          if(!q || !document.body) return {total:0, current:-1};
          var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null);
          var nodes = [], n;
          while(n = walker.nextNode()){
            if(n.nodeValue && n.nodeValue.toLowerCase().indexOf(q.toLowerCase()) >= 0 && n.parentElement &&
               !/SCRIPT|STYLE|NOSCRIPT/.test(n.parentElement.tagName)) nodes.push(n);
          }
          var count = 0;
          nodes.forEach(function(node){
            var text = node.nodeValue, idx = 0, low = text.toLowerCase(), ql = q.toLowerCase();
            var frag = document.createDocumentFragment();
            while((idx = low.indexOf(ql)) >= 0 && count < 300){
              if(idx > 0) frag.appendChild(document.createTextNode(text.slice(0, idx)));
              var mark = document.createElement('mark');
              mark.className = 'pager-find';
              mark.style.cssText = 'background:#ffe58f;color:#000;border-radius:2px;';
              mark.textContent = text.slice(idx, idx + q.length);
              frag.appendChild(mark);
              text = text.slice(idx + q.length); low = text.toLowerCase(); count++;
            }
            if(text) frag.appendChild(document.createTextNode(text));
            node.parentNode.replaceChild(frag, node);
          });
          function focus(i){
            var ms = document.querySelectorAll('mark.pager-find');
            for(var k=0;k<ms.length;k++){
              ms[k].classList.remove('pager-find-current');
              ms[k].style.cssText = 'background:#ffe58f;color:#000;border-radius:2px;';
            }
            if(i < 0 || i >= ms.length) return false;
            ms[i].classList.add('pager-find-current');
            ms[i].style.cssText = 'background:#ff9f43;color:#000;outline:2px solid #d35400;border-radius:2px;';
            ms[i].scrollIntoView({block:'center'});
            return true;
          }
          window.__pagerFindFocus = focus;
          if(count > 0) focus(0);
          return {total:count, current:count > 0 ? 0 : -1};
        })();
        """#.replacingOccurrences(of: "@@KEY@@", with: escaped)
        webView.evaluateJavaScript(js) { [weak self] result, _ in
            guard let self = self else { return }
            var total = 0, current = 0
            if let d = result as? [String: Any] {
                total = (d["total"] as? Int) ?? 0
                current = max(0, ((d["current"] as? Int) ?? -1) + 1)
            }
            AppSettings.shared.addLog("页内查找 '\(trimmed)' 命中 \(total) 处", source: "Find")
            completion?(total, current)
        }
    }

    /// 上一条 / 下一条：delta = -1 或 +1；无结果或已到边界时返回 current = -1
    func findStep(_ delta: Int, completion: ((Int, Int) -> Void)? = nil) {
        let js = """
        (function(){
          var ms = document.querySelectorAll('mark.pager-find');
          var total = ms.length;
          if(!total || typeof window.__pagerFindFocus !== 'function') return {total:total, current:-1};
          var cur = -1;
          for(var i=0;i<total;i++){ if(ms[i].classList.contains('pager-find-current')){ cur=i; break; } }
          var next = cur + (\(delta));
          if(next < 0 || next >= total) return {total:total, current:-1};
          window.__pagerFindFocus(next);
          return {total:total, current:next};
        })();
        """
        webView.evaluateJavaScript(js) { result, _ in
            var total = 0, current = -1
            if let d = result as? [String: Any] {
                total = (d["total"] as? Int) ?? 0
                current = (d["current"] as? Int) ?? -1
            }
            completion?(total, current + 1)
        }
    }

    func clearFind() {
        webView.evaluateJavaScript(#"""
        document.querySelectorAll('mark.pager-find').forEach(function(m){ m.replaceWith(document.createTextNode(m.textContent)); });
        document.normalize();
        window.__pagerFindFocus = null;
        """#, completionHandler: nil)
    }

    /// ALook 阅读模式：优先提取 article/main/正文容器，失败时退回 body 文本。
    func extractReaderContent(completion: @escaping (String, String) -> Void) {
        let js = #"""
        (function(){
          var title = document.title || location.hostname || '网页阅读';
          var selectors = ['article','main','.article-content','.post-content','.entry-content','#content','.content'];
          var best = null, bestLen = 0;
          selectors.forEach(function(sel){
            document.querySelectorAll(sel).forEach(function(el){
              var len = (el.innerText || '').trim().length;
              if(len > bestLen){ bestLen = len; best = el; }
            });
          });
          var text = best ? best.innerText : (document.body ? document.body.innerText : '');
          text = (text || '').replace(/\n{3,}/g, '\n\n').trim();
          return {title:title, text:text.slice(0, 200000)};
        })();
        """#
        webView.evaluateJavaScript(js) { result, _ in
            var title = "网页阅读", text = ""
            if let dict = result as? [String: Any] {
                title = dict["title"] as? String ?? title
                text = dict["text"] as? String ?? ""
            }
            completion(title, text)
        }
    }

    func sharePage() {
        guard url.absoluteString.hasPrefix("http") else { return }
        let u = url
        let vc = UIActivityViewController(activityItems: [title, u], applicationActivities: nil)
        if let root = topViewController() {
            vc.popoverPresentationController?.sourceView = root.view
            vc.popoverPresentationController?.sourceRect = CGRect(x: root.view.bounds.midX,
                                                                 y: root.view.bounds.midY, width: 1, height: 1)
            root.present(vc, animated: true)
        }
    }

    /// 当前最上层的可展示控制器（避免重复 present 失败）
    private func topViewController() -> UIViewController? {
        var top: UIViewController?
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            if let key = scene.windows.first(where: { $0.isKeyWindow }) {
                top = key.rootViewController
                break
            }
        }
        if top == nil { top = scenes.first?.windows.first?.rootViewController }
        while let presented = top?.presentedViewController { top = presented }
        if let nav = top as? UINavigationController { top = nav.visibleViewController ?? nav }
        return top
    }

    // MARK: - JS 消息桥接

    private func httpURL(_ raw: String?) -> URL? {
        guard let raw = raw, !raw.isEmpty, let u = URL(string: raw) else { return nil }
        let scheme = u.scheme?.lowercased() ?? ""
        return (scheme == "http" || scheme == "https") ? u : nil
    }

    func handle(message: WKScriptMessage) {
        // 所有注入脚本都只进主框架；子框架（可能是第三方广告 iframe）发来的消息一律忽略
        guard message.frameInfo.isMainFrame else { return }
        if message.name == "pagerPicker" {
            guard let dict = message.body as? [String: Any],
                  let sel = dict["selector"] as? String,
                  let host = dict["host"] as? String else { return }
            pickerActive = false
            delegate?.tab(self, didPickBlockSelector: sel, host: host,
                          text: (dict["text"] as? String) ?? "")
            return
        }
        guard let dict = message.body as? [String: Any], let action = dict["action"] as? String else { return }
        switch action {
        case "pagination":
            nextPageURL = httpURL(dict["next"] as? String)
            prevPageURL = httpURL(dict["prev"] as? String)
            let needXHR = (dict["xhr"] as? Bool) ?? false
            nextPageNeedsXHR = needXHR
            prevPageNeedsXHR = needXHR
            delegate?.tabDidUpdate(self)
        case "paginationNav":
            // 页面内注入的「上一页 / 下一页」：交给原生加载，手机版需带 X-Requested-With
            if let u = httpURL(dict["url"] as? String) {
                let needXHR = (dict["xhr"] as? Bool) ?? false
                load(u, xhrHeader: needXHR)
            }
        case "gmSet":
            if let k = dict["key"] as? String, let v = dict["value"] as? String, v.utf8.count < 256 * 1024 {
                var values = AppSettings.shared.gmValues
                values[k] = v
                AppSettings.shared.gmValues = values
            }
        case "gmDelete":
            if let k = dict["key"] as? String {
                var values = AppSettings.shared.gmValues
                values.removeValue(forKey: k)
                AppSettings.shared.gmValues = values
            }
        case "gmXHR":
            handleGMXHR(dict)
        case "log":
            AppSettings.shared.addLog((dict["message"] as? String) ?? "unknown",
                                      source: (dict["source"] as? String) ?? "JS")
        case "tokens":
            if let raw = dict["items"] as? [[String: Any]] {
                let items: [[String: String]] = raw.compactMap { d in
                    guard let key = d["key"] as? String,
                          let value = d["value"] as? String,
                          let source = d["source"] as? String else { return nil }
                    return ["key": key, "value": value, "source": source]
                }
                delegate?.tab(self, didScanTokens: items)
            }
        case "blobDownload":
            if let b64 = dict["base64"] as? String, let name = dict["name"] as? String,
               b64.count <= 30 * 1024 * 1024 {
                DownloadManager.shared.saveBlob(base64: b64, name: name,
                                                mime: (dict["mime"] as? String) ?? "application/octet-stream")
            }
        case "linkDownload":
            if let u = httpURL(dict["url"] as? String) {
                startDownload(url: u, name: dict["name"] as? String)
            }
        case "videos":
            if let raw = dict["items"] as? [[String: Any]] {
                let items: [[String: String]] = raw.compactMap { d in
                    guard let u = httpURL(d["url"] as? String) else { return nil }
                    return ["url": u.absoluteString, "name": (d["name"] as? String) ?? "网页视频"]
                }
                if !items.isEmpty { delegate?.tab(self, didFindVideos: items) }
            }
        case "openVideo":
            if let u = httpURL(dict["url"] as? String) {
                delegate?.tab(self, didRequestVideoPlayer: u,
                              name: (dict["name"] as? String) ?? "网页视频")
            }
        case "sniffed":
            if let raw = dict["items"] as? [[String: Any]] {
                var items: [(url: String, name: String, ext: String)] = []
                var seen = Set<String>()
                for d in raw {
                    guard let u = httpURL(d["url"] as? String) else { continue }
                    let abs = u.absoluteString
                    if seen.contains(abs) { continue }
                    seen.insert(abs)
                    var name = (d["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if name.isEmpty { name = u.lastPathComponent }
                    if name.isEmpty { name = "file" }
                    var ext = ((d["ext"] as? String) ?? "").lowercased()
                    if ext.isEmpty { ext = u.pathExtension.lowercased() }
                    items.append((abs, String(name.prefix(120)), String(ext.prefix(8))))
                }
                if !items.isEmpty {
                    SniffManager.shared.add(items: items, pageURL: url.absoluteString, pageTitle: title)
                }
            }
        default: break
        }
    }

    private func handleGMXHR(_ dict: [String: Any]) {
        guard let id = dict["id"] as? String, let rawURL = dict["url"] as? String, !rawURL.isEmpty else { return }
        // 脚本里写相对路径（/api/...）时按当前页面地址补全
        guard let resolved = URL(string: rawURL, relativeTo: url)?.absoluteURL,
              let scheme = resolved.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        let u = resolved
        let method = ((dict["method"] as? String) ?? "GET").uppercased()
        let bodyText = dict["data"] as? String
        let timeoutMS = (dict["timeout"] as? Double) ?? 0
        let extraHeaders = dict["headers"] as? [String: Any] ?? [:]
        let userAgent = currentUA()
        cookieHeader(for: u) { cookie in
            var req = URLRequest(url: u)
            req.httpMethod = method
            req.timeoutInterval = timeoutMS > 0 ? max(1, timeoutMS / 1000.0) : 30
            if let ua = userAgent, !ua.isEmpty { req.setValue(ua, forHTTPHeaderField: "User-Agent") }
            if !cookie.isEmpty { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
            for (k, v) in extraHeaders {
                if let s = v as? String { req.setValue(s, forHTTPHeaderField: k) }
            }
            if let data = bodyText, !data.isEmpty { req.httpBody = data.data(using: .utf8) }
            URLSession.shared.dataTask(with: req) { [weak self] data, resp, error in
                let http = resp as? HTTPURLResponse
                let status = http?.statusCode ?? 0
                let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                let payload: [String: Any] = [
                    "status": status,
                    "statusText": http.map { HTTPURLResponse.localizedString(forStatusCode: $0.statusCode) } ?? "Error",
                    "responseText": text,
                    "response": text,
                    "error": error?.localizedDescription ?? ""
                ]
                let jsonData = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
                let json = (String(data: jsonData, encoding: .utf8) ?? "{}")
                    .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
                    .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
                let safeID = id.filter { $0.isLetter || $0.isNumber || $0 == "_" }
                let js = """
                (function(){
                  var cb = window.__gmCallbacks && window.__gmCallbacks['\(safeID)'];
                  if(!cb) return;
                  delete window.__gmCallbacks['\(safeID)'];
                  var res = \(json);
                  try{
                    if(res.status === 0 && res.error){
                      if(typeof cb.onerror === 'function') cb.onerror(res);
                      else if(typeof cb.ontimeout === 'function') cb.ontimeout(res);
                    } else if(typeof cb.onload === 'function'){ cb.onload(res); }
                  }catch(e){}
                })();
                """
                DispatchQueue.main.async {
                    self?.webView.evaluateJavaScript(js, completionHandler: nil)
                }
            }.resume()
        }
    }

    private func cookieHeader(for target: URL, completion: @escaping (String) -> Void) {
        let host = target.host?.lowercased() ?? ""
        guard !host.isEmpty else { completion(""); return }
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            let matched = cookies.filter { c in
                let domain = c.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                if domain.isEmpty { return false }
                return host == domain || host.hasSuffix("." + domain)
            }
            completion(matched.map { "\($0.name)=\($0.value)" }.joined(separator: "; "))
        }
    }

    func startDownload(url: URL, name: String? = nil) {
        let referer = self.url.absoluteString
        let ua = currentUA()
        cookieHeader(for: url) { header in
            // 失败日志已在 DownloadManager 内记录，这里再发通知让界面提示用户
            DownloadManager.shared.download(url: url, suggestedName: name,
                                            mime: "", cookieHeader: header,
                                            userAgent: ua, referer: referer,
                                            completion: { result in
                if case .failure(let err) = result {
                    NotificationCenter.default.post(name: .pagerDownloadFailed, object: err.message)
                }
            })
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let target = navigationAction.request.url else { decisionHandler(.allow); return }
        let scheme = target.scheme?.lowercased() ?? ""
        if scheme == "about" || scheme == "data" || scheme == "blob" || scheme == "javascript" {
            decisionHandler(.allow); return
        }
        if scheme == "file" {
            // 只放行主框架的本地文件导航（安全作用域已由 loadFileURL 授予读权限），子框架一律拒绝
            if navigationAction.targetFrame?.isMainFrame == true {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
            return
        }
        if scheme != "http" && scheme != "https" {
            if UIApplication.shared.canOpenURL(target) {
                UIApplication.shared.open(target, options: [:], completionHandler: nil)
            }
            decisionHandler(.cancel); return
        }
        if navigationAction.navigationType == .linkActivated && navigationAction.targetFrame == nil {
            delegate?.tab(self, didRequestNewTab: target)
            decisionHandler(.cancel); return
        }
        // 只有主框架导航才更新当前 URL 与注入脚本；iframe 导航不能覆盖主文档配置
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? false
        if isMainFrame {
            let newHost = (target.host ?? "").lowercased()
            if newHost != injectedHost {
                url = target
                reloadInjectedScripts(for: target)
                delegate?.tabDidUpdate(self)
            } else if target.absoluteString != url.absoluteString {
                url = target
                delegate?.tabDidUpdate(self)
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let resp = navigationResponse.response
        let mime = resp.mimeType ?? ""
        let ext = resp.url?.pathExtension ?? ""
        let disp = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        let attachment = disp.lowercased().contains("attachment")
        // 仅对网络资源做下载嗅探；本地 file:// 文件（安全作用域打开）直接交给 WebView 展示
        let respScheme = resp.url?.scheme?.lowercased() ?? ""
        guard respScheme == "http" || respScheme == "https" else {
            decisionHandler(.allow)
            return
        }
        // 主框架：明确 attachment，或 PDF/压缩包/安装包等非媒体文件，直接嗅探下载，避免 WKWebView 打不开或只显示空白
        if navigationResponse.isForMainFrame {
            if (attachment || DownloadManager.isMainFrameDownload(mime: mime, ext: ext)), let u = resp.url {
                decisionHandler(.cancel)
                startDownload(url: u)
                return
            }
            decisionHandler(.allow)
            return
        }
        // 子框架：只嗅探明确的附件/文档/压缩包/安装包，避免把 iframe 里的页面、图片、音视频误判为下载
        if attachment || DownloadManager.isSubframeDownload(mime: mime, ext: ext) {
            decisionHandler(.cancel)
            if let u = resp.url {
                startDownload(url: u)
            }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        estimatedProgress = 0.05
        nextPageURL = nil
        prevPageURL = nil
        nextPageNeedsXHR = false
        prevPageNeedsXHR = false
        pickerActive = false   // 新文档里不会有点选层，重置状态避免按钮与实际相反
        delegate?.tabDidUpdate(self)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        estimatedProgress = 1
        if let u = webView.url {
            url = u
            let h = (u.host ?? "").lowercased()
            if h != injectedHost {
                // 发生跨域重定向等情况时，为后续页面刷新注入配置（不重载当前页）
                reloadInjectedScripts(for: u)
            }
        }
        if let t = webView.title, !t.isEmpty {
            title = t
        } else if title.isEmpty || title == "新标签页" {
            title = url.host ?? "新标签页"
        }
        if AppSettings.shared.bingPagination && isBing {
            webView.evaluateJavaScript(JSAssets.bingPaginationJS, completionHandler: nil)
        }
        if AppSettings.shared.sniffEnabled {
            // 重复执行是幂等的：已安装则直接重新扫描上报一次，补抓异步渲染出来的文件链接
            webView.evaluateJavaScript(JSAssets.sniffJS, completionHandler: nil)
        }
        webView.evaluateJavaScript(JSAssets.videoScanJS, completionHandler: nil)
        AppSettings.shared.addHistory(title: title, url: url.absoluteString)
        delegate?.tabDidUpdate(self)
        // 注入自检：若 bridgeJS 没有跑到（例如新文档未拾取到刚注册的脚本），重整一次并重载
        let currentURLString = url.absoluteString
        webView.evaluateJavaScript("!!window.__pagerReady") { [weak self] result, _ in
            guard let self = self, let ready = result as? Bool, ready == false else { return }
            guard self.injectionRetriedURL != currentURLString else { return }
            self.reloadInjectedScripts(for: self.url)
            self.injectionRetriedURL = currentURLString   // 必须在 reloadInjectedScripts 之后设置（它内部会清空）
            self.webView.reload()
        }
    }

    /// 取消导航（下载嗅探、打开新标签）或策略变更产生的 -999 / 102 不是真正的加载失败
    private func isIgnorableNavigationError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return true }
        if ns.domain == "WebKitErrorDomain" && (ns.code == 102 || ns.code == 101) { return true }
        return false
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        delegate?.tabDidUpdate(self)
        if isIgnorableNavigationError(error) { return }
        AppSettings.shared.addLog("加载失败：\(error.localizedDescription)", source: "Web")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        delegate?.tabDidUpdate(self)
        if isIgnorableNavigationError(error) { return }
        AppSettings.shared.addLog("加载失败：\(error.localizedDescription)", source: "Web")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // WebContent 进程因内存不足等原因崩溃时页面会白屏，自动重载恢复
        AppSettings.shared.addLog("页面进程终止，自动重载", source: "Web")
        isLoading = false
        webView.reload()
    }

    // MARK: - WKUIDelegate

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = navigationAction.request.url {
            delegate?.tab(self, didRequestNewTab: u)
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let ac = UIAlertController(title: "网页提示", message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        presentOnTop(ac) { completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let ac = UIAlertController(title: "确认", message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        ac.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
        presentOnTop(ac) { completionHandler(false) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let ac = UIAlertController(title: "输入", message: prompt, preferredStyle: .alert)
        ac.addTextField { $0.text = defaultText }
        ac.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
        ac.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(ac.textFields?.first?.text) })
        presentOnTop(ac) { completionHandler(nil) }
    }

    /// 若此刻无法弹出（已有弹窗正在切换），必须回调 fallback 释放 WebKit 等待，否则网页 JS 会卡死
    private func presentOnTop(_ ac: UIAlertController, fallback: @escaping () -> Void) {
        guard let top = topViewController(), top.presentedViewController == nil else {
            fallback()
            return
        }
        top.present(ac, animated: true)
    }
}
