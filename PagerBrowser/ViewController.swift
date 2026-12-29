import Foundation
import UIKit
import WebKit

final class ViewController: UIViewController, BrowserTabDelegate, UITextFieldDelegate, UIGestureRecognizerDelegate {

    struct TabSummary: Equatable {
        let title: String
        let url: String
        let isCurrent: Bool
    }

    private var tabs: [BrowserTab] = []
    private var currentIndex: Int = 0
    var current: BrowserTab? { tabs.indices.contains(currentIndex) ? tabs[currentIndex] : nil }

    private let mainStack = UIStackView()
    private let controlsStack = UIStackView()
    private let searchRow = UIStackView()
    private let toolbar = UIStackView()
    private let addressField = UITextField()
    private weak var tabsButton: ToolbarButton?
    private let backButton = ToolbarButton(symbol: "chevron.left", title: "返回", action: #selector(toolbarBack), target: nil)
    private let forwardButton = ToolbarButton(symbol: "chevron.right", title: "前进", action: #selector(toolbarForward), target: nil)
    private let desktopButton = ToolbarButton(symbol: "desktopcomputer", title: "电脑版", action: #selector(toolbarDesktop), target: nil)
    private let downloadButton = ToolbarButton(symbol: "arrow.down.circle", title: "下载", action: #selector(openDownloads), target: nil)
    private let nightButton = ToolbarButton(symbol: "moon", title: "夜间", action: #selector(toggleNightMode), target: nil)
    private let homeView = HomeView(frame: .zero)
    private let progressBar = UIProgressView(progressViewStyle: .bar)
    private let webContainer = UIView()
    private let pagingBar = UIView()
    private let prevButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)
    private let pageLabel = UILabel()
    private var mainBottomConstraint: NSLayoutConstraint!
    private var searchRowHeight: NSLayoutConstraint!

    private weak var tabListVC: TabListViewController?
    private var currentVideos: [[String: String]] = []
    private var lastGestureAt: TimeInterval = 0
    private var lastUAKey: String = ""

    private let findBar = UIView()
    private let findField = UITextField()
    private let findCountLabel = UILabel()
    private var findKeyword: String = ""
    private var findTotal: Int = 0
    private var findCurrent: Int = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationController?.setNavigationBarHidden(true, animated: false)
        buildUI()
        // 先让根视图完成布局并显示工具条，再于下一轮 runloop 创建标签/加载网页：
        // 即使 WKWebView 或网页加载出现异常，界面也不会整屏白屏
        DispatchQueue.main.async { [weak self] in self?.addNewTab() }
        NotificationCenter.default.addObserver(self, selector: #selector(handleExternalURL(_:)),
                                               name: .pagerOpenExternalURL, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleDownloadFinished(_:)),
                                               name: .pagerDownloadFinished, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleDownloadFailed(_:)),
                                               name: .pagerDownloadFailed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSettingsChanged),
                                               name: .pagerSettingsChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleScriptsChanged),
                                               name: .pagerScriptsChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleRulesChanged),
                                               name: .pagerRulesChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleLoadURL(_:)),
                                               name: .pagerLoadURL, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleChromeChanged),
                                               name: .pagerChromeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleKeyboardWillChange(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleAdBlockChanged),
                                               name: .pagerAdBlockChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleAdBlockRulesReady),
                                               name: .pagerAdBlockRulesReady, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleAppearanceChanged),
                                               name: .pagerAppearanceChanged, object: nil)
        setupNavigationGestures()
        applyNightMode()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applyNightMode()
    }

    // MARK: - 导航手势（右→左返回上一页，左→右前进下一页）

    private func setupNavigationGestures() {
        // 边缘滑动与全屏横滑双保险，避开 WKWebView 原生手势方向与网页横向滚动冲突
        let leftEdge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleEdgeGesture(_:)))
        leftEdge.edges = .left
        leftEdge.delegate = self
        let rightEdge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleEdgeGesture(_:)))
        rightEdge.edges = .right
        rightEdge.delegate = self
        let swipeLeft = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeGesture(_:)))
        swipeLeft.direction = .left
        swipeLeft.delegate = self
        let swipeRight = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeGesture(_:)))
        swipeRight.direction = .right
        swipeRight.delegate = self
        [leftEdge, rightEdge, swipeLeft, swipeRight].forEach { webContainer.addGestureRecognizer($0) }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    private func canTriggerGesture() -> Bool {
        let now = Date.timeIntervalSinceReferenceDate
        guard now - lastGestureAt > 0.45 else { return false }
        lastGestureAt = now
        return true
    }

    @objc private func handleEdgeGesture(_ g: UIScreenEdgePanGestureRecognizer) {
        guard g.state == .ended, canTriggerGesture() else { return }
        if g.edges == .right { goBackByGesture() } else { goForwardByGesture() }
    }

    @objc private func handleSwipeGesture(_ g: UISwipeGestureRecognizer) {
        guard g.state == .ended, canTriggerGesture() else { return }
        if g.direction == .left { goBackByGesture() } else { goForwardByGesture() }
    }

    private func goBackByGesture() {
        if let tab = current, tab.webView.canGoBack { tab.webView.goBack() }
    }
    private func goForwardByGesture() {
        if let tab = current, tab.webView.canGoForward { tab.webView.goForward() }
    }

    // MARK: - UI

    private func buildUI() {
        // 搜索框
        addressField.placeholder = "搜索或输入网址"
        addressField.keyboardType = .webSearch
        addressField.autocapitalizationType = .none
        addressField.autocorrectionType = .no
        addressField.returnKeyType = .go
        addressField.clearButtonMode = .whileEditing
        addressField.font = .systemFont(ofSize: 16)
        addressField.backgroundColor = UITheme.surface
        addressField.textColor = UITheme.text
        addressField.layer.cornerRadius = 12
        addressField.layer.borderWidth = 0.5
        addressField.layer.borderColor = UITheme.separator.cgColor
        addressField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        addressField.leftViewMode = .always
        addressField.delegate = self

        let refreshBtn = UIButton(type: .system)
        refreshBtn.setTitle("↻", for: .normal)
        refreshBtn.titleLabel?.font = .systemFont(ofSize: 24)
        refreshBtn.widthAnchor.constraint(equalToConstant: 44).isActive = true
        refreshBtn.heightAnchor.constraint(equalToConstant: 44).isActive = true
        refreshBtn.addTarget(self, action: #selector(refreshPage), for: .touchUpInside)

        searchRow.axis = .horizontal
        searchRow.spacing = 4
        searchRow.alignment = .center
        searchRow.isLayoutMarginsRelativeArrangement = true
        searchRow.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 8)
        searchRow.addArrangedSubview(addressField)
        searchRow.addArrangedSubview(refreshBtn)

        // ALook 风格双排工具条：每行 5 个等宽按钮，所有按钮均分排列。
        toolbar.axis = .vertical
        toolbar.spacing = 0
        toolbar.alignment = .fill
        toolbar.distribution = .fill
        toolbar.backgroundColor = UITheme.surface
        toolbar.isLayoutMarginsRelativeArrangement = true
        toolbar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)

        func toolbarRow(_ buttons: [UIButton]) -> UIStackView {
            let row = UIStackView(arrangedSubviews: buttons)
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.alignment = .fill
            row.spacing = 0
            return row
        }

        let home = ToolbarButton(symbol: "house.fill", title: "首页", action: #selector(goHome), target: self)
        let tabs = ToolbarButton(symbol: "square.on.square", title: "标签", action: #selector(openTabList), target: self)
        tabsButton = tabs
        let bookmarks = ToolbarButton(symbol: "book", title: "书签/历史", action: #selector(openBookmarks), target: self)
        let share = ToolbarButton(symbol: "square.and.arrow.up", title: "分享", action: #selector(sharePage), target: self)
        let menu = ToolbarButton(symbol: "ellipsis", title: "菜单", action: #selector(openMenu), target: self)
        backButton.addTarget(self, action: #selector(toolbarBack), for: .touchUpInside)
        forwardButton.addTarget(self, action: #selector(toolbarForward), for: .touchUpInside)
        desktopButton.addTarget(self, action: #selector(toolbarDesktop), for: .touchUpInside)
        downloadButton.addTarget(self, action: #selector(openDownloads), for: .touchUpInside)
        nightButton.addTarget(self, action: #selector(toggleNightMode), for: .touchUpInside)
        [backButton, forwardButton, home, tabs, menu].forEach { $0.heightAnchor.constraint(equalToConstant: 52).isActive = true }
        [bookmarks, desktopButton, downloadButton, nightButton, share].forEach { $0.heightAnchor.constraint(equalToConstant: 52).isActive = true }
        let topRow = toolbarRow([backButton, forwardButton, home, tabs, menu])
        let bottomRow = toolbarRow([bookmarks, desktopButton, downloadButton, nightButton, share])
        toolbar.addArrangedSubview(topRow)
        toolbar.addArrangedSubview(bottomRow)
        let topSeparator = UIView()
        topSeparator.backgroundColor = UITheme.separator
        topSeparator.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        toolbar.insertArrangedSubview(topSeparator, at: 1)

        progressBar.trackTintColor = .clear
        progressBar.progressTintColor = UITheme.accent

        prevButton.setTitle("‹ 上一页", for: .normal)
        nextButton.setTitle("下一页 ›", for: .normal)
        prevButton.titleLabel?.font = .systemFont(ofSize: 17)
        nextButton.titleLabel?.font = .systemFont(ofSize: 17)
        prevButton.addTarget(self, action: #selector(goPrevPage), for: .touchUpInside)
        nextButton.addTarget(self, action: #selector(goNextPage), for: .touchUpInside)
        pageLabel.font = .systemFont(ofSize: 13)
        pageLabel.textColor = .secondaryLabel
        pageLabel.textAlignment = .center
        let pagingStack = UIStackView(arrangedSubviews: [prevButton, pageLabel, nextButton])
        pagingStack.axis = .horizontal
        pagingStack.alignment = .center
        pagingStack.distribution = .equalSpacing
        pagingStack.translatesAutoresizingMaskIntoConstraints = false
        pagingBar.addSubview(pagingStack)
        pagingBar.backgroundColor = UITheme.surface
        pagingBar.layer.borderWidth = 0.5
        pagingBar.layer.borderColor = UIColor.separator.cgColor
        NSLayoutConstraint.activate([
            pagingStack.leadingAnchor.constraint(equalTo: pagingBar.leadingAnchor, constant: 16),
            pagingStack.trailingAnchor.constraint(equalTo: pagingBar.trailingAnchor, constant: -16),
            pagingStack.topAnchor.constraint(equalTo: pagingBar.topAnchor),
            pagingStack.bottomAnchor.constraint(equalTo: pagingBar.bottomAnchor)
        ])

        controlsStack.axis = .vertical
        controlsStack.spacing = 4
        controlsStack.addArrangedSubview(searchRow)
        controlsStack.addArrangedSubview(toolbar)

        mainStack.axis = .vertical
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(mainStack)

        // 可隐藏的 arrangedSubview：高度约束用 999，避免 StackView 折叠隐藏视图时冲突
        let progressHeight = progressBar.heightAnchor.constraint(equalToConstant: 2)
        progressHeight.priority = UILayoutPriority(999)
        let pagingHeight = pagingBar.heightAnchor.constraint(equalToConstant: 46)
        pagingHeight.priority = UILayoutPriority(999)
        searchRowHeight = searchRow.heightAnchor.constraint(equalToConstant: 44)
        searchRowHeight.priority = UILayoutPriority(999)
        mainBottomConstraint = mainStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            mainStack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            mainBottomConstraint,
            searchRowHeight,
            toolbar.heightAnchor.constraint(equalToConstant: 104.5),
            progressHeight,
            pagingHeight
        ])
        // 让网页容器在垂直 Stack 中吃掉剩余高度
        webContainer.setContentHuggingPriority(UILayoutPriority(1), for: .vertical)
        webContainer.setContentCompressionResistancePriority(UILayoutPriority(1), for: .vertical)
        // 必须先建立视图层级（applyToolbarPosition 把 webContainer 加入 mainStack），再激活跨视图的高度约束
        applyToolbarPosition()
        homeView.translatesAutoresizingMaskIntoConstraints = false
        webContainer.addSubview(homeView)
        NSLayoutConstraint.activate([
            homeView.topAnchor.constraint(equalTo: webContainer.topAnchor),
            homeView.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
            homeView.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
            homeView.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor)
        ])
        homeView.onSubmit = { [weak self] raw in self?.navigateInput(raw) }
        homeView.onOpenURL = { [weak self] url in self?.current?.load(url); self?.updateUI() }
        homeView.onChangeEngine = { [weak self] button in self?.showEnginePicker(source: button) }
        let heightHint = webContainer.heightAnchor.constraint(equalTo: view.heightAnchor, constant: -230)
        heightHint.priority = UILayoutPriority(250)
        heightHint.isActive = true
        buildFindBar()
    }

    // MARK: - 页内查找栏（上一条 / 下一条 / 无结果提示）

    private func buildFindBar() {
        findBar.translatesAutoresizingMaskIntoConstraints = false
        findBar.isHidden = true
        findBar.backgroundColor = UIColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 0.98)
        findBar.layer.shadowColor = UIColor.black.cgColor
        findBar.layer.shadowOpacity = 0.14
        findBar.layer.shadowRadius = 6
        findBar.layer.shadowOffset = CGSize(width: 0, height: 2)
        view.addSubview(findBar)

        findField.placeholder = "查找网页内容"
        findField.font = .systemFont(ofSize: 15)
        findField.autocapitalizationType = .none
        findField.autocorrectionType = .no
        findField.returnKeyType = .next
        findField.clearButtonMode = .whileEditing
        findField.backgroundColor = .systemBackground
        findField.layer.cornerRadius = 8
        findField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 8, height: 1))
        findField.leftViewMode = .always
        findField.delegate = self
        findField.addTarget(self, action: #selector(findTextChanged), for: .editingChanged)

        findCountLabel.font = .systemFont(ofSize: 12)
        findCountLabel.textColor = .secondaryLabel
        findCountLabel.textAlignment = .center
        findCountLabel.text = "0/0"

        func findButton(_ title: String, _ action: Selector) -> UIButton {
            let b = UIButton(type: .system)
            b.setTitle(title, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 20, weight: .medium)
            b.widthAnchor.constraint(equalToConstant: 36).isActive = true
            b.heightAnchor.constraint(equalToConstant: 40).isActive = true
            b.addTarget(self, action: action, for: .touchUpInside)
            return b
        }
        let prev = findButton("↑", #selector(findPrev))
        let next = findButton("↓", #selector(findNext))
        let close = findButton("✕", #selector(closeFindBar))
        let row = UIStackView(arrangedSubviews: [findField, findCountLabel, prev, next, close])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 4
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 8)
        findBar.addSubview(row)
        NSLayoutConstraint.activate([
            findBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            findBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            findBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            findBar.heightAnchor.constraint(equalToConstant: 54),
            row.leadingAnchor.constraint(equalTo: findBar.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: findBar.trailingAnchor),
            row.topAnchor.constraint(equalTo: findBar.topAnchor),
            row.bottomAnchor.constraint(equalTo: findBar.bottomAnchor),
            findCountLabel.widthAnchor.constraint(equalToConstant: 52)
        ])
    }

    @objc private func openFindBar() {
        findBar.isHidden = false
        findField.text = findKeyword
        updateFindCount()
        // 从 actionSheet 点进来时等收起动画结束再拾取焦点，避免键盘被系统吞掉
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self = self, !self.findBar.isHidden else { return }
            self.findField.becomeFirstResponder()
        }
    }

    @objc private func closeFindBar() {
        current?.clearFind()
        findBar.isHidden = true
        findField.resignFirstResponder()
        findKeyword = ""
        findTotal = 0
        findCurrent = 0
        updateFindCount()
    }

    private func updateFindCount() {
        findCountLabel.text = findTotal == 0 ? "0/0" : "\(findCurrent)/\(findTotal)"
    }

    @objc private func findTextChanged() {
        let q = findField.text ?? ""
        findKeyword = q
        guard let tab = current else { return }
        if q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            tab.clearFind()
            findTotal = 0; findCurrent = 0
            updateFindCount()
            return
        }
        tab.findInPage(q) { [weak self] total, cur in
            guard let self = self else { return }
            self.findTotal = total
            self.findCurrent = cur
            self.updateFindCount()
            if total == 0 { self.showToast("无结果") }
        }
    }

    @objc private func findPrev() { findStep(-1) }
    @objc private func findNext() { findStep(1) }

    private func findStep(_ delta: Int) {
        guard let tab = current else { return }
        findField.resignFirstResponder()
        tab.findStep(delta) { [weak self] total, cur in
            guard let self = self else { return }
            self.findTotal = total
            if cur <= 0 {
                self.showToast("无结果")
                return
            }
            self.findCurrent = cur
            self.updateFindCount()
        }
    }

    /// 根据设置把「搜索框 + 工具条」放到顶部或底部，不重载网页
    private func applyToolbarPosition() {
        let bottom = AppSettings.shared.toolbarPosition == .bottom
        let order: [UIView] = bottom
            ? [progressBar, webContainer, pagingBar, controlsStack]
            : [controlsStack, progressBar, webContainer, pagingBar]
        mainStack.arrangedSubviews.forEach {
            mainStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        order.forEach { mainStack.addArrangedSubview($0) }
        if !bottom { mainBottomConstraint.constant = 0 }
        view.setNeedsLayout()
    }

    @objc private func handleChromeChanged() {
        applyToolbarPosition()
    }

    @objc private func handleKeyboardWillChange(_ note: Notification) {
        guard let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
        let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        // 只有工具条在底部、且确实是地址栏在输入时才需要把整体界面顶到键盘上方，避免搜索框被键盘挡住
        let needAdjust = AppSettings.shared.toolbarPosition == .bottom &&
            (addressField.isFirstResponder || mainBottomConstraint.constant != 0)
        let kbFrame = view.convert(frame, from: nil)
        let overlap = needAdjust ? max(0, view.bounds.maxY - kbFrame.minY - view.safeAreaInsets.bottom) : 0
        let constant = -overlap
        guard mainBottomConstraint.constant != constant else { return }
        mainBottomConstraint.constant = constant
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState], animations: {
            self.view.layoutIfNeeded()
        })
    }

    // MARK: - 标签页

    @objc func addNewTab() {
        let tab = BrowserTab(delegate: self)
        tabs.append(tab)
        switchTo(tabs.count - 1)
    }

    func closeTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        let wasCurrent = index == currentIndex
        let closing = tabs[index]
        if wasCurrent { closing.stopPicker() }
        closing.webView.stopLoading()
        tabs.remove(at: index)
        closing.webView.removeFromSuperview()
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
            updateTabButton()
            updateUI()
            tabListVC?.reloadFromBrowser()
        }
    }

    func closeOtherTabs(keeping index: Int) {
        guard tabs.indices.contains(index) else { return }
        let keep = tabs[index]
        current?.stopPicker()
        tabs.forEach { if $0 !== keep { $0.webView.stopLoading() } }
        tabs = [keep]
        currentIndex = 0
        switchTo(0)
    }

    func switchTo(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        if !findBar.isHidden { closeFindBar() }
        current?.stopPicker()
        // 清空容器里所有旧 webView，避免关闭其他标签/切换时残留下层幽灵视图；首页层保留。
        webContainer.subviews.forEach { if $0 !== homeView { $0.removeFromSuperview() } }
        currentIndex = index
        currentVideos = []
        let tab = tabs[index]
        let wv = tab.webView
        // 用 autoresizing 代替约束，避免切换标签后旧约束残留在容器上
        wv.translatesAutoresizingMaskIntoConstraints = true
        wv.frame = webContainer.bounds
        wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webContainer.addSubview(wv)
        updateTabButton()
        updateUI()
        tabListVC?.reloadFromBrowser()
    }

    var tabSummaries: [TabSummary] {
        tabs.enumerated().map { idx, tab in
            TabSummary(title: tab.title.isEmpty ? "新标签页" : tab.title,
                       url: tab.url.absoluteString,
                       isCurrent: idx == currentIndex)
        }
    }

    private func updateTabButton() {
        let title = "标签 \(tabs.count)"
        if tabsButton?.title(for: .normal) != title { tabsButton?.setTitle(title, for: .normal) }
    }

    @objc private func openTabList() {
        let vc = TabListViewController(browser: self)
        tabListVC = vc
        pushPanel(vc)
    }

    // MARK: - 工具栏动作

    @objc private func toolbarBack() { goBackByGesture() }
    @objc private func toolbarForward() { goForwardByGesture() }
    @objc private func toolbarDesktop() { switchBrowsingMode() }
    @objc private func openDownloads() {
        let vc = DownloadListViewController(style: .insetGrouped)
        vc.browserTab = current
        pushPanel(vc)
    }
    @objc private func openBookmarks() { pushPanel(BookmarkHistoryViewController()) }
    @objc private func toggleNightMode() {
        AppSettings.shared.nightMode.toggle()
        applyNightMode()
        tabs.forEach { $0.applySettingsAndReload() }
        showToast(AppSettings.shared.nightMode ? "夜间模式已开启" : "夜间模式已关闭")
    }
    private func applyNightMode() {
        view.window?.overrideUserInterfaceStyle = AppSettings.shared.nightMode ? .dark : .light
        nightButton.setImage(UIImage(systemName: AppSettings.shared.nightMode ? "sun.max" : "moon",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .medium)), for: .normal)
        nightButton.setTitle(AppSettings.shared.nightMode ? "日间" : "夜间", for: .normal)
        homeView.refreshEngine()
    }
    @objc private func handleAppearanceChanged() { applyNightMode() }

    @objc private func refreshPage() { current?.reloadPage() }
    @objc private func goHome() { current?.load(AppSettings.homeURL); updateUI() }
    @objc private func goPrevPage() {
        guard let tab = current else { return }
        if tab.prevPageURL != nil { tab.loadPrevPage() }
        else if tab.webView.canGoBack { tab.webView.goBack() }
    }
    @objc private func goNextPage() {
        guard let tab = current else { return }
        if tab.nextPageURL != nil { tab.loadNextPage() }
        else if tab.webView.canGoForward { tab.webView.goForward() }
    }
    @objc private func sharePage() { current?.sharePage() }

    @objc private func togglePicker() {
        guard let tab = current else { return }
        let entering = !tab.pickerActive
        tab.togglePicker()
        showToast(entering ? "已进入点选屏蔽模式" : "已退出点选模式")
    }

    private func findInPage() {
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

    /// 一键切换手机版/电脑版：关闭自定义 UA 覆盖并重建 WKWebView，确保 iOS 15.2 真正换 UA
    private func switchBrowsingMode() {
        let s = AppSettings.shared
        s.useCustomUA = false
        s.desktopMode.toggle()
        s.customUA = s.desktopMode ? AppSettings.uaPresets[2].value : AppSettings.uaPresets[0].value
        lastUAKey = "\(s.desktopMode)|\(s.useCustomUA)|\(s.customUA)"
        tabs.forEach { $0.rebuildWebView() }
        updateUI()
        showToast(s.desktopMode ? "已切换到电脑版（重建页面以应用 UA）" : "已切换到手机版（重建页面以应用 UA）")
    }

    @objc func openMenu() {
        let ac = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        ac.addAction(UIAlertAction(title: "工具箱", style: .default) { [weak self] _ in self?.openToolbox() })
        ac.addAction(UIAlertAction(title: "页内查找", style: .default) { [weak self] _ in
            self?.openFindBar()
        })
        let mode = AppSettings.shared.desktopMode ? "切换到手机版" : "切换到电脑版（可翻页）"
        ac.addAction(UIAlertAction(title: mode, style: .default) { [weak self] _ in
            self?.switchBrowsingMode()
        })
        ac.addAction(UIAlertAction(title: "浏览器设置与图标", style: .default) { [weak self] _ in
            self?.pushPanel(SettingsViewController())
        })
        let moveTitle = AppSettings.shared.toolbarPosition == .bottom ? "搜索框和工具条移到顶部" : "搜索框和工具条移到底部"
        ac.addAction(UIAlertAction(title: moveTitle, style: .default) { [weak self] _ in
            guard let self = self else { return }
            let next: AppSettings.ToolbarPosition = AppSettings.shared.toolbarPosition == .bottom ? .top : .bottom
            AppSettings.shared.toolbarPosition = next
            NotificationCenter.default.post(name: .pagerChromeChanged, object: nil)
            self.showToast(next == .bottom ? "搜索框和工具条已移到底部" : "搜索框和工具条已移到顶部")
        })
        ac.addAction(UIAlertAction(title: "点选屏蔽广告", style: .default) { [weak self] _ in self?.togglePicker() })
        ac.addAction(UIAlertAction(title: "下载管理", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let vc = DownloadListViewController(style: .insetGrouped)
            vc.browserTab = self.current
            self.pushPanel(vc)
        })
        ac.addAction(UIAlertAction(title: "文件嗅探（页面里的可下载文件）", style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.pushPanel(SniffListViewController(tab: self.current))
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
        ac.addAction(UIAlertAction(title: AppSettings.shared.privateMode ? "关闭隐私模式" : "开启隐私模式",
                                   style: .default) { [weak self] _ in
            AppSettings.shared.privateMode.toggle()
            self?.showToast("隐私模式已\(AppSettings.shared.privateMode ? "开启（新标签页生效）" : "关闭")")
        })
        ac.addAction(UIAlertAction(title: "关于说明（版本 \(AppSettings.versionString)）", style: .default) { [weak self] _ in
            self?.pushPanel(AboutViewController(style: .insetGrouped))
        })
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        ac.popoverPresentationController?.sourceView = toolbar
        ac.popoverPresentationController?.sourceRect = toolbar.bounds
        present(ac, animated: true)
    }

    private func openSiteSearch() {
        guard let tab = current, let host = tab.url.host, !host.isEmpty else {
            showToast("当前页面没有可用域名"); return
        }
        let ac = UIAlertController(title: "站内查找：\(host)", message: nil, preferredStyle: .alert)
        ac.addTextField { $0.placeholder = "输入关键词" }
        ac.addAction(UIAlertAction(title: "查找", style: .default) { [weak self] _ in
            let keyword = (ac.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty else { return }
            self?.current?.search("site:\(host) \(keyword)")
        })
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(ac, animated: true)
    }

    /// 工具箱：实用工具 + 脚本/隐私/屏蔽集中入口
    private func openToolbox() {
        typealias Item = ToolboxViewController.Item
        let tools: [Item] = [
            Item(title: "阅读模式", subtitle: "提取当前页正文，调整字号并沉浸阅读") { [weak self] in
                guard let self = self, let tab = self.current else { return }
                self.dismiss(animated: true)
                tab.extractReaderContent { [weak self] title, body in
                    guard let self = self else { return }
                    let text = body.isEmpty ? "当前页面没有可提取的正文" : body
                    self.pushPanel(ReaderViewController(title: title, body: text))
                }
            },
            Item(title: "站内查找", subtitle: "在当前网站内用默认搜索引擎查找关键词") { [weak self] in
                self?.openSiteSearch()
            },
            Item(title: UIApplication.shared.isIdleTimerDisabled ? "关闭屏幕常亮" : "屏幕常亮",
                 subtitle: "阅读或播放时阻止设备自动锁屏") { [weak self] in
                UIApplication.shared.isIdleTimerDisabled.toggle()
                self?.showToast(UIApplication.shared.isIdleTimerDisabled ? "屏幕常亮已开启" : "屏幕常亮已关闭")
            },
            Item(title: "整页截屏", subtitle: "把当前网页从头到尾拼成一张长图并分享/保存") { [weak self] in
                guard let self = self else { return }
                self.dismiss(animated: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.captureFullPage() }
            },
            Item(title: "独立视频播放器（当前页 \(currentVideos.count) 个视频）",
                 subtitle: "快进快退、0.5–3 倍速、视频下载；也可直接点视频上的「独立播放」角标") { [weak self] in
                guard let self = self else { return }
                self.openVideoList()
            },
            Item(title: "手动添加下载任务", subtitle: "直链 / 迅雷 / 磁力 / BT 种子 / 电驴") { [weak self] in
                guard let self = self else { return }
                self.pushPanel(ManualDownloadViewController(tab: self.current))
            },
            Item(title: "关于说明", subtitle: "版本 \(AppSettings.versionString)（构建 \(AppSettings.buildString)）") { [weak self] in
                self?.pushPanel(AboutViewController(style: .insetGrouped))
            }
        ]
        let features: [Item] = [
            Item(title: "脚本管理器（本地 / 网络）", subtitle: "导入、编辑与开关油猴脚本") { [weak self] in
                self?.pushPanel(ScriptListViewController())
            },
            Item(title: "Cookie / Token 提取", subtitle: "查看与复制本 App 内 Cookie、扫描页面 Token") { [weak self] in
                guard let self = self else { return }
                self.pushPanel(CookieViewController(tab: self.current))
            },
            Item(title: "屏蔽规则管理", subtitle: "按域名归类查看与删除点选屏蔽规则") { [weak self] in
                self?.pushPanel(RuleListViewController(style: .insetGrouped))
            },
            Item(title: "User-Agent 设置", subtitle: "自定义 UA 预设与手动输入（含微信 UA）") { [weak self] in
                self?.pushPanel(UAViewController(style: .insetGrouped))
            },
            Item(title: "国内外广告平台屏蔽", subtitle: "已启用 \(AdBlockManager.shared.enabledDomainCount) 个域名，可自定义") { [weak self] in
                self?.pushPanel(AdBlockViewController(style: .insetGrouped))
            },
            Item(title: "运行日志", subtitle: "查看加载、脚本、下载与屏蔽记录") { [weak self] in
                self?.pushPanel(LogViewController())
            }
        ]
        pushPanel(ToolboxViewController(sections: [
            ToolboxViewController.Section(title: "实用工具", items: tools),
            ToolboxViewController.Section(title: "脚本 · 隐私 · 屏蔽", items: features)
        ]))
    }

    func openVideoList() {
        guard let tab = current, !currentVideos.isEmpty else {
            showToast("当前页面没有检测到视频"); return
        }
        let headers = videoRequestHeaders(for: tab)
        let vc = VideoListViewController(items: currentVideos, headers: headers) { [weak self] url, name in
            self?.current?.startDownload(url: url, name: name)
            self?.showToast("已开始下载：\(name)")
        }
        pushPanel(vc)
    }

    func openVideoPlayer(url: URL, name: String) {
        guard let tab = current else { return }
        let headers = videoRequestHeaders(for: tab)
        let vc = VideoPlayerViewController(url: url, name: name, headers: headers) { [weak self] u, n in
            self?.current?.startDownload(url: u, name: n)
            self?.showToast("已开始下载：\(n)")
        }
        pushPanel(vc)
    }

    private func videoRequestHeaders(for tab: BrowserTab) -> [String: String] {
        var h: [String: String] = ["Referer": tab.url.absoluteString]
        if let ua = tab.currentUA() { h["User-Agent"] = ua }
        return h
    }

    private func pushPanel(_ vc: UIViewController, attempt: Int = 0) {
        // 若已有工具箱/面板导航栈，直接压栈（带返回按钮），避免重复 present 失败
        if let nav = presentedViewController as? UINavigationController {
            nav.pushViewController(vc, animated: true)
            return
        }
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

    func showToast(_ text: String) {
        view.viewWithTag(991)?.removeFromSuperview()
        let label = UILabel()
        label.tag = 991
        label.text = text
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        label.textAlignment = .center
        label.layer.cornerRadius = 8
        label.clipsToBounds = true
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        // 避开双排工具条与翻页栏
        let bottomOffset: CGFloat = AppSettings.shared.toolbarPosition == .bottom ? -182 : -110
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: bottomOffset),
            label.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.86),
            label.heightAnchor.constraint(equalToConstant: 34)
        ])
        UIView.animate(withDuration: 0.25, delay: 1.8, options: .curveEaseOut, animations: {
            label.alpha = 0
        }) { _ in label.removeFromSuperview() }
    }

    // MARK: - UITextFieldDelegate

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === findField {
            textField.resignFirstResponder()
            findNext()
            return true
        }
        let raw = textField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        textField.resignFirstResponder()
        navigateInput(raw)
        return true
    }

    private func navigateInput(_ raw: String) {
        guard !raw.isEmpty else { return }
        let lower = raw.lowercased()
        let hostPattern = #"^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)*\.[a-zA-Z]{2,}[a-zA-Z0-9-]*(:\d+)?([/?#].*)?$"#
        let ipPattern = #"^(\d{1,3}\.){3}\d{1,3}(:\d+)?([/?#].*)?$"#
        let looksLikeURL = lower.hasPrefix("http://") || lower.hasPrefix("https://") ||
            lower.hasPrefix("localhost") ||
            raw.range(of: hostPattern, options: .regularExpression) != nil ||
            raw.range(of: ipPattern, options: .regularExpression) != nil
        if raw.contains(" ") || !looksLikeURL {
            current?.search(raw)
        } else {
            let target = URL(string: raw) ?? URL(string: "https://" + (raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? raw))
            if let target = target { current?.load(target) } else { current?.search(raw) }
        }
        updateUI()
    }

    private func showEnginePicker(source: UIView) {
        let ac = UIAlertController(title: "搜索引擎", message: nil, preferredStyle: .actionSheet)
        for engine in AppSettings.SearchEngine.allCases {
            ac.addAction(UIAlertAction(title: engine.title, style: AppSettings.shared.searchEngine == engine ? .destructive : .default) { [weak self] _ in
                AppSettings.shared.searchEngine = engine
                self?.homeView.refreshEngine()
                self?.showToast("已切换到 \(engine.title)")
            })
        }
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        ac.popoverPresentationController?.sourceView = source
        ac.popoverPresentationController?.sourceRect = source.bounds
        present(ac, animated: true)
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        // 取消输入时把地址栏恢复为当前页面地址
        updateUI()
    }

    // MARK: - 状态同步

    private func updateUI() {
        guard let tab = current else { return }
        updateTabButton()
        let isHome = tab.url.absoluteString == AppSettings.homeURL.absoluteString
        homeView.isHidden = !isHome
        searchRowHeight.constant = isHome ? 0 : 44
        searchRow.isHidden = isHome
        if isHome { webContainer.bringSubviewToFront(homeView) }
        // 用户正在输入地址栏时不覆盖其内容
        if !addressField.isFirstResponder, addressField.text != tab.url.absoluteString {
            addressField.text = tab.url.absoluteString
        }
        backButton.isEnabled = !isHome && tab.webView.canGoBack
        forwardButton.isEnabled = !isHome && tab.webView.canGoForward
        let modeTitle = AppSettings.shared.desktopMode ? "手机版" : "电脑版"
        if desktopButton.title(for: .normal) != modeTitle { desktopButton.setTitle(modeTitle, for: .normal) }
        progressBar.setProgress(Float(tab.estimatedProgress), animated: true)
        progressBar.isHidden = isHome || tab.estimatedProgress >= 0.999
        let host = tab.url.host?.lowercased() ?? ""
        let isBing = host == "bing.com" || host.hasSuffix(".bing.com")
        // 首页隐藏翻页栏；浏览页始终显示，Bing 走搜索分页，其他网页走浏览历史
        pagingBar.isHidden = isHome
        if isHome {
            navigationController?.setNavigationBarHidden(true, animated: false)
            return
        }
        if isBing && AppSettings.shared.bingPagination {
            prevButton.isEnabled = tab.prevPageURL != nil
            nextButton.isEnabled = tab.nextPageURL != nil
            if let first = tab.url.absoluteString.range(of: "first=") {
                let tail = String(tab.url.absoluteString[first.upperBound...])
                let num = Int(tail.prefix(while: { $0.isNumber })) ?? 1
                pageLabel.text = "第 \(max(1, (num - 1) / 10 + 1)) 页"
            } else {
                pageLabel.text = "Bing 门户"
            }
        } else {
            prevButton.isEnabled = tab.webView.canGoBack
            nextButton.isEnabled = tab.webView.canGoForward
            pageLabel.text = tab.webView.canGoBack || tab.webView.canGoForward ? "浏览历史" : (host.isEmpty ? "就绪" : host)
        }
        navigationController?.setNavigationBarHidden(true, animated: false)
    }

    func tabDidUpdate(_ tab: BrowserTab) {
        updateTabButton()
        guard tab === current else {
            tabListVC?.reloadFromBrowser()
            return
        }
        updateUI()
        tabListVC?.reloadFromBrowser()
    }

    func tabDidReplaceWebView(_ tab: BrowserTab) {
        guard tab === current else { return }
        switchTo(currentIndex)
    }

    func tab(_ tab: BrowserTab, didFindVideos items: [[String: String]]) {
        guard tab === current else { return }
        currentVideos = items
    }

    func tab(_ tab: BrowserTab, didRequestVideoPlayer url: URL, name: String) {
        guard tab === current else { return }
        openVideoPlayer(url: url, name: name)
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
        guard rec.kind == nil, !rec.localPath.isEmpty else { return }  // 磁力/电驴等手动条目不弹「下载完成」
        guard presentedViewController == nil else { return }   // 已有弹窗时不叠加，记录仍在下载管理中
        let ac = UIAlertController(title: "下载完成", message: "\(rec.filename)（\(ByteCountFormatter.string(fromByteCount: rec.size, countStyle: .file))）",
                                   preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "分享 / 另存为", style: .default) { [weak self] _ in
            guard let self = self else { return }
            presentAfterDismiss(from: self) {
                guard FileManager.default.fileExists(atPath: rec.localPath) else {
                    showMessage("文件已不存在，可能已被清理", from: self)
                    return
                }
                DownloadManager.share(fileURL: URL(fileURLWithPath: rec.localPath), from: self)
            }
        })
        ac.addAction(UIAlertAction(title: "稍后", style: .cancel))
        present(ac, animated: true)
    }

    @objc private func handleDownloadFailed(_ note: Notification) {
        let msg = (note.object as? String) ?? "未知错误"
        guard presentedViewController == nil else { return }   // 面板内会自行监听提示
        let ac = UIAlertController(title: "下载失败", message: msg, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "好", style: .default))
        present(ac, animated: true)
    }

    @objc private func handleSettingsChanged() { applyGlobalSettings() }
    @objc private func handleAdBlockChanged() {
        // 内容拦截规则需在新 WKWebView 配置中生效
        tabs.forEach { $0.rebuildWebView() }
        updateUI()
    }

    @objc private func handleAdBlockRulesReady() {
        tabs.forEach { $0.applyAdBlockRulesIfNeeded() }
    }

    private func applyGlobalSettings() {
        let s = AppSettings.shared
        let uaKey = "\(s.desktopMode)|\(s.useCustomUA)|\(s.customUA)"
        // UA 相关设置改变必须重建 WKWebView，旧 WebView 改 customUserAgent 后 reload 可能仍沿用旧 UA
        if !lastUAKey.isEmpty && uaKey != lastUAKey {
            tabs.forEach { $0.rebuildWebView() }
        } else {
            tabs.forEach { $0.applySettingsAndReload() }
        }
        lastUAKey = uaKey
        updateUI()
    }

    @objc private func handleScriptsChanged() { current?.applySettingsAndReload() }
    @objc private func handleRulesChanged() { current?.applySettingsAndReload() }

    @objc private func handleLoadURL(_ note: Notification) {
        guard let u = note.object as? URL else { return }
        current?.load(u)
    }
}
