import Foundation
import UIKit

/// 软件图标定制：背景色（4）× 内部符号（3）共 12 套，可预览、导出 PNG 或写入 App 图标文件。
/// 说明：TrollStore 假签名环境下 iOS 的 setAlternateIconName 会因 LaunchServices 权限被拒（OSStatus -54），
/// 因此这里提供不依赖该 API 的两条路径：写入自身 bundle 图标 + TrollStore 重建图标缓存，或导出 PNG 配合 SuperIcons。
final class IconSettingsViewController: UITableViewController {

    private let previewView = UIImageView()
    private let previewLabel = UILabel()

    override init(style: UITableView.Style) { super.init(style: style) }
    required init?(coder: NSCoder) { fatalError() }

    private var backupURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pager_icon_info_backup.plist")
    }
    private var currentIconName: String {
        "icon_\(AppSettings.shared.iconBgColor)_\(AppSettings.shared.iconSymbol)"
    }
    private var currentIconTitle: String {
        let bg = AppSettings.iconBgColors.first { $0.key == AppSettings.shared.iconBgColor }?.title ?? "Edge 蓝绿"
        let sym = AppSettings.iconSymbols.first { $0.key == AppSettings.shared.iconSymbol }?.title ?? "Edge 涡旋"
        return "\(bg) + \(sym)"
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "软件图标"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
        buildHeader()
        refreshPreview()
    }

    @objc private func close() { dismiss(animated: true) }

    private func buildHeader() {
        let header = UIView(frame: CGRect(x: 0, y: 0, width: max(view.bounds.width, UIScreen.main.bounds.width), height: 156))
        header.autoresizingMask = [.flexibleWidth]
        previewView.contentMode = .scaleAspectFit
        previewView.layer.cornerRadius = 22
        previewView.layer.masksToBounds = true
        previewView.layer.shadowColor = UIColor.black.cgColor
        previewView.layer.shadowOpacity = 0.12
        previewView.layer.shadowRadius = 8
        previewView.translatesAutoresizingMaskIntoConstraints = false
        previewLabel.font = .systemFont(ofSize: 14, weight: .medium)
        previewLabel.textColor = .secondaryLabel
        previewLabel.textAlignment = .center
        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(previewView)
        header.addSubview(previewLabel)
        NSLayoutConstraint.activate([
            previewView.topAnchor.constraint(equalTo: header.topAnchor, constant: 16),
            previewView.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            previewView.widthAnchor.constraint(equalToConstant: 96),
            previewView.heightAnchor.constraint(equalToConstant: 96),
            previewLabel.topAnchor.constraint(equalTo: previewView.bottomAnchor, constant: 10),
            previewLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            previewLabel.trailingAnchor.constraint(equalTo: header.trailingAnchor)
        ])
        tableView.tableHeaderView = header
    }

    private func refreshPreview() {
        previewView.image = UIImage(named: currentIconName)
            ?? UIImage(contentsOfFile: Bundle.main.path(forResource: currentIconName, ofType: "png") ?? "")
        previewLabel.text = currentIconTitle
    }

    private func currentIconFileURL() -> URL? {
        Bundle.main.url(forResource: currentIconName, withExtension: "png")
    }

    /// 路径 1：若自身 bundle 可写，直接替换 AppIcon_AA.png 并改 Info.plist 主图标指向
    private func applyViaBundle() {
        let bundleURL = URL(fileURLWithPath: Bundle.main.bundlePath)
        guard FileManager.default.isWritableFile(atPath: bundleURL.path) else {
            showMessage("App 目录不可写，请使用「导出图标 PNG」配合 SuperIcons 更换", from: self)
            return
        }
        guard let png = currentIconFileURL() else {
            showMessage("找不到图标资源文件", from: self)
            return
        }
        do {
            let infoURL = bundleURL.appendingPathComponent("Info.plist")
            let iconDest = bundleURL.appendingPathComponent("AppIcon_AA.png")
            if !FileManager.default.fileExists(atPath: backupURL.path) {
                try Data(contentsOf: infoURL).write(to: backupURL, options: .atomic)
            }
            try Data(contentsOf: png).write(to: iconDest, options: .atomic)
            guard let plist = NSMutableDictionary(contentsOfFile: infoURL.path) else {
                throw NSError(domain: "Icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法解析 Info.plist"])
            }
            if var icons = plist["CFBundleIcons"] as? [String: Any],
               var primary = icons["CFBundlePrimaryIcon"] as? [String: Any] {
                primary["CFBundleIconFiles"] = ["AppIcon_AA"]
                primary.removeValue(forKey: "CFBundleIconName")
                icons["CFBundlePrimaryIcon"] = primary
                plist["CFBundleIcons"] = icons
            } else {
                plist["CFBundleIconFile"] = "AppIcon_AA"
            }
            guard plist.write(toFile: infoURL.path, atomically: true) else {
                throw NSError(domain: "Icon", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法写入 Info.plist"])
            }
            showMessage("图标已写入，请打开 TrollStore → Settings → Rebuild Icon Cache 后生效", from: self)
        } catch {
            showMessage("直接写入失败：\(error.localizedDescription)，请改用导出 PNG + SuperIcons", from: self)
        }
    }

    /// 路径 2：导出 1024×1024 PNG（可用于 SuperIcons / Filza 替换图标）
    private func exportPNG() {
        guard let url = currentIconFileURL() else {
            showMessage("找不到图标资源文件", from: self); return
        }
        let ac = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        ac.popoverPresentationController?.sourceView = view
        ac.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: 180, width: 1, height: 1)
        present(ac, animated: true)
    }

    private func restoreDefault() {
        let bundleURL = URL(fileURLWithPath: Bundle.main.bundlePath)
        try? FileManager.default.removeItem(at: bundleURL.appendingPathComponent("AppIcon_AA.png"))
        if let backup = try? Data(contentsOf: backupURL) {
            try? backup.write(to: bundleURL.appendingPathComponent("Info.plist"), options: .atomic)
            try? FileManager.default.removeItem(at: backupURL)
        }
        AppSettings.shared.iconBgColor = "edge"
        AppSettings.shared.iconSymbol = "swirl"
        tableView.reloadData()
        refreshPreview()
        showMessage("已恢复默认 Edge 图标配置，重建图标缓存后生效", from: self)
    }

    private enum Section: Int, CaseIterable { case bg = 0, symbol = 1, ops = 2 }

    override func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .bg: return AppSettings.iconBgColors.count
        case .symbol: return AppSettings.iconSymbols.count
        case .ops: return 3
        default: return 0
        }
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .bg: return "背景色"
        case .symbol: return "图标内部符号"
        case .ops: return "应用方式"
        default: return nil
        }
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard Section(rawValue: section) == .ops else { return nil }
        return "TrollStore 假签名环境下系统 API 更换图标会报 OSStatus -54（LaunchServices 权限被拒）。可先点「直接写入图标文件」，再到 TrollStore → Settings → Rebuild Icon Cache；若写入受限，则「导出图标 PNG」后用 TrollStore 安装的 SuperIcons 更换，同样重建图标缓存后生效。默认图标为「Edge 蓝绿 + Edge 涡旋」。"
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        let s = AppSettings.shared
        switch Section(rawValue: indexPath.section) {
        case .bg:
            let c = AppSettings.iconBgColors[indexPath.row]
            cell.textLabel?.text = c.title
            let dot = UIView(frame: CGRect(x: 0, y: 0, width: 22, height: 22))
            dot.layer.cornerRadius = 5
            dot.backgroundColor = UIColor(hex: c.hex)
            cell.accessoryView = dot
            cell.accessoryType = s.iconBgColor == c.key ? .checkmark : .none
        case .symbol:
            let sym = AppSettings.iconSymbols[indexPath.row]
            cell.textLabel?.text = sym.title
            cell.accessoryType = s.iconSymbol == sym.key ? .checkmark : .none
        case .ops:
            let titles = ["直接写入图标文件（推荐）", "导出当前图标 PNG（1024×1024）", "恢复默认 Edge 图标"]
            cell.textLabel?.text = titles[indexPath.row]
            cell.textLabel?.textColor = indexPath.row == 2 ? .systemRed : .systemBlue
            cell.textLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        default: break
        }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch Section(rawValue: indexPath.section) {
        case .bg:
            AppSettings.shared.iconBgColor = AppSettings.iconBgColors[indexPath.row].key
            tableView.reloadSections(IndexSet(integer: 0), with: .none)
            refreshPreview()
        case .symbol:
            AppSettings.shared.iconSymbol = AppSettings.iconSymbols[indexPath.row].key
            tableView.reloadSections(IndexSet(integer: 1), with: .none)
            refreshPreview()
        case .ops:
            if indexPath.row == 0 { applyViaBundle() }
            else if indexPath.row == 1 { exportPNG() }
            else { restoreDefault() }
        default: break
        }
    }
}

extension UIColor {
    convenience init(hex: String) {
        var raw = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if raw.count == 6, let value = Int(raw, radix: 16) {
            self.init(red: CGFloat((value >> 16) & 0xFF) / 255.0,
                      green: CGFloat((value >> 8) & 0xFF) / 255.0,
                      blue: CGFloat(value & 0xFF) / 255.0, alpha: 1)
        } else {
            self.init(red: 0.04, green: 0.42, blue: 0.80, alpha: 1)
        }
    }
}
