import Foundation
import UIKit
import WebKit

final class ViewController: UIViewController, BrowserTabDelegate, UITextFieldDelegate {

    private var tabs: [BrowserTab] = []
    private var currentIndex: Int = 0
    private var current: BrowserTab? { tabs.indices.contains(currentIndex) ? tabs[currentIndex] : nil }

    private let tabStrip = UIScrollView()
    private let tabStack = UIStackView()
    private let addressField = UITextField()
    private let progressBar = UIProgressView(progressViewStyle: .bar)
    private let webContainer = UIView()
    private let pagingBar = UIView()
    private let prevButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)
    private let pageLabel = UILabel()

    private var lastTabTitles: [String] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationController?.setNavigationBarHidden(true, animated: false)
        buildUI()
        addNewTab()
        NotificationCenter.default.addObserver(self, selector: #selector(handleExternalURL(_:)),
                                               name: .pagerOpenExternalURL, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleDownloadFinished(_:)),
                                               name: .pagerDownloadFinished, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSettingsChanged),
                                               name: .pagerSettingsChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleScriptsChanged),
                                               name: .pagerScriptsChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleRulesChanged),
                                               name: .pagerRulesChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleLoadURL(_:)),
                                               name: .pagerLoadURL, object: nil)
    }

    // MARK: - UI

    private func buildUI() {
        tabStrip.showsHorizontalScrollIndicator = false
        tabStrip.backgroundColor = UIColor(red: 0.94, green: 0.95, blue: 0.97, alpha: 1)
        tabStack.axis = .horizontal
        tabStack.spacing = 6
        tabStack.alignment = .center
        tabStack.translatesAutoresizingMaskIntoConstraints = false
        tabStrip.addSubview(tabStack)
        NSLayoutConstraint.activate([
            tabStack.leadingAnchor.constraint(equalTo: tabStrip.contentLayoutGuide.leadingAnchor, constant: 8),
            tabStack.trailingAnchor.constraint(equalTo: tabStrip.contentLayoutGuide.trailingAnchor, constant: -8),
            tabStack.topAnchor.constraint(equalTo: tabStrip.frameLayoutGuide.topAnchor, constant: 7),
            tabStack.bottomAnchor.constraint(equalTo: tabStrip.frameLayoutGuide.bottomAnchor, constant: -7),
            tabStack.heightAnchor.constraint(equalToConstant: 28)
        ])

        let addTabButton = UIButton(type: .system)
        addTabButton.tag = 999
        addTabButton.setTitle("＋", for: .normal)
        addTabButton.titleLabel?.font = .systemFont(ofSize: 20, weight: .medium)
        addTabButton.widthAnchor.constraint(equalToConstant: 36).isActive = true
        addTabButton.addTarget(self, action: #selector(addNewTab), for: .touchUpInside)
        tabStack.addArrangedSubview(addTabButton)

        let topRow = UIStackView()
        topRow.axis = .horizontal
        topRow.spacing = 6
        topRow.alignment = .center
        addressField.placeholder = "搜索 Bing 或输入网址"
        addressField.keyboardType = .webSearch
        addressField.autocapitalizationType = .none
        addressField.autocorrectionType = .no
        addressField.returnKeyType = .go
        addressField.clearButtonMode = .whileEditing
        addressField.font = .systemFont(ofSize: 15)
        addressField.backgroundColor = UIColor(red: 0.94, green: 0.95, blue: 0.97, alpha: 1)
        addressField.layer.cornerRadius = 9
        addressField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        addressField.leftViewMode = .always
        addressField.delegate = self
        let refreshBtn = UIButton(type: .system)
        refreshBtn.setTitle("↻", for: .normal)
        refreshBtn.titleLabel?.font = .systemFont(ofSize: 20)
        refreshBtn.widthAnchor.constraint(equalToConstant: 34).isActive = true
        refreshBtn.addTarget(self, action: #selector(refreshPage), for: .touchUpInside)
        topRow.addArrangedSubview(addressField)
        topRow.addArrangedSubview(refreshBtn)

        let toolbar = UIStackView()
        toolbar.axis = .horizontal
        toolbar.distribution = .equalSpacing
        toolbar.alignment = .center
        toolbar.spacing = 4
        func button(_ title: String, _ action: Selector) -> UIButton {
            let b = UIButton(type: .system)
            b.setTitle(title, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 17)
            b.addTarget(self, action: action, for: .touchUpInside)
            return b
        }
        let back = button("‹", #selector(goBack))
        let fwd = button("›", #selector(goForward))
        let home = button("⌂", #selector(goHome))
        let picker = button("⊘", #selector(togglePicker))
        let find = button("⌕", #selector(findInPage))
        let share = button("↗", #selector(sharePage))
        let menu = button("⋯", #selector(openMenu))
        [back, fwd, home, picker, find, share, menu].forEach { toolbar.addArrangedSubview($0) }

        progressBar.trackTintColor = .clear
        progressBar.progressTintColor = UIColor(red: 0.08, green: 0.35, blue: 0.68, alpha: 1)

        prevButton.setTitle("‹ 上一页", for: .normal)
        nextButton.setTitle("下一页 ›", for: .normal)
        prevButton.addTarget(self, action: #selector(goPrevPage), for: .touchUpInside)
        nextButton.addTarget(self, action: #selector(goNextPage), for: .touchUpInside)
        pageLabel.font = .systemFont(ofSize: 12)
        pageLabel.textColor = .secondaryLabel
        pageLabel.textAlignment = .center
        let pagingStack = UIStackView(arrangedSubviews: [prevButton, pageLabel, nextButton])
        pagingStack.axis = .horizontal
        pagingStack.alignment = .center
        pagingStack.distribution = .equalSpacing
        pagingStack.translatesAutoresizingMaskIntoConstraints = false
        pagingBar.addSubview(pagingStack)
        pagingBar.backgroundColor = UIColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1)
        pagingBar.layer.borderWidth = 0.5
        pagingBar.layer.borderColor = UIColor.separator.cgColor
        NSLayoutConstraint.activate([
            pagingStack.leadingAnchor.constraint(equalTo: pagingBar.leadingAnchor, constant: 16),
            pagingStack.trailingAnchor.constraint(equalTo: pagingBar.trailingAnchor, constant: -16),
            pagingStack.topAnchor.constraint(equalTo: pagingBar.topAnchor),
            pagingStack.bottomAnchor.constraint(equalTo: pagingBar.bottomAnchor)
        ])

        let header = UIStackView(arrangedSubviews: [tabStrip, topRow, toolbar])
        header.axis = .vertical
        header.spacing = 6
        header.translatesAutoresizingMaskIntoConstraints = false

        let main = UIStackView(arrangedSubviews: [header, progressBar, webContainer, pagingBar])
        main.axis = .vertical
        main.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(main)
        // 可隐藏的 arrangedSubview：高度约束用 999，避免 StackView 折叠隐藏视图时冲突
        let progressHeight = progressBar.heightAnchor.constraint(equalToConstant: 2)
        progressHeight.priority = UILayoutPriority(999)
        let pagingHeight = pagingBar.heightAnchor.constraint(equalToConstant: 44)
        pagingHeight.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            main.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            main.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            main.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            main.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            tabStrip.heightAnchor.constraint(equalToConstant: 42),
            topRow.heightAnchor.constraint(equalToConstant: 36),
            toolbar.heightAnchor.constraint(equalToConstant: 38),
            progressHeight,
            pagingHeight
        ])
        // 让网页容器在垂直 Stack 中吃掉剩余高度
        webContainer.setContentHuggingPriority(UILayoutPriority(1), for: .vertical)
        webContainer.setContentCompressionResistancePriority(UILayoutPriority(1), for: .vertical)
        let heightHint = webContainer.heightAnchor.constraint(equalTo: view.heightAnchor, constant: -190)
        heightHint.priority = UILayoutPriority(250)
        heightHint.isActive = true
    }

    // MARK: - 标签页

    @objc func addNewTab() {
        let tab = BrowserTab(delegate: self)
        tabs.append(tab)
        switchTo(tabs.count - 1)
    }

    private func closeTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        let wasCurrent = index == currentIndex
        let tab = tabs.remove(at: index)
        tab.webView.removeFromSuperview()
        if tabs.isEmpty {
            currentIndex = 0
            addNewTab()
            return
        }
        if wasCurrent {
            // 关掉当前标签：显示它后面（或最后一个）标签
            if currentIndex >= tabs.count { currentIndex = tabs.count - 1 }
            switchTo(currentIndex)
        } else {
            if index < currentIndex { currentIndex -= 1 }
            rebuildTabStrip()
            updateUI()
        }
    }

    private func switchTo(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        current?.stopPicker()
        // 清空容器里所有旧 webView，避免关闭其他标签/切换时残留下层幽灵视图
        webContainer.subviews.forEach { $0.removeFromSuperview() }
        currentIndex = index
        let tab = tabs[index]
        let wv = tab.webView
        // 用 autoresizing 代替约束，避免切换标签后旧约束残留在容器上
        wv.translatesAutoresizingMaskIntoConstraints = true
        wv.frame = webContainer.bounds
        wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webContainer.addSubview(wv)
        rebuildTabStrip()
        updateUI()
    }

    private func rebuildTabStrip() {
        tabStack.arrangedSubviews.forEach { if $0.tag != 999 { $0.removeFromSuperview() } }
        lastTabTitles = tabs.map { $0.title }
        for (idx, tab) in tabs.enumerated() {
            let btn = UIButton(type: .system)
            let text = tab.title.isEmpty ? "标签 \(idx + 1)" : tab.title
            btn.setTitle(String(text.prefix(12)), for: .normal)
            btn.titleLabel?.font = .systemFont(ofSize: 12)
            btn.tag = 1000 + idx
            btn.backgroundColor = idx == currentIndex ? .systemBackground : .clear
            btn.layer.cornerRadius = 7
            btn.widthAnchor.constraint(equalToConstant: 96).isActive = true
            btn.heightAnchor.constraint(equalToConstant: 28).isActive = true
            btn.addTarget(self, action: #selector(tabTapped(_:)), for: .touchUpInside)
            let long = UILongPressGestureRecognizer(target: self, action: #selector(tabLongPressed(_:)))
            btn.addGestureRecognizer(long)
            tabStack.insertArrangedSubview(btn, at: idx)
        }
    }

    @objc private func tabTapped(_ sender: UIButton) {
        let idx = sender.tag - 1000
        if tabs.indices.contains(idx) { switchTo(idx) }
    }

    @objc private func tabLongPressed(_ sender: UILongPressGestureRecognizer) {
        guard sender.state == .began, let btn = sender.view as? UIButton else { return }
        let idx = btn.tag - 1000
        guard tabs.indices.contains(idx) else { return }
        let ac = UIAlertController(title: "标签操作", message: tabs[idx].title, preferredStyle: .actionSheet)
        ac.addAction(UIAlertAction(title: "关闭此标签", style: .destructive) { [weak self] _ in self?.closeTab(at: idx) })
        ac.addAction(UIAlertAction(title: "关闭其他标签", style: .default) { [weak self] _ in
            guard let self = self, self.tabs.indices.contains(idx) else { return }
            let keep = self.tabs[idx]
            self.current?.stopPicker()
            self.tabs = [keep]
            self.currentIndex = 0
            self.switchTo(0)
        })
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        ac.popoverPresentationController?.sourceView = btn
        ac.popoverPresentationController?.sourceRect = btn.bounds
        present(ac, animated: true)
    }

    // MARK: - 工具栏动作

    @objc private func goBack() { current?.goBack() }
    @objc private func goForward() { current?.goForward() }
    @objc private func refreshPage() { current?.reloadPage() }
    @objc private func goHome() { current?.load(AppSettings.homeURL) }
    @objc private func goPrevPage() { if let u = current?.prevPageURL { current?.load(u) } }
    @objc private func goNextPage() { if let u = current?.nextPageURL { current?.load(u) } }
    @objc private func sharePage() { current?.sharePage() }

    @objc private func togglePicker() {
        guard let tab = current else { return }
        let entering = !tab.pickerActive
        tab.togglePicker()
        showToast(entering ? "已进入点选屏蔽模式" : "已退出点选模式")
    }

    @objc private func findInPage() {
        let ac = UIAlertController(title: "页内查找", message: nil, preferredStyle: .alert)
        ac.addTextField { $0.placeholder = "输入要查找的文字" }
        ac.addAction(UIAlertAction(title: "查找", style: .default) { [weak self] _ in
            self?.current?.findInPage(ac.textFields?.first?.text ?? "")
        })
        ac.addAction(UIAlertAction(title: "清除高亮", style: .default) { [weak self] _ in
            self?.current?.clearFind()
        })
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(ac, animated: true)
    }

    @objc func openMenu() {
        let ac = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        let mode = AppSettings.shared.desktopMode ? "切换到手机版" : "切换到电脑版（可翻页）"
        ac.addAction(UIAlertAction(title: mode, style: .default) { [weak self] _ in
            AppSettings.shared.desktopMode.toggle()
            self?.applyGlobalSettings()
        })
        ac.addAction(UIAlertAction(title: "自定义 User-Agent", style: .default) { [weak self] _ in
            self?.pushPanel(UAViewController())
        })
        ac.addAction(UIAlertAction(title: "点选屏蔽广告", style: .default) { [weak self] _ in self?.togglePicker() })
        ac.addAction(UIAlertAction(title: "屏蔽规则管理", style: .default) { [weak self] _ in
            self?.pushPanel(RuleListViewController())
        })
        ac.addAction(UIAlertAction(title: "脚本管理器（本地 / 网络）", style: .default) { [weak self] _ in
            self?.pushPanel(ScriptListViewController())
        })
        ac.addAction(UIAlertAction(title: "Cookie / Token 提取", style: .default) { [weak self] _ in
            self?.pushPanel(CookieViewController(tab: self?.current))
        })
        ac.addAction(UIAlertAction(title: "下载与文件嗅探", style: .default) { [weak self] _ in
            self?.pushPanel(DownloadListViewController())
        })
        ac.addAction(UIAlertAction(title: "添加当前页到书签", style: .default) { [weak self] _ in
            guard let tab = self?.current else { return }
            var list = AppSettings.shared.bookmarks
            if !list.contains(where: { $0.url == tab.url.absoluteString }) {
                list.insert(Bookmark(title: tab.title, url: tab.url.absoluteString, date: Date()), at: 0)
                AppSettings.shared.bookmarks = list
                self?.showToast("已添加书签")
            } else { self?.showToast("该页面已在书签中") }
        })
        ac.addAction(UIAlertAction(title: "书签与历史", style: .default) { [weak self] _ in
            self?.pushPanel(BookmarkHistoryViewController())
        })
        ac.addAction(UIAlertAction(title: "运行日志", style: .default) { [weak self] _ in
            self?.pushPanel(LogViewController())
        })
        ac.addAction(UIAlertAction(title: AppSettings.shared.privateMode ? "关闭隐私模式" : "开启隐私模式",
                                   style: .default) { [weak self] _ in
            AppSettings.shared.privateMode.toggle()
            self?.showToast("隐私模式已\(AppSettings.shared.privateMode ? "开启（新标签页生效）" : "关闭")")
        })
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        ac.popoverPresentationController?.sourceView = view
        ac.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.width - 30, y: 100, width: 1, height: 1)
        present(ac, animated: true)
    }

    private func pushPanel(_ vc: UIViewController, attempt: Int = 0) {
        // 从 actionSheet 动作里点出来时，sheet 尚在收起动画中；立刻 present 会因 "already presenting" 静默失败
        if presentedViewController != nil && attempt < 10 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.pushPanel(vc, attempt: attempt + 1)
            }
            return
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.large()]
        }
        present(nav, animated: true)
    }

    private func showToast(_ text: String) {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        label.textAlignment = .center
        label.layer.cornerRadius = 8
        label.clipsToBounds = true
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -60),
            label.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.86),
            label.heightAnchor.constraint(equalToConstant: 34)
        ])
        UIView.animate(withDuration: 0.25, delay: 1.8, options: .curveEaseOut, animations: {
            label.alpha = 0
        }) { _ in label.removeFromSuperview() }
    }

    // MARK: - UITextFieldDelegate

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        guard let raw = textField.text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            textField.resignFirstResponder(); return true
        }
        textField.resignFirstResponder()
        let lower = raw.lowercased()
        let looksLikeURL = raw.contains(".") || raw.contains("://") || lower.hasPrefix("localhost")
        if raw.contains(" ") || !looksLikeURL {
            current?.search(raw)
        } else {
            let target = URL(string: raw) ?? URL(string: "https://" + (raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? raw))
            if let target = target { current?.load(target) } else { current?.search(raw) }
        }
        return true
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        // 取消输入时把地址栏恢复为当前页面地址
        updateUI()
    }

    // MARK: - 状态同步

    private func updateUI() {
        guard let tab = current else { return }
        // 用户正在输入地址栏时不覆盖其内容
        if !addressField.isFirstResponder, addressField.text != tab.url.absoluteString {
            addressField.text = tab.url.absoluteString
        }
        progressBar.setProgress(Float(tab.estimatedProgress), animated: true)
        progressBar.isHidden = tab.estimatedProgress >= 0.999
        let host = tab.url.host?.lowercased() ?? ""
        let isBing = host == "bing.com" || host.hasSuffix(".bing.com")
        let showPaging = AppSettings.shared.bingPagination && isBing && AppSettings.shared.desktopMode
        pagingBar.isHidden = !showPaging
        prevButton.isEnabled = tab.prevPageURL != nil
        nextButton.isEnabled = tab.nextPageURL != nil
        if let first = tab.url.absoluteString.range(of: "first=") {
            let tail = String(tab.url.absoluteString[first.upperBound...])
            let num = Int(tail.prefix(while: { $0.isNumber })) ?? 1
            pageLabel.text = "第 \(max(1, (num - 1) / 10 + 1)) 页"
        } else {
            pageLabel.text = "Bing 门户"
        }
        navigationController?.setNavigationBarHidden(true, animated: false)
    }

    func tabDidUpdate(_ tab: BrowserTab) {
        // 标题变化（包括后台标签加载完成）都要同步到标签条，不能只处理当前标签
        let titles = tabs.map { $0.title }
        if titles != lastTabTitles {
            lastTabTitles = titles
            rebuildTabStrip()
        }
        guard tab === current else { return }
        updateUI()
    }

    func tab(_ tab: BrowserTab, didRequestNewTab url: URL) {
        let newTab = BrowserTab(delegate: self, initialURL: url)
        tabs.append(newTab)
        switchTo(tabs.count - 1)
    }

    func tab(_ tab: BrowserTab, didPickBlockSelector selector: String, host: String, text: String) {
        tab.pickerActive = false
        // 规则统一挂到当前主页面的域名下，避免在 iframe 中点选后规则挂错域名
        let effectiveHost = (tab.url.host ?? host).lowercased()
        RuleManager.shared.add(selector: selector, host: effectiveHost)
        // 用该域名下的完整规则重建样式表，避免后一条把前一条覆盖掉
        let all = RuleManager.shared.selectors(forHost: effectiveHost)
        tab.webView.evaluateJavaScript(JSAssets.elementBlockCSS(all), completionHandler: nil)
        showToast("已屏蔽：\(String(text.prefix(20)))")
    }

    func tab(_ tab: BrowserTab, didScanTokens items: [[String: String]]) {
        let vc = TokenResultViewController(items: items)
        if let nav = presentedViewController as? UINavigationController {
            nav.pushViewController(vc, animated: true)
        } else {
            pushPanel(vc)
        }
    }

    func tab(_ tab: BrowserTab, didTriggerShare fileURL: URL) {
        DownloadManager.share(fileURL: fileURL, from: self)
    }

    // MARK: - 通知

    @objc private func handleExternalURL(_ note: Notification) {
        guard let url = note.object as? URL else { return }
        if url.pathExtension.lowercased() == "js" || url.absoluteString.hasSuffix(".user.js") {
            let result = ScriptManager.shared.addLocalFile(url)
            switch result {
            case .success(let s): showToast("已导入脚本：\(s.name)（默认关闭）")
            case .failure(let err): showToast(err.message)
            }
        } else if let current = self.current {
            tab(current, didRequestNewTab: url)
        } else {
            let newTab = BrowserTab(delegate: self, initialURL: url)
            tabs.append(newTab)
            switchTo(tabs.count - 1)
        }
    }

    @objc private func handleDownloadFinished(_ note: Notification) {
        guard let rec = note.object as? DownloadRecord else { return }
        guard presentedViewController == nil else { return }   // 已有弹窗时不叠加，记录仍在下载列表中
        let ac = UIAlertController(title: "已嗅探到文件", message: "\(rec.filename)（\(rec.size / 1024) KB）",
                                   preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "分享 / 另存为", style: .default) { [weak self] _ in
            guard let self = self else { return }
            presentAfterDismiss(from: self) {
                DownloadManager.share(fileURL: URL(fileURLWithPath: rec.localPath), from: self)
            }
        })
        ac.addAction(UIAlertAction(title: "稍后", style: .cancel))
        present(ac, animated: true)
    }

    @objc private func handleSettingsChanged() { applyGlobalSettings() }

    private func applyGlobalSettings() {
        tabs.forEach { $0.applySettingsAndReload() }
        updateUI()
    }

    @objc private func handleScriptsChanged() { current?.applySettingsAndReload() }
    @objc private func handleRulesChanged() { current?.applySettingsAndReload() }

    @objc private func handleLoadURL(_ note: Notification) {
        guard let u = note.object as? URL else { return }
        current?.load(u)
    }
}
