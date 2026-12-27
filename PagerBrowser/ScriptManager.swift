import Foundation

final class ScriptManager {
    static let shared = ScriptManager()

    private let fm = FileManager.default
    private var scripts: [UserScript] = []
    private let indexURL: URL
    private let scriptsDir: URL

    init() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        scriptsDir = docs.appendingPathComponent("Scripts", isDirectory: true)
        indexURL = scriptsDir.appendingPathComponent("index.json")
        try? fm.createDirectory(at: scriptsDir, withIntermediateDirectories: true)
        load()
    }

    var all: [UserScript] { scripts }
    var enabled: [UserScript] { scripts.filter { $0.enabled } }

    func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([UserScript].self, from: data) else {
            scripts = []
            return
        }
        scripts = list
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(scripts) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    @discardableResult
    func add(code: String, origin: String, sourceURL: String? = nil) -> Result<UserScript, PagerError> {
        guard code.contains("==UserScript==") else {
            return .failure(PagerError("文件缺少 ==UserScript== 头部，不是有效的油猴脚本"))
        }
        let meta = ScriptParse.metadata(from: code)
        let script = UserScript(
            id: UUID().uuidString,
            name: meta.name,
            version: meta.version,
            description: meta.description,
            matches: meta.matches,
            excludes: meta.excludes,
            runAt: meta.runAt,
            grants: meta.grants,
            source: code,
            origin: origin,
            sourceURL: origin == "url" ? sourceURL : nil,
            enabled: false, // 新导入默认关闭，确认源码后再启用
            updatedAt: Date()
        )
        scripts.insert(script, at: 0)
        save()
        AppSettings.shared.addLog("导入脚本：\(script.name) (\(origin))", source: "ScriptManager")
        return .success(script)
    }

    func addLocalFile(_ url: URL) -> Result<UserScript, PagerError> {
        // 文件可能来自其他 App / 文件 App（LSSupportsOpeningDocumentsInPlace），需要安全作用域
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        let size = values?.fileSize ?? 0
        if size >= 5 * 1024 * 1024 {
            return .failure(PagerError("无法读取文件（为空、过大或没有访问权限）"))
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty, data.count < 5 * 1024 * 1024 else {
            return .failure(PagerError("无法读取文件（为空、过大或没有访问权限）"))
        }
        let code = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        return add(code: code, origin: "local", sourceURL: url.absoluteString)
    }

    /// 仅下载并返回脚本文本，不落盘（用于检查更新）
    private func fetchRemote(_ urlString: String, completion: @escaping (Result<String, PagerError>) -> Void) {
        func fail(_ msg: String) { DispatchQueue.main.async { completion(.failure(PagerError(msg))) } }
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespaces)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            fail("请输入有效的 http/https 直链")
            return
        }
        URLSession.shared.dataTask(with: url) { data, response, error in
            if let error = error { fail("下载失败：\(error.localizedDescription)"); return }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                fail("服务器返回异常状态：\((response as? HTTPURLResponse)?.statusCode ?? 0)")
                return
            }
            guard let data = data, !data.isEmpty, data.count < 5 * 1024 * 1024 else {
                fail("脚本为空或超过 5MB")
                return
            }
            let code = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            DispatchQueue.main.async { completion(.success(code)) }
        }.resume()
    }

    func addFromURL(_ urlString: String, completion: @escaping (Result<UserScript, PagerError>) -> Void) {
        fetchRemote(urlString) { result in
            switch result {
            case .failure(let err):
                completion(.failure(err))
            case .success(let code):
                completion(self.add(code: code, origin: "url", sourceURL: urlString))
            }
        }
    }

    func update(_ script: UserScript, code: String? = nil) {
        guard let idx = scripts.firstIndex(where: { $0.id == script.id }) else { return }
        // 以当前存储项为基准，避免用过期副本覆盖掉期间用户刚切换的启用状态
        let current = scripts[idx]
        let source = code ?? current.source
        let meta = ScriptParse.metadata(from: source)
        var item = current
        item.source = source
        item.name = meta.name
        item.version = meta.version
        item.description = meta.description
        item.matches = meta.matches
        item.excludes = meta.excludes
        item.runAt = meta.runAt
        item.grants = meta.grants
        item.updatedAt = Date()
        scripts[idx] = item
        save()
    }

    func setEnabled(_ id: String, enabled: Bool) {
        guard let idx = scripts.firstIndex(where: { $0.id == id }) else { return }
        scripts[idx].enabled = enabled
        save()
    }

    func delete(_ id: String) {
        scripts.removeAll { $0.id == id }
        save()
    }

    /// 检查网络脚本是否有新版本（仅比对 @version 字符串）
    func checkUpdates(completion: @escaping (Int) -> Void) {
        let remote = scripts.filter { $0.enabled && $0.origin == "url" && $0.sourceURL != nil }
        let group = DispatchGroup()
        var updated = 0
        let lock = NSLock()
        for script in remote {
            guard let urlStr = script.sourceURL else { continue }
            group.enter()
            fetchRemote(urlStr) { [weak self] result in
                switch result {
                case .success(let code):
                    let fresh = ScriptParse.metadata(from: code)
                    if fresh.version != script.version {
                        self?.update(script, code: code)
                        lock.lock(); updated += 1; lock.unlock()
                    }
                case .failure(let err):
                    AppSettings.shared.addLog("检查更新失败：\(script.name) - \(err.message)", source: "ScriptManager")
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { completion(updated) }
    }

    func scripts(forURL url: String) -> [UserScript] {
        enabled.filter { ScriptParse.matches(url: url, include: $0.matches, exclude: $0.excludes) }
    }

}

extension Notification.Name {
    static let pagerScriptsChanged = Notification.Name("pagerScriptsChanged")
    static let pagerRulesChanged = Notification.Name("pagerRulesChanged")
    static let pagerSettingsChanged = Notification.Name("pagerSettingsChanged")
    static let pagerDownloadFinished = Notification.Name("pagerDownloadFinished")
}
