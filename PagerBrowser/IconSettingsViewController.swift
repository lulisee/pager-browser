import Foundation
import UIKit

/// 软件图标定制：背景色与内部符号独立选择，通过 iOS 备用图标即时生效
final class IconSettingsViewController: UITableViewController {

    override init(style: UITableView.Style) { super.init(style: style) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "软件图标"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
    }

    @objc private func close() { dismiss(animated: true) }

    private func applyIcon() {
        guard UIApplication.shared.supportsAlternateIcons else {
            showMessage("当前系统不支持更换应用图标", from: self)
            return
        }
        let name = AppSettings.alternateIconName
        UIApplication.shared.setAlternateIconName(name) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                showMessage("更换图标失败：\(error.localizedDescription)", from: self)
            } else {
                showMessage("图标已更新，请返回主屏查看", from: self)
            }
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? AppSettings.iconBgColors.count : AppSettings.iconSymbols.count
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "背景色" : "图标内部符号"
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 1 ? "背景色与内部符号可独立组合选择（4 × 3 共 12 套），选择后系统会弹出确认并立即更换主屏图标。「Edge 蓝绿 + Edge 涡旋」为默认 Edge 风格图标。" : nil
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        let s = AppSettings.shared
        if indexPath.section == 0 {
            let c = AppSettings.iconBgColors[indexPath.row]
            cell.textLabel?.text = c.title
            let dot = UIView(frame: CGRect(x: 0, y: 0, width: 22, height: 22))
            dot.layer.cornerRadius = 5
            dot.backgroundColor = UIColor(hex: c.hex)
            cell.accessoryView = dot
            cell.accessoryType = s.iconBgColor == c.key ? .checkmark : .none
        } else {
            let sym = AppSettings.iconSymbols[indexPath.row]
            cell.textLabel?.text = sym.title
            cell.accessoryType = s.iconSymbol == sym.key ? .checkmark : .none
        }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 {
            AppSettings.shared.iconBgColor = AppSettings.iconBgColors[indexPath.row].key
        } else {
            AppSettings.shared.iconSymbol = AppSettings.iconSymbols[indexPath.row].key
        }
        tableView.reloadData()
        applyIcon()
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
