import Foundation

/// 文件嗅探记录：页面里出现的、指向常见文件类型的链接；持久化并按地址去重
final class SniffManager {
    static let shared = SniffManager()

    struct Entry: Codable, Equatable {
        let url: String
        let name: String
        let ext: String
        let pageTitle: String
        let pageURL: String
        let date: Date
    }

    private let lock = NSLock()
    private let fileURL: URL
    private var entries: [Entry] = []
    private let maxCount = 300

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = docs.appendingPathComponent("sniffed-files.json")
        if let data = try? Data(contentsOf: fileURL),
           let list = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = list
        }
    }

    var all: [Entry] {
        lock.lock(); defer { lock.unlock() }
        return entries
    }

    private func saveLocked() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    /// 追加嗅探结果：同地址只保留一条并置顶，最多保留 maxCount 条
    func add(items: [(url: String, name: String, ext: String)], pageURL: String, pageTitle: String) {
        guard !items.isEmpty else { return }
        lock.lock()
        let now = Date()
        for item in items.reversed() where !item.url.isEmpty {
            entries.removeAll { $0.url == item.url }
            let entry = Entry(url: item.url, name: item.name, ext: item.ext,
                              pageTitle: pageTitle, pageURL: pageURL, date: now)
            entries.insert(entry, at: 0)
        }
        if entries.count > maxCount { entries = Array(entries.prefix(maxCount)) }
        saveLocked()
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .pagerSniffUpdated, object: nil)
        }
    }

    func remove(url: String) {
        lock.lock()
        let before = entries.count
        entries.removeAll { $0.url == url }
        let changed = entries.count != before
        if changed { saveLocked() }
        lock.unlock()
        if changed {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .pagerSniffUpdated, object: nil)
            }
        }
    }

    func clear() {
        lock.lock()
        entries.removeAll()
        saveLocked()
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .pagerSniffUpdated, object: nil)
        }
    }
}
