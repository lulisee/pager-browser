import Foundation
import UIKit

/// 文件嗅探面板：按类型分类列出当前页面里发现的可下载文件，点击可下载
final class SniffListViewController: UITableViewController {

    private weak var browserTab: BrowserTab?

    private struct Section {
        let category: FileCategory
        let entries: [SniffManager.Entry]
    }

    private var sections: [Section] = []
    private let emptyLabel = UILabel()

    init(tab: BrowserTab?) {
        self.browserTab = tab
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "文件嗅探"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "操作", style: .plain,
                                                            target: self, action: #selector(actions))
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.font = .systemFont(ofSize: 14)
        emptyLabel.text = "还没有嗅探到文件\n\n打开包含 PDF、压缩包、音视频、安装包等链接的页面，\n这里会自动按类型列出可下载的文件。\n\n也可以点右上角「操作」重新嗅探当前页。"
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: .pagerSniffUpdated, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(showDownloadError(_:)),
                                               name: .pagerDownloadFailed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(showDownloadDone(_:)),
                                               name: .pagerDownloadFinished, object: nil)
        refresh()
    }

    @objc private func close() { dismiss(animated: true) }

    @objc private func refresh() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let all = SniffManager.shared.all
            self.sections = FileCategory.allCases.compactMap { cat in
                let list = all.filter { entry in
                    let probe = entry.name.contains(".") ? entry.name : "file." + entry.ext
                    return FileCategory.of(name: probe) == cat
                }
                return list.isEmpty ? nil : Section(category: cat, entries: list)
            }
            self.tableView.backgroundView = all.isEmpty ? self.emptyLabel : nil
            self.tableView.reloadData()
        }
    }

    @objc private func actions() {
        let ac = UIAlertController(title: "文件嗅探", message: nil, preferredStyle: .actionSheet)
        ac.addAction(UIAlertAction(title: "重新嗅探当前页", style: .default) { [weak self] _ in
            guard let self = self else { return }
            guard let tab = self.browserTab else { self.toast("当前页面已关闭"); return }
            tab.webView.evaluateJavaScript(JSAssets.sniffJS, completionHandler: nil)
            self.toast("正在重新嗅探当前页…")
        })
        ac.addAction(UIAlertAction(title: "清空嗅探记录", style: .destructive) { [weak self] _ in
            SniffManager.shared.clear()
            self?.refresh()
        })
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        ac.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(ac, animated: true)
    }

    // MARK: - 下载

    private func download(_ entry: SniffManager.Entry) {
        guard let tab = browserTab, let u = URL(string: entry.url) else {
            presentAfterDismiss(from: self) {
                showMessage("无法下载：页面已关闭或链接无效", from: self)
            }
            return
        }
        tab.startDownload(url: u, name: entry.name)
        toast("已开始下载：\(entry.name)")
    }

    @objc private func showDownloadError(_ note: Notification) {
        let msg = (note.object as? String) ?? "未知错误"
        presentAfterDismiss(from: self) {
            showMessage("下载失败：\(msg)", from: self)
        }
    }

    @objc private func showDownloadDone(_ note: Notification) {
        guard let rec = note.object as? DownloadRecord, rec.kind == nil else { return }
        toast("下载完成：\(rec.filename)")
    }

    /// 轻提示：显示在当前面板上方，1.5 秒后淡出
    private func toast(_ text: String) {
        guard let host = navigationController?.view else { return }
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        label.textAlignment = .center
        label.layer.cornerRadius = 8
        label.clipsToBounds = true
        label.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            label.bottomAnchor.constraint(equalTo: host.safeAreaLayoutGuide.bottomAnchor, constant: -24),
            label.widthAnchor.constraint(lessThanOrEqualTo: host.widthAnchor, multiplier: 0.86),
            label.heightAnchor.constraint(equalToConstant: 34)
        ])
        UIView.animate(withDuration: 0.25, delay: 1.5, options: .curveEaseOut, animations: {
            label.alpha = 0
        }) { _ in label.removeFromSuperview() }
    }

    // MARK: - Table

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].entries.count
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        let s = sections[section]
        return "\(s.category.title)（\(s.entries.count)）"
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if section == sections.count - 1 {
            return "点击条目可下载或复制链接，左滑移除；嗅探只列出页面里出现过的文件链接，不会自动下载。"
        }
        return nil
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let s = sections[indexPath.section]
        guard indexPath.row < s.entries.count else { return UITableViewCell() }
        let e = s.entries[indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.text = e.name
        cell.textLabel?.font = .systemFont(ofSize: 14)
        cell.textLabel?.numberOfLines = 1
        let host = URL(string: e.pageURL)?.host ?? ""
        cell.detailTextLabel?.text = e.pageTitle.isEmpty ? host : "\(e.pageTitle) · \(host)"
        cell.detailTextLabel?.numberOfLines = 1
        cell.detailTextLabel?.font = .systemFont(ofSize: 11)
        cell.detailTextLabel?.textColor = .secondaryLabel
        let btn = UIButton(type: .system)
        btn.setTitle("下载", for: .normal)
        btn.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        btn.frame = CGRect(x: 0, y: 0, width: 56, height: 32)
        btn.addAction(UIAction { [weak self] _ in self?.download(e) }, for: .touchUpInside)
        cell.accessoryView = btn
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let s = sections[indexPath.section]
        guard indexPath.row < s.entries.count else { return }
        let e = s.entries[indexPath.row]
        let ac = UIAlertController(title: e.name, message: e.url, preferredStyle: .actionSheet)
        ac.addAction(UIAlertAction(title: "下载", style: .default) { [weak self] _ in
            self?.download(e)
        })
        ac.addAction(UIAlertAction(title: "复制下载链接", style: .default) { [weak self] _ in
            UIPasteboard.general.string = e.url
            self?.toast("已复制链接")
        })
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        ac.popoverPresentationController?.sourceView = tableView
        ac.popoverPresentationController?.sourceRect = tableView.rectForRow(at: indexPath)
        present(ac, animated: true)
    }
    override func tableView(_ tableView: UITableView,
                            trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let s = sections[indexPath.section]
        guard indexPath.row < s.entries.count else { return nil }
        let e = s.entries[indexPath.row]
        let del = UIContextualAction(style: .destructive, title: "移除") { [weak self] _, _, done in
            SniffManager.shared.remove(url: e.url)
            self?.refresh()
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [del])
    }
}
