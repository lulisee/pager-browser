import Foundation
import UIKit
import UniformTypeIdentifiers

/// 手动添加下载任务：直链 / 迅雷 / 磁力 / BT 种子 / 电驴
/// 说明：磁力与电驴属于 P2P 协议，iOS 沙盒内无法脱离外部下载器完成下载；
/// 本面板提供协议解析、种子文件解析/导入、记录保存、复制链接、分享文件与唤起外部下载器。
final class ManualDownloadViewController: UITableViewController, UITextFieldDelegate, UIDocumentPickerDelegate {

    private enum Kind: String, CaseIterable {
        case direct = "直链下载"
        case thunder = "迅雷下载"
        case magnet = "磁力下载"
        case bt = "BT 种子下载"
        case ed2k = "电驴下载"
    }

    private struct ParseResult {
        var title: String = ""
        var detail: String = ""
        var raw: String = ""
        var kind: String? = nil
        var localPath: String = ""
    }

    private weak var browserTab: BrowserTab?
    private var kind: Kind = .direct
    private let linkField = UITextField()
    private var parsed: ParseResult?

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
        linkField.placeholder = "粘贴 http(s) / thunder:// / magnet:? / ed2k://"
        linkField.autocapitalizationType = .none
        linkField.autocorrectionType = .no
        linkField.returnKeyType = .go
        linkField.font = .systemFont(ofSize: 14)
        linkField.delegate = self
        linkField.addTarget(self, action: #selector(linkChanged), for: .editingChanged)
    }

    @objc private func close() { dismiss(animated: true) }
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder(); submit(); return true
    }

    @objc private func linkChanged() {
        // 粘贴带协议头的链接时自动定位到对应类型，减少手动选择
        let lower = rawLink.lowercased()
        if lower.hasPrefix("thunder://") { setKind(.thunder) }
        else if lower.hasPrefix("magnet:") { setKind(.magnet) }
        else if lower.hasPrefix("ed2k://") { setKind(.ed2k) }
        else if lower.hasSuffix(".torrent") || lower.contains(".torrent?") { setKind(.bt) }
    }

    private func setKind(_ k: Kind) {
        guard kind != k else { return }
        kind = k
        tableView.reloadSections(IndexSet(integer: 0), with: .none)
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

    /// 解析磁力链接：dn= 名称、xt=urn:btih: 哈希、tr= Tracker 数
    private func parseMagnet(_ raw: String) -> ParseResult {
        var r = ParseResult()
        r.raw = raw
        r.kind = "magnet"
        var name = ""
        var hash = ""
        var trackers = 0
        for part in raw.split(separator: "&") {
            let s = String(part)
            if s.lowercased().hasPrefix("dn=") {
                let v = String(s.dropFirst(3)).replacingOccurrences(of: "+", with: " ")
                name = v.removingPercentEncoding ?? v
            } else if s.lowercased().hasPrefix("xt=urn:btih:") {
                hash = String(s.dropFirst("xt=urn:btih:".count))
            } else if s.lowercased().hasPrefix("tr=") {
                trackers += 1
            }
        }
        r.title = name.isEmpty ? (hash.isEmpty ? "磁力链接" : "磁力 \(String(hash.prefix(12)))…") : name
        var lines: [String] = []
        if !hash.isEmpty { lines.append("BTIH：\(hash)") }
        if trackers > 0 { lines.append("Tracker：\(trackers) 个") }
        r.detail = lines.isEmpty ? "磁力链接（无额外元数据）" : lines.joined(separator: "\n")
        return r
    }

    /// 解析电驴链接：ed2k://|file|文件名|大小|哈希|/
    private func parseED2K(_ raw: String) -> ParseResult {
        var r = ParseResult()
        r.raw = raw
        r.kind = "ed2k"
        let parts = raw.split(separator: "|")
        var name = "", sizeText = "", hash = ""
        if parts.count >= 5, parts[1].lowercased() == "file" {
            name = String(parts[2])
            sizeText = String(parts[3])
            hash = String(parts[4])
        }
        r.title = name.isEmpty ? "电驴资源" : name
        var lines: [String] = []
        if let bytes = Int64(sizeText), bytes > 0 {
            lines.append("大小：\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
        }
        if !hash.isEmpty { lines.append("ED2K 哈希：\(hash)") }
        r.detail = lines.isEmpty ? "电驴链接（无额外元数据）" : lines.joined(separator: "\n")
        return r
    }

    /// 最小 bencode 解析：提取 .torrent 的 info.name、总长度与 announce
    private func parseTorrent(_ data: Data) -> (name: String?, size: Int64, tracker: String?) {
        let bytes = [UInt8](data)
        func readString(_ i: inout Int, _ end: Int) -> String? {
            guard i < end, bytes[i] == 34 else { return nil }   // '"'
            i += 1
            let start = i
            while i < end && bytes[i] != 58 { i += 1 }          // ':'
            guard i < end, let len = Int(String(decoding: bytes[start..<i], as: UTF8.self)) else { return nil }
            i += 1
            guard i + len <= end else { return nil }
            let s = String(decoding: bytes[i..<(i + len)], as: UTF8.self)
            i += len
            return s
        }
        func readInt(_ i: inout Int, _ end: Int) -> Int64? {
            guard i < end, bytes[i] == 105 else { return nil }  // 'i'
            i += 1
            let start = i
            while i < end && bytes[i] != 101 { i += 1 }         // 'e'
            guard i < end, let v = Int64(String(decoding: bytes[start..<i], as: UTF8.self)) else { return nil }
            i += 1
            return v
        }
        func skipValue(_ i: inout Int, _ end: Int) {
            guard i < end else { return }
            let c = bytes[i]
            if c == 105 { _ = readInt(&i, end); return }        // i...e
            if c == 108 {                                       // l...e
                i += 1
                while i < end && bytes[i] != 101 { skipValue(&i, end) }
                if i < end { i += 1 }
                return
            }
            if c == 100 {                                       // d...e
                i += 1
                while i < end && bytes[i] != 101 {
                    guard readString(&i, end) != nil else { return }
                    skipValue(&i, end)
                }
                if i < end { i += 1 }
                return
            }
            if c == 34 { _ = readString(&i, end); return }
            i += 1
        }
        var name: String?, tracker: String?, totalSize: Int64 = 0
        var i = 0, end = bytes.count
        guard i < end, bytes[i] == 100 else { return (nil, 0, nil) }
        i += 1
        while i < end && bytes[i] != 101 {
            guard let key = readString(&i, end) else { break }
            if key == "announce" {
                tracker = readString(&i, end)
            } else if key == "info" {
                if i < end && bytes[i] == 100 {
                    i += 1
                    while i < end && bytes[i] != 101 {
                        guard let ik = readString(&i, end) else { break }
                        if ik == "name" { name = readString(&i, end) }
                        else if ik == "length" { totalSize += readInt(&i, end) ?? 0 }
                        else if ik == "files" {
                            let fStart = i
                            skipValue(&i, end)
                            var j = fStart
                            if j < end && bytes[j] == 108 {
                                j += 1
                                while j < end && bytes[j] != 101 {
                                    if j < end && bytes[j] == 100 {
                                        j += 1
                                        while j < end && bytes[j] != 101 {
                                            guard let fk = readString(&j, end) else { break }
                                            if fk == "length" { totalSize += readInt(&j, end) ?? 0 }
                                            else { skipValue(&j, end) }
                                        }
                                        if j < end { j += 1 }
                                    } else { skipValue(&j, end) }
                                }
                            }
                        } else { skipValue(&i, end) }
                    }
                    if i < end { i += 1 }
                } else { skipValue(&i, end) }
            } else { skipValue(&i, end) }
        }
        return (name, totalSize, tracker)
    }

    /// 导入本地 .torrent 种子文件：解析并保存到下载目录，供下载管理分享给外部下载器
    private func importTorrent(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            showMessage("无法读取种子文件", from: self); return
        }
        let info = parseTorrent(data)
        let base = info.name ?? url.deletingPathExtension().lastPathComponent
        let safe = DownloadManager.safeName(base) + ".torrent"
        let dest = DownloadManager.shared.dir.appendingPathComponent(safe)
        do {
            try data.write(to: dest, options: .atomic)
        } catch {
            showMessage("保存种子文件失败：\(error.localizedDescription)", from: self)
            return
        }
        var r = ParseResult()
        r.raw = dest.path
        r.kind = "torrent"
        r.localPath = dest.path
        r.title = base
        var lines = ["种子文件：\(safe)"]
        if info.size > 0 { lines.append("内容大小：\(ByteCountFormatter.string(fromByteCount: info.size, countStyle: .file))") }
        if let t = info.tracker, !t.isEmpty { lines.append("Tracker：\(t)") }
        r.detail = lines.joined(separator: "\n")
        parsed = r
        DownloadManager.shared.recordManual(kind: "torrent", filename: base, url: dest.path, localPath: dest.path)
        linkField.text = dest.path
        tableView.reloadData()
        showMessage("已解析种子：\(base)", from: self)
    }

    private func recordAndOffer(_ r: ParseResult) {
        DownloadManager.shared.recordManual(kind: r.kind ?? "external",
                                            filename: r.title, url: r.raw, localPath: r.localPath)
        UIPasteboard.general.string = r.raw
        parsed = r
        tableView.reloadData()

        let ac = UIAlertController(title: r.title,
                                   message: r.detail.isEmpty ? r.raw : "\(r.detail)\n\n链接已复制并记录到下载管理",
                                   preferredStyle: .actionSheet)
        ac.addAction(UIAlertAction(title: "复制\(r.kind == "torrent" ? "路径" : "链接")", style: .default) { _ in
            UIPasteboard.general.string = r.raw
            showMessage("已复制", from: self)
        })
        if r.kind == "torrent", !r.localPath.isEmpty {
            ac.addAction(UIAlertAction(title: "分享种子文件到下载器", style: .default) { _ in
                DownloadManager.share(fileURL: URL(fileURLWithPath: r.localPath), from: self)
            })
        } else {
            ac.addAction(UIAlertAction(title: "分享链接到其他应用", style: .default) { _ in
                let a = UIActivityViewController(activityItems: [r.raw], applicationActivities: nil)
                a.popoverPresentationController?.sourceView = self.view
                a.popoverPresentationController?.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
                self.present(a, animated: true)
            })
            ac.addAction(UIAlertAction(title: "尝试唤起外部下载器", style: .default) { _ in
                guard let u = URL(string: r.raw), self.externalOpen(u) else {
                    showMessage("本机未安装支持该协议的应用，已复制并保存到下载管理", from: self)
                    return
                }
            })
        }
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        ac.popoverPresentationController?.sourceView = view
        ac.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: 200, width: 1, height: 1)
        present(ac, animated: true)
    }

    private func startHTTP(_ url: URL, name: String?) {
        if let tab = browserTab {
            tab.startDownload(url: url, name: name)
        } else {
            DownloadManager.shared.download(url: url, suggestedName: name)
        }
        UIPasteboard.general.string = url.absoluteString
        showMessage("已开始内部下载，可在「下载管理」查看进度", from: self)
    }

    private func submit() {
        let raw = rawLink
        guard !raw.isEmpty else { showMessage("请先输入或粘贴下载链接", from: self); return }
        let lower = raw.lowercased()

        if lower.hasPrefix("magnet:") {
            recordAndOffer(parseMagnet(raw))
            return
        }
        if lower.hasPrefix("ed2k://") {
            recordAndOffer(parseED2K(raw))
            return
        }
        if lower.hasPrefix("thunder://") {
            guard let real = unwrapThunder(raw), let u = URL(string: real),
                  ["http", "https"].contains(u.scheme?.lowercased() ?? "") else {
                recordAndOffer(ParseResult(title: "迅雷链接", detail: "无法解出 http(s) 直链", raw: raw, kind: "thunder"))
                return
            }
            parsed = ParseResult(title: "已解出迅雷直链", detail: real, raw: real)
            tableView.reloadData()
            startHTTP(u, name: nil)
            showMessage("已从迅雷链接解析出直链并开始下载", from: self)
            return
        }
        if let u = URL(string: raw), ["http", "https"].contains(u.scheme?.lowercased() ?? "") {
            if kind == .thunder {
                guard let t = thunderLink(from: u.absoluteString) else { return }
                UIPasteboard.general.string = t
                let ac = UIAlertController(title: "已生成迅雷链接", message: t, preferredStyle: .actionSheet)
                ac.addAction(UIAlertAction(title: "复制迅雷链接", style: .default) { _ in
                    UIPasteboard.general.string = t
                    showMessage("迅雷链接已复制", from: self)
                })
                ac.addAction(UIAlertAction(title: "尝试唤起迅雷", style: .default) { _ in
                    guard let tu = URL(string: t), self.externalOpen(tu) else {
                        showMessage("本机未安装迅雷，链接已复制", from: self); return
                    }
                })
                ac.addAction(UIAlertAction(title: "改用本 App 直接下载", style: .default) { _ in
                    self.startHTTP(u, name: nil)
                })
                ac.addAction(UIAlertAction(title: "取消", style: .cancel))
                ac.popoverPresentationController?.sourceView = view
                ac.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: 200, width: 1, height: 1)
                present(ac, animated: true)
                return
            }
            if u.pathExtension.lowercased() == "torrent" {
                parsed = ParseResult(title: u.lastPathComponent,
                                     detail: "点击开始后将下载 .torrent 种子文件，完成后可在下载管理里分享给下载器", raw: raw)
                tableView.reloadData()
                startHTTP(u, name: u.lastPathComponent)
                return
            }
            parsed = ParseResult(title: "直链", detail: u.lastPathComponent, raw: raw)
            tableView.reloadData()
            startHTTP(u, name: nil)
            return
        }
        showMessage("链接格式无法识别，请检查后重试", from: self)
    }

    @objc private func openTorrentPicker() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType(filenameExtension: "torrent") ?? .item], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let u = urls.first else { return }
        importTorrent(u)
    }

    // MARK: - 表格

    private enum Section: Int, CaseIterable {
        case kind = 0, link = 1, info = 2, action = 3, more = 4
    }

    override func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .kind: return Kind.allCases.count
        case .link, .action: return 1
        case .info: return parsed == nil ? 0 : 1
        case .more: return 3
        default: return 0
        }
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .kind: return "下载类型"
        case .link: return "下载链接或种子路径"
        case .info: return parsed == nil ? nil : "解析结果"
        case .action: return "操作"
        case .more: return "更多"
        default: return nil
        }
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard Section(rawValue: section) == .more else { return nil }
        return "直链、迅雷解出的直链与 .torrent 种子文件由本 App 直接下载；磁力与电驴属于 P2P 协议，App 会解析名称/哈希/大小、保存到下载管理，并协助复制、分享或唤起已安装的外部下载器。"
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch Section(rawValue: indexPath.section) {
        case .kind:
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            let k = Kind.allCases[indexPath.row]
            cell.textLabel?.text = k.rawValue
            cell.accessoryType = kind == k ? .checkmark : .none
            return cell
        case .link:
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            cell.selectionStyle = .none
            cell.contentView.addSubview(linkField)
            linkField.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                linkField.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16),
                linkField.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
                linkField.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
                linkField.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor)
            ])
            return cell
        case .info:
            let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
            cell.selectionStyle = .none
            cell.textLabel?.text = parsed?.title
            cell.textLabel?.font = .systemFont(ofSize: 15, weight: .medium)
            cell.textLabel?.numberOfLines = 1
            cell.detailTextLabel?.text = parsed?.detail
            cell.detailTextLabel?.numberOfLines = 0
            cell.detailTextLabel?.font = .systemFont(ofSize: 12)
            cell.detailTextLabel?.textColor = .secondaryLabel
            return cell
        case .action:
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            cell.textLabel?.text = "开始处理链接"
            cell.textLabel?.textColor = .systemBlue
            cell.textLabel?.font = .systemFont(ofSize: 15, weight: .medium)
            cell.textLabel?.textAlignment = .center
            return cell
        case .more:
            let titles = ["从「文件」导入 .torrent 种子", "仅复制当前输入内容", "分享当前链接"]
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            cell.textLabel?.text = titles[indexPath.row]
            cell.textLabel?.font = .systemFont(ofSize: 14)
            return cell
        default:
            return UITableViewCell()
        }
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch Section(rawValue: indexPath.section) {
        case .kind:
            kind = Kind.allCases[indexPath.row]
            tableView.reloadSections(IndexSet(integer: 0), with: .none)
        case .action:
            submit()
        case .more:
            if indexPath.row == 0 {
                openTorrentPicker()
            } else if !rawLink.isEmpty {
                UIPasteboard.general.string = rawLink
                if indexPath.row == 1 {
                    showMessage("已复制", from: self)
                } else {
                    let ac = UIActivityViewController(activityItems: [rawLink], applicationActivities: nil)
                    ac.popoverPresentationController?.sourceView = view
                    ac.popoverPresentationController?.sourceRect = tableView.rectForRow(at: indexPath)
                    present(ac, animated: true)
                }
            } else {
                showMessage("请先输入链接", from: self)
            }
        default: break
        }
    }
}
