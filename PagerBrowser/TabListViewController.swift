import Foundation
import UIKit

/// 标签页切换面板：列出全部标签，点击切换，右上角新建，左滑关闭
final class TabListViewController: UITableViewController {

    private weak var browser: ViewController?
    private var summaries: [ViewController.TabSummary] = []
    private var pendingReload = false

    init(browser: ViewController) {
        self.browser = browser
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "标签页"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .add,
                                                            target: self, action: #selector(newTab))
        refreshFromBrowser()
    }

    @objc private func close() { dismiss(animated: true) }

    @objc private func newTab() {
        browser?.addNewTab()
        dismiss(animated: true)
    }

    /// 由浏览器在标签标题/数量变化时调用；合并到下一轮 runloop 刷新，避免在 cell 事件中途重建列表
    func reloadFromBrowser() {
        guard isViewLoaded, !pendingReload else { return }
        pendingReload = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.pendingReload = false
            self.refreshFromBrowser()
        }
    }

    private func refreshFromBrowser() {
        let fresh = browser?.tabSummaries ?? []
        guard fresh != summaries else { return }
        summaries = fresh
        title = "标签页（\(summaries.count)）"
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 1 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        summaries.count
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard indexPath.row < summaries.count else { return UITableViewCell() }
        let s = summaries[indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.text = s.title
        cell.textLabel?.font = .systemFont(ofSize: 15, weight: s.isCurrent ? .semibold : .regular)
        cell.textLabel?.numberOfLines = 1
        cell.textLabel?.textColor = s.isCurrent ? .systemBlue : .label
        cell.detailTextLabel?.text = s.url
        cell.detailTextLabel?.numberOfLines = 1
        cell.detailTextLabel?.font = .systemFont(ofSize: 11)
        cell.detailTextLabel?.textColor = .secondaryLabel
        if s.isCurrent {
            let img = UIImage(systemName: "checkmark.circle.fill")
            cell.imageView?.image = img
            cell.imageView?.tintColor = .systemBlue
        }
        let x = UIButton(type: .system)
        x.setTitle("✕", for: .normal)
        x.setTitleColor(.secondaryLabel, for: .normal)
        x.titleLabel?.font = .systemFont(ofSize: 15)
        x.frame = CGRect(x: 0, y: 0, width: 32, height: 32)
        x.addAction(UIAction { [weak self] _ in
            self?.browser?.closeTab(at: indexPath.row)
        }, for: .touchUpInside)
        cell.accessoryView = x
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.row < summaries.count else { return }
        browser?.switchTo(indexPath.row)
        dismiss(animated: true)
    }
    override func tableView(_ tableView: UITableView,
                            trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard indexPath.row < summaries.count else { return nil }
        let close = UIContextualAction(style: .destructive, title: "关闭") { [weak self] _, _, done in
            self?.browser?.closeTab(at: indexPath.row)
            done(true)
        }
        let others = UIContextualAction(style: .normal, title: "关闭其他") { [weak self] _, _, done in
            self?.browser?.closeOtherTabs(keeping: indexPath.row)
            done(true)
        }
        others.backgroundColor = .systemOrange
        return UISwipeActionsConfiguration(actions: [close, others])
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard !summaries.isEmpty else { return nil }
        return "点击标签切换 · 左滑可关闭或关闭其他 · 右上角 ＋ 新建标签"
    }
}
