import Foundation
import UIKit

/// 国内外广告平台屏蔽设置：总开关、平台分类、自定义域名
final class AdBlockViewController: UITableViewController {

    override init(style: UITableView.Style) { super.init(style: style) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "广告平台屏蔽"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .add,
                                                            target: self, action: #selector(addDomain))
    }

    @objc private func close() { dismiss(animated: true) }

    private func notifyChanged() {
        NotificationCenter.default.post(name: .pagerAdBlockChanged, object: nil)
    }

    @objc private func toggleMaster(_ sw: UISwitch) {
        AppSettings.shared.adBlockEnabled = sw.isOn
        notifyChanged()
        DispatchQueue.main.async { [weak self] in self?.tableView.reloadData() }
    }

    @objc private func toggleGroup(_ sw: UISwitch) {
        guard AdBlockManager.allGroups.indices.contains(sw.tag) else { return }
        let key = AdBlockManager.allGroups[sw.tag].key
        var set = AppSettings.shared.adBlockGroups
        if sw.isOn { set.insert(key) } else { set.remove(key) }
        AppSettings.shared.adBlockGroups = set
        notifyChanged()
    }

    @objc private func addDomain() {
        let ac = UIAlertController(title: "添加屏蔽域名", message: "只拦截该域名作为第三方资源加载，例如 ad.example.com", preferredStyle: .alert)
        ac.addTextField { $0.placeholder = "ad.example.com"; $0.autocapitalizationType = .none }
        ac.addAction(UIAlertAction(title: "添加", style: .default) { [weak self] _ in
            guard let self = self else { return }
            var raw = (ac.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            raw = raw.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !raw.isEmpty, !raw.contains(" "), raw.contains(".") else {
                showMessage("请输入有效域名", from: self); return
            }
            var list = AppSettings.shared.adBlockCustomDomains
            if !list.contains(raw) {
                list.append(raw)
                AppSettings.shared.adBlockCustomDomains = list
                self.notifyChanged()
            }
            self.tableView.reloadData()
        })
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(ac, animated: true)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 3 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 1
        case 1: return AdBlockManager.allGroups.count
        default: return max(1, AppSettings.shared.adBlockCustomDomains.count)
        }
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "总开关"
        case 1: return "内置广告平台分类（已启用 \(AdBlockManager.shared.enabledDomainCount) 个域名）"
        default: return "自定义屏蔽域名"
        }
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch section {
        case 0: return "通过系统 WKContentRuleList 在网络层拦截广告请求，并隐藏常见广告容器；改动将在下一次页面加载生效。"
        case 1: return "「统计与行为追踪」默认可选，关闭它可减少误伤；修改分类后会自动重载当前网页。"
        default: return "右上角 ＋ 添加域名，左滑可删除。"
        }
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let s = AppSettings.shared
        switch indexPath.section {
        case 0:
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            cell.textLabel?.text = "启用国内外广告平台屏蔽"
            let sw = UISwitch(); sw.isOn = s.adBlockEnabled
            sw.addTarget(self, action: #selector(toggleMaster(_:)), for: .valueChanged)
            cell.accessoryView = sw
            cell.selectionStyle = .none
            return cell
        case 1:
            let g = AdBlockManager.allGroups[indexPath.row]
            let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
            cell.textLabel?.text = g.title
            cell.detailTextLabel?.text = "\(g.domains.count) 个域名"
            cell.detailTextLabel?.font = .systemFont(ofSize: 11)
            cell.detailTextLabel?.textColor = .secondaryLabel
            let sw = UISwitch(); sw.isOn = s.adBlockGroups.contains(g.key); sw.tag = indexPath.row
            sw.addTarget(self, action: #selector(toggleGroup(_:)), for: .valueChanged)
            cell.accessoryView = sw
            cell.selectionStyle = .none
            return cell
        default:
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            let list = s.adBlockCustomDomains
            cell.textLabel?.text = list.isEmpty ? "暂无自定义域名，点右上角 ＋ 添加" : list[indexPath.row]
            cell.textLabel?.font = .systemFont(ofSize: 13)
            cell.selectionStyle = .none
            return cell
        }
    }
    override func tableView(_ tableView: UITableView,
                            trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard indexPath.section == 2 else { return nil }
        let list = AppSettings.shared.adBlockCustomDomains
        guard indexPath.row < list.count else { return nil }
        let domain = list[indexPath.row]
        let del = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
            var next = AppSettings.shared.adBlockCustomDomains
            next.removeAll { $0 == domain }
            AppSettings.shared.adBlockCustomDomains = next
            self?.notifyChanged()
            done(true)
            DispatchQueue.main.async { self?.tableView.reloadData() }
        }
        return UISwipeActionsConfiguration(actions: [del])
    }
}
