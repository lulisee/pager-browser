import Foundation
import UIKit
import WebKit
import QuickLook

extension Notification.Name {
    static let pagerLoadURL = Notification.Name("pagerLoadURL")
}

private func copyText(_ text: String) {
    UIPasteboard.general.string = text
}

private func shareText(_ text: String, from vc: UIViewController) {
    let ac = UIActivityViewController(activityItems: [text], applicationActivities: nil)
    ac.popoverPresentationController?.sourceView = vc.view
    ac.popoverPresentationController?.sourceRect = CGRect(x: vc.view.bounds.midX, y: vc.view.bounds.midY,
                                                           width: 1, height: 1)
    vc.present(ac, animated: true)
}

func showMessage(_ msg: String, from vc: UIViewController) {
    let ac = UIAlertController(title: nil, message: msg, preferredStyle: .alert)
    ac.addAction(UIAlertAction(title: "好", style: .default))
    vc.present(ac, animated: true)
}

/// 在 actionSheet 刚被点击、尚未完全收起时，直接 present 新弹窗会失败（"already presenting"）。
/// 这里轮询等待当前弹窗消失后再执行；最多约 1.6 秒，超时也执行避免功能彻底失效。
func presentAfterDismiss(from vc: UIViewController, attempt: Int = 0, _ block: @escaping () -> Void) {
    if vc.presentedViewController == nil || attempt >= 8 {
        block()
        return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
        presentAfterDismiss(from: vc, attempt: attempt + 1, block)
    }
}

// MARK: - 浏览器设置（与 User-Agent 分离）

final class SettingsViewController: UITableViewController {

    private enum Row { case toolbarPosition, desktop, bingPage, bingCSS, csdn, zhihu, block, sniff, icon, adBlock, privateMode, nightMode, searchEngine, clearHistory, clearLogs }
    private let rows: [Row] = [.toolbarPosition, .desktop, .bingPage, .bingCSS,
                               .csdn, .zhihu, .block, .sniff, .icon, .adBlock,
                               .privateMode, .nightMode, .searchEngine, .clearHistory, .clearLogs]

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "浏览器设置"
        tableView.rowHeight = 52
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                            target: self, action: #selector(close))
    }
    @objc private func close() { dismiss(animated: true) }
    private func changed() { NotificationCenter.default.post(name: .pagerSettingsChanged, object: nil) }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let s = AppSettings.shared
        let row = rows[indexPath.row]
        let cell = UITableViewCell(style: (row == .toolbarPosition || row == .icon || row == .adBlock || row == .searchEngine) ? .subtitle : .default, reuseIdentifier: "settings")
        cell.selectionStyle = .none
        cell.accessoryView = nil
        cell.accessoryType = .none
        cell.textLabel?.textColor = .label
        func sw(_ value: Bool, _ action: Selector) -> UISwitch {
            let x = UISwitch(); x.isOn = value; x.addTarget(self, action: action, for: .valueChanged); return x
        }
        switch row {
        case .toolbarPosition:
            cell.textLabel?.text = "搜索框和工具条位置"
            cell.detailTextLabel?.text = s.toolbarPosition == .bottom ? "底部（点击切换）" : "顶部（点击切换）"
            cell.detailTextLabel?.font = .systemFont(ofSize: 12)
            cell.detailTextLabel?.textColor = .secondaryLabel
            cell.selectionStyle = .default
            cell.accessoryType = .disclosureIndicator
        case .desktop:
            cell.textLabel?.text = "默认电脑版模式（Bing 可翻页）"
            cell.accessoryView = sw(s.desktopMode, #selector(toggleDesktop))
        case .bingPage:
            cell.textLabel?.text = "Bing 底部「上一页 / 下一页」"
            cell.accessoryView = sw(s.bingPagination, #selector(togglePaging))
        case .bingCSS:
            cell.textLabel?.text = "Bing 桌面版移动化排版"
            cell.accessoryView = sw(s.bingMobileCSS, #selector(toggleBingCSS))
        case .csdn:
            cell.textLabel?.text = "自动屏蔽 CSDN 登录弹窗"
            cell.accessoryView = sw(s.csdnBlock, #selector(toggleCSDN))
        case .zhihu:
            cell.textLabel?.text = "自动屏蔽知乎登录弹窗"
            cell.accessoryView = sw(s.zhihuBlock, #selector(toggleZhihu))
        case .block:
            cell.textLabel?.text = "启用点选屏蔽规则"
            cell.accessoryView = sw(s.elementBlock, #selector(toggleBlock))
        case .sniff:
            cell.textLabel?.text = "自动嗅探页面文件（文件嗅探）"
            cell.accessoryView = sw(s.sniffEnabled, #selector(toggleSniff))
        case .icon:
            cell.textLabel?.text = "软件图标（背景色 / 内部符号）"
            let bg = AppSettings.iconBgColors.first { $0.key == s.iconBgColor }?.title ?? "Edge 蓝绿"
            let sym = AppSettings.iconSymbols.first { $0.key == s.iconSymbol }?.title ?? "Edge 涡旋"
            cell.detailTextLabel?.text = "\(bg) · \(sym)"
            cell.detailTextLabel?.font = .systemFont(ofSize: 11)
            cell.detailTextLabel?.textColor = .secondaryLabel
            cell.selectionStyle = .default
            cell.accessoryType = .disclosureIndicator
        case .adBlock:
            cell.textLabel?.text = "国内外广告平台屏蔽"
            cell.detailTextLabel?.text = s.adBlockEnabled ? "已启用（\(AdBlockManager.shared.enabledDomainCount) 个域名）" : "已关闭"
            cell.detailTextLabel?.font = .systemFont(ofSize: 11)
            cell.detailTextLabel?.textColor = .secondaryLabel
            cell.selectionStyle = .default
            cell.accessoryType = .disclosureIndicator
        case .privateMode:
            cell.textLabel?.text = "隐私模式（新标签页生效）"
            cell.accessoryView = sw(s.privateMode, #selector(togglePrivate))
        case .nightMode:
            cell.textLabel?.text = "夜间模式"
            cell.accessoryView = sw(s.nightMode, #selector(toggleNight))
        case .searchEngine:
            cell.textLabel?.text = "默认搜索引擎"
            cell.detailTextLabel?.text = s.searchEngine.title
            cell.detailTextLabel?.font = .systemFont(ofSize: 12)
            cell.detailTextLabel?.textColor = .secondaryLabel
            cell.selectionStyle = .default
            cell.accessoryType = .disclosureIndicator
        case .clearHistory:
            cell.textLabel?.text = "清除浏览历史"
            cell.textLabel?.textColor = .systemRed
            cell.selectionStyle = .default
        case .clearLogs:
            cell.textLabel?.text = "清除运行日志"
            cell.textLabel?.textColor = .systemRed
            cell.selectionStyle = .default
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let s = AppSettings.shared
        tableView.deselectRow(at: indexPath, animated: true)
        switch rows[indexPath.row] {
        case .toolbarPosition:
            let ac = UIAlertController(title: "搜索框和工具条位置", message: nil, preferredStyle: .actionSheet)
            ac.addAction(UIAlertAction(title: "顶部", style: .default) { [weak self] _ in self?.setToolbarPosition(.top) })
            ac.addAction(UIAlertAction(title: "底部", style: .default) { [weak self] _ in self?.setToolbarPosition(.bottom) })
            ac.addAction(UIAlertAction(title: "取消", style: .cancel))
            ac.popoverPresentationController?.sourceView = view
            ac.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: 120, width: 1, height: 1)
            present(ac, animated: true)
        case .icon:
            navigationController?.pushViewController(IconSettingsViewController(style: .insetGrouped), animated: true)
        case .adBlock:
            navigationController?.pushViewController(AdBlockViewController(style: .insetGrouped), animated: true)
        case .searchEngine:
            let ac = UIAlertController(title: "默认搜索引擎", message: nil, preferredStyle: .actionSheet)
            for engine in AppSettings.SearchEngine.allCases {
                ac.addAction(UIAlertAction(title: engine.title, style: .default) { [weak self] _ in
                    s.searchEngine = engine
                    self?.tableView.reloadData()
                })
            }
            ac.addAction(UIAlertAction(title: "取消", style: .cancel))
            ac.popoverPresentationController?.sourceView = view
            ac.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: 120, width: 1, height: 1)
            present(ac, animated: true)
        case .clearHistory:
            s.clearHistory(); showMessage("历史已清空", from: self)
        case .clearLogs:
            s.clearLogs(); showMessage("日志已清空", from: self)
        default: break
        }
    }

    @objc private func toggleDesktop(_ sw: UISwitch) { AppSettings.shared.desktopMode = sw.isOn; changed() }
    @objc private func togglePaging(_ sw: UISwitch) { AppSettings.shared.bingPagination = sw.isOn; changed() }
    @objc private func toggleBingCSS(_ sw: UISwitch) { AppSettings.shared.bingMobileCSS = sw.isOn; changed() }
    @objc private func toggleCSDN(_ sw: UISwitch) { AppSettings.shared.csdnBlock = sw.isOn; changed() }
    @objc private func toggleZhihu(_ sw: UISwitch) { AppSettings.shared.zhihuBlock = sw.isOn; changed() }
    @objc private func toggleBlock(_ sw: UISwitch) { AppSettings.shared.elementBlock = sw.isOn; changed() }
    @objc private func toggleSniff(_ sw: UISwitch) { AppSettings.shared.sniffEnabled = sw.isOn; changed() }
    @objc private func togglePrivate(_ sw: UISwitch) { AppSettings.shared.privateMode = sw.isOn }
    @objc private func toggleNight(_ sw: UISwitch) {
        AppSettings.shared.nightMode = sw.isOn
        NotificationCenter.default.post(name: .pagerAppearanceChanged, object: nil)
        NotificationCenter.default.post(name: .pagerSettingsChanged, object: nil)
    }

    private func setToolbarPosition(_ pos: AppSettings.ToolbarPosition) {
        AppSettings.shared.toolbarPosition = pos
        // 仅界面布局变化，不需要重载网页
        NotificationCenter.default.post(name: .pagerChromeChanged, object: nil)
        tableView.reloadData()
    }
}

// MARK: - User-Agent（已从浏览器设置分离，入口在工具箱）

final class UAViewController: UITableViewController {

    private enum Row { case toggleUA, customUA }
    private let rows: [Row] = [.toggleUA, .customUA]

    override init(style: UITableView.Style) { super.init(style: style) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "User-Agent 设置"
        tableView.rowHeight = 58
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
    }
    @objc private func close() { dismiss(animated: true) }
    private func changed() { NotificationCenter.default.post(name: .pagerSettingsChanged, object: nil) }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "启用自定义 UA 后，其优先级高于菜单中的手机版/电脑版切换；想用一键切换时请关闭此开关。"
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let s = AppSettings.shared
        let row = rows[indexPath.row]
        let cell = UITableViewCell(style: row == .customUA ? .subtitle : .default, reuseIdentifier: "ua")
        cell.selectionStyle = .none
        cell.accessoryView = nil
        cell.accessoryType = .none
        if row == .toggleUA {
            cell.textLabel?.text = "使用自定义 User-Agent"
            let sw = UISwitch(); sw.isOn = s.useCustomUA
            sw.addTarget(self, action: #selector(toggleUseCustomUA(_:)), for: .valueChanged)
            cell.accessoryView = sw
        } else {
            cell.textLabel?.text = "User-Agent 字符串（点击选预设 / 手输）"
            cell.detailTextLabel?.text = s.customUA
            cell.detailTextLabel?.numberOfLines = 2
            cell.detailTextLabel?.font = .systemFont(ofSize: 11)
            cell.detailTextLabel?.textColor = .secondaryLabel
            cell.selectionStyle = .default
        }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard rows[indexPath.row] == .customUA else { return }
        let s = AppSettings.shared
        let ac = UIAlertController(title: "选择 UA 预设", message: nil, preferredStyle: .actionSheet)
        for preset in AppSettings.uaPresets {
            ac.addAction(UIAlertAction(title: preset.title, style: .default) { [weak self] _ in
                s.customUA = preset.value; s.useCustomUA = true; self?.tableView.reloadData(); self?.changed()
            })
        }
        ac.addAction(UIAlertAction(title: "手动输入完整 UA", style: .default) { [weak self] _ in
            guard let self = self else { return }
            presentAfterDismiss(from: self) {
                let a = UIAlertController(title: "自定义 User-Agent", message: nil, preferredStyle: .alert)
                a.addTextField { $0.text = s.customUA }
                a.addAction(UIAlertAction(title: "保存", style: .default) { _ in
                    let input = (a.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !input.isEmpty { s.customUA = input; s.useCustomUA = true }
                    self.tableView.reloadData(); self.changed()
                })
                a.addAction(UIAlertAction(title: "取消", style: .cancel))
                self.present(a, animated: true)
            }
        })
        ac.addAction(UIAlertAction(title: "关闭自定义 UA（跟随模式切换）", style: .destructive) { [weak self] _ in
            s.useCustomUA = false; self?.tableView.reloadData(); self?.changed()
        })
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        ac.popoverPresentationController?.sourceView = view
        ac.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: 120, width: 1, height: 1)
        present(ac, animated: true)
    }
    @objc private func toggleUseCustomUA(_ sw: UISwitch) { AppSettings.shared.useCustomUA = sw.isOn; changed() }
}

// MARK: - 屏蔽规则

final class RuleListViewController: UITableViewController {

    private var groups: [RuleManager.RuleGroup] { RuleManager.shared.grouped() }
    private let emptyLabel = UILabel()

    override init(style: UITableView.Style) { super.init(style: style) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "点选屏蔽规则"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .action,
                                                            target: self, action: #selector(exportRules))
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.font = .systemFont(ofSize: 14)
        emptyLabel.text = "还没有屏蔽规则\n\n在网页里点击工具条的 ⊘ 进入点选模式，\n再点要屏蔽的广告或模块即可添加规则。"
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadList()
    }

    @objc private func close() { dismiss(animated: true) }

    private func reloadList() {
        tableView.backgroundView = groups.isEmpty ? emptyLabel : nil
        tableView.reloadData()
    }

    @objc private func exportRules() {
        let ac = UIAlertController(title: "规则管理", message: nil, preferredStyle: .actionSheet)
        ac.addAction(UIAlertAction(title: "导出规则 JSON", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let text = RuleManager.shared.exportJSON()
            presentAfterDismiss(from: self) { shareText(text, from: self) }
        })
        ac.addAction(UIAlertAction(title: "导入规则 JSON", style: .default) { [weak self] _ in
            guard let self = self else { return }
            presentAfterDismiss(from: self) {
                let a = UIAlertController(title: "粘贴规则 JSON", message: nil, preferredStyle: .alert)
                a.addTextField { $0.placeholder = "{\"example.com\":[\".ad\"]}" }
                a.addAction(UIAlertAction(title: "导入", style: .default) { [weak self] _ in
                    guard let self = self else { return }
                    let ok = RuleManager.shared.importJSON(a.textFields?.first?.text ?? "")
                    if ok { NotificationCenter.default.post(name: .pagerRulesChanged, object: nil) }
                    self.reloadList()
                    presentAfterDismiss(from: self) {
                        showMessage(ok ? "导入成功" : "JSON 格式无效", from: self)
                    }
                })
                a.addAction(UIAlertAction(title: "取消", style: .cancel))
                self.present(a, animated: true)
            }
        })
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        ac.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(ac, animated: true)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { groups.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        groups[section].entries.count
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        let g = groups[section]
        let name = g.domain == RuleManager.globalKey ? "全局规则" : g.domain
        let hostCount = Set(g.entries.map { $0.host }).count
        return hostCount > 1 ? "\(name)（\(g.entries.count) 条 · \(hostCount) 个子域）" : "\(name)（\(g.entries.count) 条）"
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let g = groups[indexPath.section]
        guard indexPath.row < g.entries.count else { return UITableViewCell() }
        let entry = g.entries[indexPath.row]
        let showHost = entry.host != RuleManager.globalKey && entry.host != g.domain
        let cell = UITableViewCell(style: showHost ? .subtitle : .default, reuseIdentifier: nil)
        cell.textLabel?.text = entry.selector
        cell.textLabel?.font = .systemFont(ofSize: 13)
        cell.textLabel?.numberOfLines = 2
        cell.selectionStyle = .none
        if showHost {
            cell.detailTextLabel?.text = "来自 \(entry.host)"
            cell.detailTextLabel?.font = .systemFont(ofSize: 11)
            cell.detailTextLabel?.textColor = .secondaryLabel
        }
        return cell
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if section == groups.count - 1 {
            return "同一根域名下的规则已归类显示；左滑可删除单条规则。"
        }
        return nil
    }
    override func tableView(_ tableView: UITableView,
                            trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let g = groups[indexPath.section]
        guard indexPath.row < g.entries.count else { return nil }
        let entry = g.entries[indexPath.row]
        let del = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
            RuleManager.shared.remove(host: entry.host, selector: entry.selector)
            NotificationCenter.default.post(name: .pagerRulesChanged, object: nil)
            done(true)
            DispatchQueue.main.async { self?.reloadList() }
        }
        return UISwipeActionsConfiguration(actions: [del])
    }
    override func tableView(_ tableView: UITableView,
                            commit editingStyle: UITableViewCell.EditingStyle,
                            forRowAt indexPath: IndexPath) {
        if editingStyle == .delete {
            let g = groups[indexPath.section]
            guard indexPath.row < g.entries.count else { return }
            let entry = g.entries[indexPath.row]
            RuleManager.shared.remove(host: entry.host, selector: entry.selector)
            NotificationCenter.default.post(name: .pagerRulesChanged, object: nil)
            reloadList()
        }
    }
}

// MARK: - Cookie / Token 提取

final class CookieViewController: UIViewController, UITableViewDelegate, UITableViewDataSource {

    private let browserTab: BrowserTab?
    private var cookies: [HTTPCookie] = []
    private let tableView = UITableView()
    private let infoLabel = UILabel()

    init(tab: BrowserTab?) { self.browserTab = tab; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Cookie 与 Token"
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .action,
                                                            target: self, action: #selector(exportMenu))

        infoLabel.font = .systemFont(ofSize: 12)
        infoLabel.textColor = .secondaryLabel
        infoLabel.textAlignment = .center
        infoLabel.translatesAutoresizingMaskIntoConstraints = false
        tableView.delegate = self
        tableView.dataSource = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        let scanBtn = UIButton(type: .system)
        scanBtn.setTitle("扫描当前页 Token（localStorage / sessionStorage / Cookie）", for: .normal)
        scanBtn.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
        scanBtn.addTarget(self, action: #selector(scanTokens), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [infoLabel, scanBtn, tableView])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            infoLabel.heightAnchor.constraint(equalToConstant: 30),
            scanBtn.heightAnchor.constraint(equalToConstant: 44)
        ])
        loadCookies()
    }

    @objc private func close() { dismiss(animated: true) }

    private func loadCookies() {
        let store = browserTab?.webView.configuration.websiteDataStore.httpCookieStore
            ?? WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { [weak self] list in
            let sorted = list.sorted { $0.domain < $1.domain }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.cookies = sorted
                self.infoLabel.text = "当前会话共 \(list.count) 条 Cookie（含 HttpOnly），仅本 App 内"
                self.tableView.reloadData()
            }
        }
    }

    @objc private func scanTokens() {
        browserTab?.scanTokens()
    }

    @objc private func exportMenu() {
        let ac = UIAlertController(title: "导出 Cookie", message: nil, preferredStyle: .actionSheet)
        ac.addAction(UIAlertAction(title: "复制为 Netscape 格式", style: .default) { [weak self] _ in
            guard let self = self else { return }
            copyText(self.netscape())
            presentAfterDismiss(from: self) { showMessage("已复制", from: self) }
        })
        ac.addAction(UIAlertAction(title: "复制为 JSON", style: .default) { [weak self] _ in
            guard let self = self else { return }
            copyText(self.json())
            presentAfterDismiss(from: self) { showMessage("已复制", from: self) }
        })
        ac.addAction(UIAlertAction(title: "分享 JSON 文件", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let text = self.json()
            presentAfterDismiss(from: self) { shareText(text, from: self) }
        })
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        ac.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(ac, animated: true)
    }

    private func netscape() -> String {
        var lines = ["# Netscape HTTP Cookie File"]
        for c in cookies {
            let domain = c.domain.hasPrefix(".") ? "TRUE" : "FALSE"
            let expiry = Int64(c.expiresDate?.timeIntervalSince1970 ?? 0)
            lines.append("\(c.domain)\t\(domain)\t\(c.path)\t\(c.isSecure ? "TRUE" : "FALSE")\t\(expiry)\t\(c.name)\t\(c.value)")
        }
        return lines.joined(separator: "\n")
    }

    private func json() -> String {
        let arr = cookies.map { ["domain": $0.domain, "name": $0.name, "value": $0.value,
                                 "path": $0.path, "secure": $0.isSecure, "httpOnly": $0.isHTTPOnly] }
        guard let d = try? JSONSerialization.data(withJSONObject: arr, options: .prettyPrinted) else { return "[]" }
        return String(data: d, encoding: .utf8) ?? "[]"
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { cookies.count }
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let c = cookies[indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: "cookie")
        cell.textLabel?.text = "\(c.name) = \(String(c.value.prefix(60)))"
        cell.textLabel?.font = .systemFont(ofSize: 13)
        cell.detailTextLabel?.text = "\(c.domain)\(c.path) · \(c.isHTTPOnly ? "HttpOnly" : "") \(c.isSecure ? "Secure" : "")"
        cell.detailTextLabel?.font = .systemFont(ofSize: 11)
        return cell
    }
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let c = cookies[indexPath.row]
        copyText("\(c.name)=\(c.value)")
        showMessage("已复制该 Cookie", from: self)
    }
}

final class TokenResultViewController: UITableViewController {

    private let items: [[String: String]]

    init(items: [[String: String]]) { self.items = items; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "页面 Token 扫描结果 (\(items.count))"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .action,
                                                            target: self, action: #selector(shareAll))
    }
    @objc private func close() { dismiss(animated: true) }
    @objc private func shareAll() {
        guard let d = try? JSONSerialization.data(withJSONObject: items, options: .prettyPrinted) else { return }
        shareText(String(data: d, encoding: .utf8) ?? "[]", from: self)
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { items.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let it = items[indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: "token")
        cell.textLabel?.text = it["key"] ?? ""
        cell.textLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        cell.detailTextLabel?.text = "[\(it["source"] ?? "")] \(String((it["value"] ?? "").prefix(90)))"
        cell.detailTextLabel?.numberOfLines = 2
        cell.detailTextLabel?.font = .systemFont(ofSize: 11)
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        copyText(items[indexPath.row]["value"] ?? "")
        showMessage("已复制 Token 值", from: self)
    }
}

// MARK: - 下载管理（ALook 风格：下载中 / 已完成 + 分类文件管理）

private final class FilePreviewViewController: QLPreviewController, QLPreviewControllerDataSource {
    private let fileURL: URL
    init(fileURL: URL) {
        self.fileURL = fileURL
        super.init(nibName: nil, bundle: nil)
        dataSource = self
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { fileURL as QLPreviewItem }
}

final class DownloadListViewController: UITableViewController {

    private struct Section {
        let category: FileCategory
        let records: [DownloadRecord]
    }

    private let segment = UISegmentedControl(items: ["下载中", "已完成"])
    private var activeRecords: [DownloadRecord] = []
    private var sections: [Section] = []
    private let emptyLabel = UILabel()
    private var refreshTimer: Timer?
    var browserTab: BrowserTab?

    private var showingActive: Bool { segment.selectedSegmentIndex == 0 }

    override init(style: UITableView.Style) { super.init(style: style) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "下载管理"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .add,
                                                            target: self, action: #selector(manualAdd))
        segment.selectedSegmentIndex = 0
        segment.addTarget(self, action: #selector(segmentChanged), for: .valueChanged)
        navigationItem.titleView = segment
        tableView.rowHeight = 74

        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.font = .systemFont(ofSize: 14)
        emptyLabel.text = "当前没有下载任务\n\n在网页里点击下载链接，或点右上角 ＋ 添加直链。"

        NotificationCenter.default.addObserver(self, selector: #selector(reloadList),
                                               name: .pagerDownloadsChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadList),
                                               name: .pagerDownloadFinished, object: nil)
        reloadList()
        startRefreshTimer()
    }

    deinit { refreshTimer?.invalidate() }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        refreshTimer?.invalidate(); refreshTimer = nil
    }

    private func startRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            guard let self = self, self.showingActive, !self.activeRecords.isEmpty else { return }
            self.reloadList()
        }
    }

    @objc private func close() { dismiss(animated: true) }
    @objc private func manualAdd() {
        navigationController?.pushViewController(ManualDownloadViewController(tab: browserTab), animated: true)
    }
    @objc private func segmentChanged() {
        emptyLabel.text = showingActive ? "当前没有下载任务\n\n在网页里点击下载链接，或点右上角 ＋ 添加直链。" : "还没有已完成的文件\n\n下载完成后会自动按类型归类到这里。"
        reloadList()
        startRefreshTimer()
    }

    @objc private func reloadList() {
        let all = DownloadManager.shared.all
        activeRecords = all.filter { $0.status != .completed }.sorted { $0.date > $1.date }
        let completed = all.filter { $0.status == .completed }
        sections = FileCategory.allCases.compactMap { cat in
            let list = completed.filter { FileCategory.of(name: $0.filename, mime: $0.mime) == cat }
            return list.isEmpty ? nil : Section(category: cat, records: list)
        }
        tableView.backgroundView = (showingActive ? activeRecords.isEmpty : completed.isEmpty) ? emptyLabel : nil
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { showingActive ? 1 : sections.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        showingActive ? activeRecords.count : sections[section].records.count
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        showingActive ? "任务（\(activeRecords.count)）" : "\(sections[section].category.title)（\(sections[section].records.count)）"
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if showingActive && section == 0 {
            return "点击任务可暂停、继续、重试或取消；下载在 App 内部完成，支持后台继续。"
        }
        if !showingActive && section == sections.count - 1 {
            return "点击文件可预览、分享或另存为；左滑删除。磁力/电驴等 P2P 链接仍需外部下载器。"
        }
        return nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if showingActive {
            let rec = activeRecords[indexPath.row]
            let cell = UITableViewCell(style: .subtitle, reuseIdentifier: "active")
            cell.textLabel?.text = rec.filename
            cell.textLabel?.font = .systemFont(ofSize: 14, weight: .medium)
            cell.textLabel?.numberOfLines = 1
            let sizeText = rec.size > 0 ? "\(ByteCountFormatter.string(fromByteCount: rec.downloadedBytes, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: rec.size, countStyle: .file))" : ByteCountFormatter.string(fromByteCount: rec.downloadedBytes, countStyle: .file)
            cell.detailTextLabel?.text = "\(rec.status.title) · \(sizeText)"
            cell.detailTextLabel?.font = .systemFont(ofSize: 12)
            cell.detailTextLabel?.textColor = rec.status == .failed ? .systemRed : .secondaryLabel
            let progress = UIProgressView(progressViewStyle: .default)
            progress.progress = Float(rec.progress)
            progress.trackTintColor = UITheme.separator
            progress.progressTintColor = rec.status == .failed ? .systemRed : UITheme.accent
            progress.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(progress)
            NSLayoutConstraint.activate([
                progress.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
                progress.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
                progress.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -10),
                progress.heightAnchor.constraint(equalToConstant: 3)
            ])
            return cell
        }
        let s = sections[indexPath.section]
        let r = s.records[indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: "done")
        cell.textLabel?.text = r.filename
        cell.textLabel?.font = .systemFont(ofSize: 14)
        cell.textLabel?.numberOfLines = 1
        cell.imageView?.image = UIImage(systemName: Self.symbol(for: s.category))
        cell.imageView?.tintColor = UITheme.accent
        let size = ByteCountFormatter.string(fromByteCount: r.size, countStyle: .file)
        let date = DateFormatter.localizedString(from: r.date, dateStyle: .short, timeStyle: .short)
        cell.detailTextLabel?.text = "\(size) · \(date)"
        cell.detailTextLabel?.font = .systemFont(ofSize: 11)
        cell.detailTextLabel?.textColor = .secondaryLabel
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    private static func symbol(for category: FileCategory) -> String {
        switch category {
        case .document: return "doc.text"
        case .archive: return "archivebox"
        case .media: return "play.rectangle"
        case .image: return "photo"
        case .installer: return "app"
        case .other: return "paperclip"
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if showingActive {
            let rec = activeRecords[indexPath.row]
            showActiveActions(rec, source: tableView.rectForRow(at: indexPath))
            return
        }
        let s = sections[indexPath.section]
        let rec = s.records[indexPath.row]
        showCompletedActions(rec, source: tableView.rectForRow(at: indexPath))
    }

    private func showActiveActions(_ rec: DownloadRecord, source: CGRect) {
        let ac = UIAlertController(title: rec.filename, message: "\(rec.status.title)\n\(rec.errorMessage ?? rec.url)", preferredStyle: .actionSheet)
        if rec.status == .paused || rec.status == .failed || rec.status == .canceled {
            ac.addAction(UIAlertAction(title: rec.status == .failed ? "重试" : "继续", style: .default) { [weak self] _ in
                if rec.status == .failed || rec.status == .canceled { DownloadManager.shared.retry(id: rec.id) }
                else { DownloadManager.shared.resume(id: rec.id) }
                self?.reloadList()
            })
        } else {
            ac.addAction(UIAlertAction(title: "暂停", style: .default) { [weak self] _ in
                DownloadManager.shared.pause(id: rec.id); self?.reloadList()
            })
        }
        ac.addAction(UIAlertAction(title: "全部暂停", style: .default) { [weak self] _ in
            DownloadManager.shared.pauseAll(); self?.reloadList()
        })
        ac.addAction(UIAlertAction(title: "全部继续", style: .default) { [weak self] _ in
            DownloadManager.shared.resumeAll(); self?.reloadList()
        })
        ac.addAction(UIAlertAction(title: "取消任务", style: .destructive) { [weak self] _ in
            DownloadManager.shared.cancel(id: rec.id); self?.reloadList()
        })
        ac.addAction(UIAlertAction(title: "删除记录", style: .destructive) { [weak self] _ in
            DownloadManager.shared.delete(rec); self?.reloadList()
        })
        ac.addAction(UIAlertAction(title: "关闭", style: .cancel))
        ac.popoverPresentationController?.sourceView = tableView
        ac.popoverPresentationController?.sourceRect = source
        present(ac, animated: true)
    }

    private func showCompletedActions(_ rec: DownloadRecord, source: CGRect) {
        let ac = UIAlertController(title: rec.filename, message: rec.url, preferredStyle: .actionSheet)
        if let kind = rec.kind {
            ac.addAction(UIAlertAction(title: "复制链接", style: .default) { _ in
                UIPasteboard.general.string = rec.url; showMessage("已复制链接", from: self)
            })
            ac.addAction(UIAlertAction(title: "分享到外部下载器", style: .default) { [weak self] _ in
                guard let self = self else { return }
                if !rec.localPath.isEmpty, FileManager.default.fileExists(atPath: rec.localPath) {
                    DownloadManager.share(fileURL: URL(fileURLWithPath: rec.localPath), from: self)
                } else if let u = URL(string: rec.url), UIApplication.shared.canOpenURL(u) {
                    UIApplication.shared.open(u, options: [:], completionHandler: nil)
                } else {
                    showMessage("未安装支持 \(kind) 协议的应用，可复制链接或分享种子文件", from: self)
                }
            })
        } else if FileManager.default.fileExists(atPath: rec.localPath) {
            ac.addAction(UIAlertAction(title: "预览 / 打开", style: .default) { [weak self] _ in
                self?.navigationController?.pushViewController(FilePreviewViewController(fileURL: URL(fileURLWithPath: rec.localPath)), animated: true)
            })
            ac.addAction(UIAlertAction(title: "分享 / 另存为", style: .default) { [weak self] _ in
                guard let self = self else { return }
                DownloadManager.share(fileURL: URL(fileURLWithPath: rec.localPath), from: self)
            })
        }
        ac.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
            DownloadManager.shared.delete(rec); self?.reloadList()
        })
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        ac.popoverPresentationController?.sourceView = tableView
        ac.popoverPresentationController?.sourceRect = source
        present(ac, animated: true)
    }

    override func tableView(_ tableView: UITableView,
                            trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let rec: DownloadRecord
        if showingActive { rec = activeRecords[indexPath.row] }
        else { rec = sections[indexPath.section].records[indexPath.row] }
        let del = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
            DownloadManager.shared.delete(rec)
            self?.reloadList()
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [del])
    }
}

// MARK: - 书签与历史

final class BookmarkHistoryViewController: UITableViewController {

    private let segment = UISegmentedControl(items: ["书签", "历史"])
    private var isBookmark: Bool { segment.selectedSegmentIndex == 0 }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "书签与历史"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
        navigationItem.titleView = segment
        segment.selectedSegmentIndex = 0
        segment.addTarget(self, action: #selector(segmentChanged), for: .valueChanged)
        tableView.rowHeight = 56
    }
    @objc private func close() { dismiss(animated: true) }
    @objc private func segmentChanged() { tableView.reloadData() }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        isBookmark ? AppSettings.shared.bookmarks.count : AppSettings.shared.history.count
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: "bh")
        if isBookmark {
            let b = AppSettings.shared.bookmarks[indexPath.row]
            cell.textLabel?.text = b.title
            cell.detailTextLabel?.text = b.url
        } else {
            let h = AppSettings.shared.history[indexPath.row]
            cell.textLabel?.text = h.title
            cell.detailTextLabel?.text = h.url
        }
        cell.detailTextLabel?.numberOfLines = 1
        cell.detailTextLabel?.font = .systemFont(ofSize: 11)
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let url = isBookmark ? AppSettings.shared.bookmarks[indexPath.row].url
                             : AppSettings.shared.history[indexPath.row].url
        if let u = URL(string: url) {
            NotificationCenter.default.post(name: .pagerLoadURL, object: u)
            dismiss(animated: true)
        }
    }
    override func tableView(_ tableView: UITableView,
                            commit editingStyle: UITableViewCell.EditingStyle,
                            forRowAt indexPath: IndexPath) {
        if editingStyle == .delete {
            if isBookmark {
                var list = AppSettings.shared.bookmarks
                list.remove(at: indexPath.row)
                AppSettings.shared.bookmarks = list
            } else {
                var list = AppSettings.shared.history
                list.remove(at: indexPath.row)
                AppSettings.shared.history = list
            }
            tableView.deleteRows(at: [indexPath], with: .automatic)
        }
    }
}

// MARK: - 日志

final class LogViewController: UITableViewController {

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "运行日志"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "清空", style: .plain,
                                                            target: self, action: #selector(clear))
    }
    @objc private func close() { dismiss(animated: true) }
    @objc private func clear() { AppSettings.shared.clearLogs(); tableView.reloadData() }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        AppSettings.shared.logs.count
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let e = AppSettings.shared.logs[indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: "log")
        cell.textLabel?.text = "[\(e.source)] \(e.message)"
        cell.textLabel?.font = .systemFont(ofSize: 12)
        cell.textLabel?.numberOfLines = 2
        cell.detailTextLabel?.text = DateFormatter.localizedString(from: e.date, dateStyle: .short, timeStyle: .medium)
        cell.detailTextLabel?.font = .systemFont(ofSize: 10)
        return cell
    }
}
