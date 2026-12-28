import Foundation
import UIKit

/// 手动添加下载任务：直链 / 迅雷 / 磁力 / BT 种子 / 电驴
final class ManualDownloadViewController: UITableViewController, UITextFieldDelegate {

    private enum Kind: String, CaseIterable {
        case direct = "直链下载"
        case thunder = "迅雷下载"
        case magnet = "磁力下载"
        case bt = "BT 种子下载"
        case ed2k = "电驴下载"
    }

    private weak var browserTab: BrowserTab?
    private var kind: Kind = .direct
    private let linkField = UITextField()

    init(tab: BrowserTab?) {
        self.browserTab = tab
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "手动添加下载任务"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
        linkField.placeholder = "粘贴 http(s) / thunder:// / magnet:? / ed2k:// 链接"
        linkField.autocapitalizationType = .none
        linkField.autocorrectionType = .no
        linkField.returnKeyType = .go
        linkField.font = .systemFont(ofSize: 14)
        linkField.delegate = self
    }

    @objc private func close() { dismiss(animated: true) }
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder(); submit(); return true
    }

    private var rawLink: String {
        linkField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private func externalOpen(_ url: URL) -> Bool {
        guard UIApplication.shared.canOpenURL(url) else { return false }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
        return true
    }

    /// 把 http(s) 直链包装为 thunder:// 协议（迅雷标准：base64("AA" + url + "ZZ")）
    private func thunderLink(from url: String) -> String? {
        guard let data = ("AA" + url + "ZZ").data(using: .utf8) else { return nil }
        return "thunder://" + data.base64EncodedString()
    }

    /// 解析 thunder:// 里的真实地址
    private func unwrapThunder(_ raw: String) -> String? {
        guard let b64 = raw.lowercased().hasPrefix("thunder://")
                ? String(raw.dropFirst("thunder://".count)) : nil,
              let data = Data(base64Encoded: b64),
              let text = String(data: data, encoding: .utf8) else { return nil }
        var s = text
        if s.hasPrefix("AA") { s = String(s.dropFirst(2)) }
        if s.hasSuffix("ZZ") { s = String(s.dropLast(2)) }
        return s
    }

    private func submit() {
        let raw = rawLink
        guard !raw.isEmpty else { showMessage("请先输入或粘贴下载链接", from: self); return }
        let lower = raw.lowercased()

        if lower.hasPrefix("thunder://") {
            guard let real = unwrapThunder(raw), let u = URL(string: real),
                  ["http", "https"].contains(u.scheme?.lowercased() ?? "") else {
                recordAndTryExternal(kind: "thunder", raw: raw, display: "迅雷链接")
                return
            }
            startHTTP(u, name: nil)
            showMessage("已从迅雷链接解析出直链并开始下载", from: self)
            return
        }
        if lower.hasPrefix("magnet:") {
            recordAndTryExternal(kind: "magnet", raw: raw, display: "磁力链接")
            return
        }
        if lower.hasPrefix("ed2k://") {
            recordAndTryExternal(kind: "ed2k", raw: raw, display: "电驴链接")
            return
        }
        if let u = URL(string: raw), ["http", "https"].contains(u.scheme?.lowercased() ?? "") {
            if kind == .thunder {
                guard let t = thunderLink(from: raw) else { return }
                UIPasteboard.general.string = t
                let opened = URL(string: t).map { externalOpen($0) } ?? false
                showMessage(opened ? "已生成迅雷链接并尝试唤起迅雷" : "已生成迅雷链接并复制到剪贴板", from: self)
                return
            }
            startHTTP(u, name: nil)
            return
        }
        showMessage("链接格式无法识别，请检查后重试", from: self)
    }

    private func startHTTP(_ url: URL, name: String?) {
        guard let tab = browserTab else {
            showMessage("页面已关闭，无法携带 Cookie 下载", from: self); return
        }
        tab.startDownload(url: url, name: name)
        UIPasteboard.general.string = url.absoluteString
        showMessage("已开始下载，完成后可在「下载管理」查看", from: self)
    }

    private func recordAndTryExternal(kind: String, raw: String, display: String) {
        var label = display
        if kind == "magnet" {
            // 从 magnet 中提取 btih 方便辨认
            if let range = raw.range(of: "urn:btih:([a-fA-F0-9]{40})", options: .regularExpression) {
                let hash = String(raw[range]).replacingOccurrences(of: "urn:btih:", with: "")
                label = "磁力 \(String(hash.prefix(12)))… "
            }
        }
        DownloadManager.shared.recordManual(kind: kind, filename: label + String(raw.prefix(60)), url: raw)
        UIPasteboard.general.string = raw
        let opened = URL(string: raw).map { externalOpen($0) } ?? false
        if opened {
            showMessage("已记录到下载管理并尝试唤起外部下载器", from: self)
        } else {
            showMessage("本机未安装支持该协议的应用，链接已复制并记录到下载管理", from: self)
        }
    }

    private func copyThunderForCurrentLink() {
        guard let u = URL(string: rawLink), ["http", "https"].contains(u.scheme?.lowercased() ?? ""),
              let t = thunderLink(from: u.absoluteString) else {
            showMessage("请先输入 http(s) 直链", from: self); return
        }
        UIPasteboard.general.string = t
        showMessage("迅雷链接已复制", from: self)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 3 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? Kind.allCases.count : 1
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        ["下载类型", "下载链接", "操作"][section]
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 2 ? "直链与 .torrent 种子由本 App 直接下载；选择「迅雷下载」可把直链转换为 thunder:// 链接；磁力与电驴链接会尝试唤起已安装的外部下载器，并复制到剪贴板与下载管理。" : nil
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.selectionStyle = .none
        if indexPath.section == 0 {
            cell.textLabel?.text = Kind.allCases[indexPath.row].rawValue
            cell.accessoryType = kind == Kind.allCases[indexPath.row] ? .checkmark : .none
            return cell
        }
        if indexPath.section == 1 {
            cell.contentView.addSubview(linkField)
            linkField.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                linkField.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
                linkField.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
                linkField.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
                linkField.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor)
            ])
            return cell
        }
        cell.textLabel?.text = "开始处理链接"
        cell.textLabel?.textColor = .systemBlue
        cell.textLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        cell.textLabel?.textAlignment = .center
        cell.selectionStyle = .default
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 {
            kind = Kind.allCases[indexPath.row]
            tableView.reloadSections(IndexSet(integer: 0), with: .none)
        } else if indexPath.section == 2 {
            submit()
        }
    }
}
