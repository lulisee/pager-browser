import Foundation
import UIKit
import WebKit

protocol BrowserTabDelegate: AnyObject {
    func tabDidUpdate(_ tab: BrowserTab)
    func tab(_ tab: BrowserTab, didRequestNewTab url: URL)
    func tab(_ tab: BrowserTab, didPickBlockSelector selector: String, host: String, text: String)
    func tab(_ tab: BrowserTab, didScanTokens items: [[String: String]])
    func tab(_ tab: BrowserTab, didTriggerShare fileURL: URL)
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
    let webView: WKWebView
    weak var delegate: BrowserTabDelegate?

    var title: String = "新标签页"
    var url: URL = AppSettings.homeURL
    var isLoading: Bool = false
    var estimatedProgress: Double = 0
    var nextPageURL: URL?
    var prevPageURL: URL?

    private let receiver = BridgeReceiver()
    private var injectedHost: String?   // 最近一次注入脚本所针对的 host，避免重复重建
    private var injectionRetriedURL: String?   // 注入自检重试记录，防止死循环

    init(delegate: BrowserTabDelegate?, initialURL: URL? = nil) {
        self.delegate = delegate
        let config = WKWebViewConfiguration()
        config.websiteDataStore = AppSettings.shared.privateMode ? .nonPersistent() : .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.preferences.minimumFontSize = 0
        let cc = WKUserContentController()
        config.userContentController = cc
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.allowsBackForwardNavigationGestures = true
        wv.allowsLinkPreview = true
        wv.scrollView.contentInsetAdjustmentBehavior = .automatic
        self.webView = wv
        let start = initialURL ?? AppSettings.homeURL
        self.url = start
        super.init()
        // super.init 之后才能访问 self 的其他属性；用 webView 生效后的 contentController 注册消息通道
        let liveCC = webView.configuration.userContentController
        liveCC.add(receiver, name: "pagerPicker")
        liveCC.add(receiver, name: "pagerBridge")
        receiver.tab = self
        wv.navigationDelegate = self
        wv.uiDelegate = self
        addProgressObserver()
        reloadInjectedScripts(for: start)
        webView.load(URLRequest(url: start))
    }

    deinit {
        webView.removeObserver(self, forKeyPath: #keyPath(WKWebView.estimatedProgress))
        webView.configuration.userContentController.removeAllUserScripts()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "pagerPicker")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "pagerBridge")
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                               change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        if keyPath == #keyPath(WKWebView.estimatedProgress) {
            estimatedProgress = webView.estimatedProgress
            delegate?.tabDidUpdate(self)
        }
    }

    private func addProgressObserver() {
        webView.addObserver(self, forKeyPath: #keyPath(WKWebView.estimatedProgress), options: .new, context: nil)
    }

    // MARK: - 导航

    func load(_ target: URL) {
        let allowed = ["http", "https", "file", "about", "data"]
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
        reloadInjectedScripts(for: u)
        webView.load(URLRequest(url: u))
        delegate?.tabDidUpdate(self)
    }

    func search(_ query: String) {
        guard let u = AppSettings.bingSearchURL(query) else { return }
        load(u)
    }

    func goBack() { if webView.canGoBack { webView.goBack() } }
    func goForward() { if webView.canGoForward { webView.goForward() } }
    func reloadPage() { reloadInjectedScripts(for: url); webView.reload() }

    func currentUA() -> String? {
        let s = AppSettings.shared
        if s.useCustomUA { return s.customUA }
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

    // MARK: - 脚本注入

    private var isBing: Bool {
        url.host?.lowercased().contains("bing.com") ?? false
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

        if s.csdnBlock && host.lowercased().contains("csdn.net") {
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
        if s.bingMobileCSS && host.lowercased().contains("bing.com") && s.desktopMode {
            cc.addUserScript(WKUserScript(source: JSAssets.bingMobileCSS,
                                          injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        if s.bingPagination && host.lowercased().contains("bing.com") {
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
        webView.evaluateJavaScript(JSAssets.pickerJS) { _, error in
            if let error = error { AppSettings.shared.addLog("点选模式失败：\(error)", source: "Picker") }
        }
    }

    func scanTokens() {
        webView.evaluateJavaScript(JSAssets.tokenScanJS, completionHandler: nil)
    }

    func findInPage(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let escaped = trimmed
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
        let js = #"""
        (function(){
          document.querySelectorAll('mark.pager-find').forEach(function(m){
            m.replaceWith(document.createTextNode(m.textContent));
          });
          document.normalize();
          var q = '@@KEY@@';
          if(!q) return 0;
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
          var first = document.querySelector('mark.pager-find');
          if(first) first.scrollIntoView({block:'center'});
          return count;
        })();
        """#.replacingOccurrences(of: "@@KEY@@", with: escaped)
        webView.evaluateJavaScript(js) { result, _ in
            if let n = result as? Int {
                delegate?.tabDidUpdate(self)
                AppSettings.shared.addLog("页内查找 '\(keyword)' 命中 \(n) 处", source: "Find")
            }
        }
    }

    func clearFind() {
        webView.evaluateJavaScript(#"""
        document.querySelectorAll('mark.pager-find').forEach(function(m){ m.replaceWith(document.createTextNode(m.textContent)); });
        document.normalize();
        """#, completionHandler: nil)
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

    func handle(message: WKScriptMessage) {
        if message.name == "pagerPicker" {
            guard let dict = message.body as? [String: Any],
                  let sel = dict["selector"] as? String,
                  let host = dict["host"] as? String else { return }
            delegate?.tab(self, didPickBlockSelector: sel, host: host,
                          text: (dict["text"] as? String) ?? "")
            return
        }
        guard let dict = message.body as? [String: Any], let action = dict["action"] as? String else { return }
        switch action {
        case "pagination":
            nextPageURL = (dict["next"] as? String).flatMap { URL(string: $0) }
            prevPageURL = (dict["prev"] as? String).flatMap { URL(string: $0) }
            delegate?.tabDidUpdate(self)
        case "gmSet":
            if let k = dict["key"] as? String, let v = dict["value"] as? String {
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
            if let b64 = dict["base64"] as? String, let name = dict["name"] as? String {
                DownloadManager.shared.saveBlob(base64: b64, name: name,
                                                mime: (dict["mime"] as? String) ?? "application/octet-stream")
            }
        case "linkDownload":
            if let u = (dict["url"] as? String).flatMap({ URL(string: $0) }) {
                startDownload(url: u, name: dict["name"] as? String)
            }
        default: break
        }
    }

    private func handleGMXHR(_ dict: [String: Any]) {
        guard let id = dict["id"] as? String, let u = (dict["url"] as? String).flatMap({ URL(string: $0) }) else { return }
        var req = URLRequest(url: u)
        req.httpMethod = (dict["method"] as? String) ?? "GET"
        if let headers = dict["headers"] as? [String: String] {
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        }
        if let data = dict["data"] as? String, !data.isEmpty { req.httpBody = data.data(using: .utf8) }
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, error in
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let payload: [String: Any] = [
                "status": status,
                "statusText": (resp as? HTTPURLResponse)?.statusCode == 200 ? "OK" : "Error",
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

    private func cookieHeader(completion: @escaping (String) -> Void) {
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            let host = self.url.host?.lowercased() ?? ""
            let matched = cookies.filter { c in
                let domain = c.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                if domain.isEmpty { return false }
                return host == domain || host.hasSuffix("." + domain)
            }
            completion(matched.map { "\($0.name)=\($0.value)" }.joined(separator: "; "))
        }
    }

    func startDownload(url: URL, name: String? = nil) {
        cookieHeader { header in
            // 失败日志已在 DownloadManager 内记录，这里不再重复写
            DownloadManager.shared.download(url: url, suggestedName: name,
                                            mime: "", cookieHeader: header, completion: nil)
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
        // 主框架：只有明确 attachment 才下载，普通页面照常展示
        if navigationResponse.isForMainFrame {
            if attachment, let u = resp.url {
                decisionHandler(.cancel)
                startDownload(url: u)
                return
            }
            decisionHandler(.allow)
            return
        }
        // 子框架：按 MIME / 扩展名嗅探
        if attachment || DownloadManager.isDownloadable(mime: mime, ext: ext) {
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
        if let t = webView.title, !t.isEmpty { title = t }
        if AppSettings.shared.bingPagination && isBing {
            webView.evaluateJavaScript(JSAssets.bingPaginationJS, completionHandler: nil)
        }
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

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        delegate?.tabDidUpdate(self)
        if (error as NSError).code == NSURLErrorCancelled { return }
        AppSettings.shared.addLog("加载失败：\(error.localizedDescription)", source: "Web")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        delegate?.tabDidUpdate(self)
        if (error as NSError).code != NSURLErrorCancelled {
            AppSettings.shared.addLog("加载失败：\(error.localizedDescription)", source: "Web")
        }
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
        showAlert(title: "网页提示", message: message, completion: completionHandler)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let ac = UIAlertController(title: "确认", message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        ac.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
        presentOnTop(ac)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let ac = UIAlertController(title: "输入", message: prompt, preferredStyle: .alert)
        ac.addTextField { $0.text = defaultText }
        ac.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
        ac.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(ac.textFields?.first?.text) })
        presentOnTop(ac)
    }

    private func showAlert(title: String, message: String, completion: @escaping () -> Void) {
        let ac = UIAlertController(title: title, message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "好", style: .default) { _ in completion() })
        presentOnTop(ac)
    }

    private func presentOnTop(_ ac: UIAlertController) {
        guard let top = topViewController(), top.presentedViewController == nil else { return }
        top.present(ac, animated: true)
    }
}
