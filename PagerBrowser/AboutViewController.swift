import Foundation
import UIKit

/// 关于说明：简单描述浏览器并标注当前版本号
final class AboutViewController: UITableViewController {

    private let version = AppSettings.versionString
    private let build = AppSettings.buildString

    override init(style: UITableView.Style) { super.init(style: .insetGrouped) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "关于"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
    }

    @objc private func close() { dismiss(animated: true) }

    private var rows: [(String, String)] {
        [
            ("名称", "Pager Browser"),
            ("版本", "\(version)（构建 \(build)）"),
            ("目标系统", "iOS 15.2 / arm64 · TrollStore 安装"),
            ("定位", "为旧 iOS 定制的 Bing 专用浏览器壳，公开 API 实现，不越狱、不依赖开发者账号。"),
            ("主要功能", "Bing 手机版/电脑版切换与翻页、点选屏蔽广告、国内外广告平台拦截、知乎/CSDN 弹窗屏蔽、油猴脚本、Cookie/Token 提取、文件嗅探与多协议下载、整页截屏、独立视频播放器、自定义 UA 与图标。"),
            ("数据说明", "书签、历史、规则、脚本、下载与嗅探记录均保存在本机沙盒内，无云端同步。"),
            ("源码仓库", "github.com/lulisee/pager-browser")
        ]
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 2 : rows.count - 2
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "版本信息" : "关于 Pager Browser"
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let item = rows[indexPath.section == 0 ? indexPath.row : indexPath.row + 2]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.text = item.0
        cell.textLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        cell.detailTextLabel?.text = item.1
        cell.detailTextLabel?.numberOfLines = 0
        cell.detailTextLabel?.font = .systemFont(ofSize: 13)
        cell.detailTextLabel?.textColor = .secondaryLabel
        cell.selectionStyle = .none
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 && indexPath.row == 1 {
            UIPasteboard.general.string = "Pager Browser \(version) (build \(build))"
            showMessage("版本信息已复制", from: self)
        }
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 1 ? "版本每次更新都会同步递增；可在设置中自定义图标背景色与内部符号。" : nil
    }
}
