import Foundation
import UIKit
import UniformTypeIdentifiers

final class ScriptListViewController: UITableViewController, UIDocumentPickerDelegate {

    private var items: [UserScript] { ScriptManager.shared.all }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "脚本管理器"
        tableView.rowHeight = 76
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(barButtonSystemItem: .add, target: self, action: #selector(addMenu)),
            UIBarButtonItem(title: "更新", style: .plain, target: self, action: #selector(checkUpdates))
        ]
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
        NotificationCenter.default.addObserver(self, selector: #selector(reloadList),
                                               name: .pagerScriptsChanged, object: nil)
    }

    @objc private func close() { dismiss(animated: true) }
    @objc private func reloadList() {
        // 开关的 valueChanged 里会同步发通知，延迟到下一轮 runloop 再 reload，避免在控件事件中途重建 cell
        DispatchQueue.main.async { [weak self] in self?.tableView.reloadData() }
    }

    @objc private func addMenu() {
        let ac = UIAlertController(title: "添加油猴脚本", message: "新脚本默认关闭，请确认源码后启用",
                                   preferredStyle: .actionSheet)
        ac.addAction(UIAlertAction(title: "本地文件导入 (.user.js)", style: .default) { [weak self] _ in
            guard let self = self else { return }
            presentAfterDismiss(from: self) {
                let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.plainText, .sourceCode, .data],
                                                            asCopy: true)
                picker.delegate = self
                picker.allowsMultipleSelection = true
                self.present(picker, animated: true)
            }
        })
        ac.addAction(UIAlertAction(title: "网络直链添加 (GitHub Raw 等)", style: .default) { [weak self] _ in
            guard let self = self else { return }
            presentAfterDismiss(from: self) { self.promptURL() }
        })
        ac.addAction(UIAlertAction(title: "粘贴脚本源码", style: .default) { [weak self] _ in
            guard let self = self else { return }
            presentAfterDismiss(from: self) {
                let editor = ScriptEditorViewController(script: nil)
                self.navigationController?.pushViewController(editor, animated: true)
            }
        })
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        ac.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItems?.first
        present(ac, animated: true)
    }

    private func promptURL() {
        let ac = UIAlertController(title: "网络添加", message: "请输入 .user.js 直链，例如 GitHub Raw / Gist / jsDelivr",
                                   preferredStyle: .alert)
        ac.addTextField { $0.placeholder = "https://raw.githubusercontent.com/.../script.user.js"; $0.keyboardType = .URL }
        ac.addAction(UIAlertAction(title: "下载", style: .default) { [weak self] _ in
            guard let url = ac.textFields?.first?.text, !url.isEmpty else { return }
            self?.showLoading(true)
            ScriptManager.shared.addFromURL(url) { result in
                DispatchQueue.main.async {
                    self?.showLoading(false)
                    switch result {
                    case .success(let s):
                        self?.tableView.reloadData()
                        self?.alert("已导入「\(s.name)」v\(s.version)，默认关闭，点击确认源码后启用")
                    case .failure(let err): self?.alert(err.message)
                    }
                }
            }
        })
        ac.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(ac, animated: true)
    }

    private func showLoading(_ on: Bool) {
        if on {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            navigationItem.titleView = spinner
        } else { navigationItem.titleView = nil }
    }

    private func alert(_ message: String, attempt: Int = 0) {
        // 前一个弹窗（选择器 / 输入框 / actionSheet）还在收起时先等待，避免 present 失败
        if presentedViewController != nil, attempt < 5 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.alert(message, attempt: attempt + 1)
            }
            return
        }
        let ac = UIAlertController(title: "脚本管理器", message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "好", style: .default))
        present(ac, animated: true)
    }

    @objc private func checkUpdates() {
        showLoading(true)
        ScriptManager.shared.checkUpdates { [weak self] count in
            self?.showLoading(false)
            self?.tableView.reloadData()
            self?.alert(count > 0 ? "已更新 \(count) 个网络脚本" : "网络脚本均为最新版本")
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        var names: [String] = []
        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            switch ScriptManager.shared.addLocalFile(url) {
            case .success(let s): names.append(s.name)
            case .failure(let err): alert(err.message)
            }
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        tableView.reloadData()
        if !names.isEmpty {
            let msg = "已导入：\(names.joined(separator: "、"))（默认关闭）"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.alert(msg)
            }
        }
    }

    // MARK: - Table

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        items.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: "script")
        let s = items[indexPath.row]
        cell.textLabel?.text = "\(s.enabled ? "●" : "○") \(s.name)  v\(s.version)"
        cell.textLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        let origin = s.origin == "url" ? "网络" : (s.origin == "local" ? "本地" : "粘贴")
        cell.detailTextLabel?.text = "\(origin) · \(s.matches.prefix(2).joined(separator: ", ")) · \(s.description.prefix(40))"
        cell.detailTextLabel?.numberOfLines = 2
        cell.detailTextLabel?.font = .systemFont(ofSize: 12)
        let sw = UISwitch()
        sw.isOn = s.enabled
        sw.tag = indexPath.row
        sw.addTarget(self, action: #selector(toggleScript(_:)), for: .valueChanged)
        cell.accessoryView = sw
        return cell
    }

    @objc private func toggleScript(_ sender: UISwitch) {
        guard items.indices.contains(sender.tag) else { return }
        let s = items[sender.tag]
        ScriptManager.shared.setEnabled(s.id, enabled: sender.isOn)
        // 触发列表刷新 + 当前标签页重新加载以应用/停用脚本
        NotificationCenter.default.post(name: .pagerScriptsChanged, object: nil)
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let editor = ScriptEditorViewController(script: items[indexPath.row])
        navigationController?.pushViewController(editor, animated: true)
    }

    override func tableView(_ tableView: UITableView,
                            commit editingStyle: UITableViewCell.EditingStyle,
                            forRowAt indexPath: IndexPath) {
        if editingStyle == .delete {
            // 删除后统一通过通知刷新列表，避免 deleteRows 动画期间又被 reloadData 打断
            ScriptManager.shared.delete(items[indexPath.row].id)
            NotificationCenter.default.post(name: .pagerScriptsChanged, object: nil)
        }
    }
}

final class ScriptEditorViewController: UIViewController, UITextViewDelegate {

    private let script: UserScript?
    private let textView = UITextView()

    init(script: UserScript?) {
        self.script = script
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = script?.name ?? "新建脚本"
        view.backgroundColor = .systemBackground
        textView.font = UIFont(name: "Menlo", size: 13) ?? .systemFont(ofSize: 13, weight: .regular)
        textView.autocapitalizationType = .none
        textView.autocorrectionType = .no
        textView.text = script?.source ?? """
        // ==UserScript==
        // @name 我的脚本
        // @match *://*/*
        // @run-at document-end
        // ==/UserScript==
        (function(){ console.log('Pager Browser'); })();
        """
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            textView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .save,
                                                            target: self, action: #selector(save))
    }

    @objc private func save() {
        let code = textView.text ?? ""
        guard code.contains("==UserScript==") else {
            let ac = UIAlertController(title: "保存失败", message: "缺少 ==UserScript== 元数据头", preferredStyle: .alert)
            ac.addAction(UIAlertAction(title: "好", style: .default))
            present(ac, animated: true)
            return
        }
        if let s = script {
            ScriptManager.shared.update(s, code: code)
        } else {
            _ = ScriptManager.shared.add(code: code, origin: "paste")
        }
        NotificationCenter.default.post(name: .pagerScriptsChanged, object: nil)
        navigationController?.popViewController(animated: true)
    }
}
