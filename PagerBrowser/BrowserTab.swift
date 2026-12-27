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

    init(delegate: BrowserTabDelegate?) {
        self.delegate = delegate
        let config = WKWebViewConfiguration()
        config.websiteDataStore = AppSettings.shared.privateMode ? .nonPersistent() : .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.preferences.minimumFontSize = 0
        let cc = WKUserContentController()
        cc.add(receiver, name: "pagerPicker")
        cc.add(receiver, name: "pagerBridge")
        config.userContentController = cc
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.allowsBackForwardNavigationGestures = true
        wv.allowsLinkPreview = true
        wv.scrollView.contentInsetAdjustmentBehavior = .automatic
        self.webView = wv
        super.init()
        receiver.tab = self
        wv.navigationDelegate = self
        wv.uiDelegate = self
        addProgressObserver()
        reloadInjectedScripts(for: url)
        load(url)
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
        let u = target.absoluteString.hasPrefix("http") ? target : URL(string: "https://" + target.absoluteString) ?? target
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
    private var isCSDN: Bool {
        url.host?.lowercased().contains("csdn.net") ?? false
    }

    func reloadInjectedScripts(for target: URL) {
        applyUA()
        let cc = webView.configuration.userContentController
        cc.removeAllUserScripts()
        let s = AppSettings.shared
        let host = target.host ?? ""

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
        let escaped = keyword.replacingOccurrences(of: "'", with: "\\'")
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
        guard let u = url.absoluteString.hasPrefix("http") ? url : nil else { return }
        let vc = UIActivityViewController(activityItems: [title, u], applicationActivities: nil)
        if let root = UIApplication.shared.windows.first?.rootViewController {
            vc.popoverPresentationController?.sourceView = root.view
            vc.popoverPresentationController?.sourceRect = CGRect(x: root.view.bounds.midX,
                                                                 y: root.view.bounds.midY, width: 1, height: 1)
            root.present(vc, animated: true)
        }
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
            if let items = dict["items"] as? [[String: String]] {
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
            let json = String(data: jsonData, encoding: .utf8) ?? "{}"
            DispatchQueue.main.async {
                self?.webView.evaluateJavaScript(
                    "if(window.__gmCallbacks && window.__gmCallbacks['\(id)']) { window.__gmCallbacks['\(id)'](\(json)); delete window.__gmCallbacks['\(id)']; }",
                    completionHandler: nil)
            }
        }.resume()
    }

    private func cookieHeader(completion: @escaping (String) -> Void) {
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            let host = self.url.host?.lowercased() ?? ""
            let matched = cookies.filter { c in
                host == c.domain || host.hasSuffix("." + c.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")))
            }
            completion(matched.map { "\($0.name)=\($0.value)" }.joined(separator: "; "))
        }
    }

    func startDownload(url: URL, name: String? = nil) {
        cookieHeader { header in
            DownloadManager.shared.download(url: url, suggestedName: name,
                                            mime: "", cookieHeader: header) { result in
                if case .failure(let err) = result {
                    AppSettings.shared.addLog("下载失败：\(err.message)", source: "Download")
                }
            }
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
            UIApplication.shared.open(target, options: [:], completionHandler: nil)
            decisionHandler(.cancel); return
        }
        if navigationAction.navigationType == .linkActivated && navigationAction.targetFrame == nil {
            delegate?.tab(self, didRequestNewTab: target)
            decisionHandler(.cancel); return
        }
        if target.absoluteString != url.absoluteString {
            url = target
            reloadInjectedScripts(for: target)
            delegate?.tabDidUpdate(self)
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
        if !navigationResponse.isForMainFrame &&
            (attachment || DownloadManager.isDownloadable(mime: mime, ext: ext)) {
            decisionHandler(.cancel)
            if let u = navigationResponse.request.url ?? resp.url {
                startDownload(url: u)
            }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        estimatedProgress = 0.05
        delegate?.tabDidUpdate(self)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        estimatedProgress = 1
        if let u = webView.url { url = u }
        if let t = webView.title, !t.isEmpty { title = t }
        if AppSettings.shared.bingPagination && isBing {
            webView.evaluateJavaScript(JSAssets.bingPaginationJS, completionHandler: nil)
        }
        AppSettings.shared.addHistory(title: title, url: url.absoluteString)
        delegate?.tabDidUpdate(self)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        delegate?.tabDidUpdate(self)
        AppSettings.shared.addLog("加载失败：\(error.localizedDescription)", source: "Web")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        delegate?.tabDidUpdate(self)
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
        var top = UIApplication.shared.windows.first?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        top?.present(ac, animated: true)
    }
}
