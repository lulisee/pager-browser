import Foundation

/// 点选屏蔽规则：按域名分组，__global__ 表示全局规则
final class RuleManager {
    static let shared = RuleManager()

    static let globalKey = "__global__"
    private let fm = FileManager.default
    private let fileURL: URL
    private var rules: [String: [String]] = [:]

    init() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = docs.appendingPathComponent("block-rules.json")
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let dict = try? JSONDecoder().decode([String: [String]].self, from: data) else { return }
        rules = dict
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    var all: [String: [String]] { rules }
    var totalCount: Int { rules.values.reduce(0) { $0 + $1.count } }

    private func normalizeHost(_ host: String) -> String {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return h.isEmpty ? Self.globalKey : h
    }

    func add(selector: String, host: String) {
        let key = normalizeHost(host)
        var list = rules[key] ?? []
        if !list.contains(selector) {
            list.append(selector)
            rules[key] = list
            save()
            AppSettings.shared.addLog("屏蔽 \(key): \(selector)", source: "Blocker")
        }
    }

    func remove(host: String, selector: String) {
        let key = normalizeHost(host)
        guard var list = rules[key] else { return }
        list.removeAll { $0 == selector }
        if list.isEmpty { rules.removeValue(forKey: key) } else { rules[key] = list }
        save()
    }

    func removeHost(_ host: String) {
        rules.removeValue(forKey: normalizeHost(host))
        save()
        NotificationCenter.default.post(name: .pagerRulesChanged, object: nil)
    }

    func selectors(forHost host: String) -> [String] {
        let key = normalizeHost(host)
        var out = rules[Self.globalKey] ?? []
        if key != Self.globalKey {
            out += rules[key] ?? []
            // 同时兼容父域规则：在 www.example.com 上点的规则，对 example.com / m.example.com 也生效
            var parts = key.split(separator: ".")
            while parts.count > 2 {
                parts.removeFirst()
                let parent = parts.joined(separator: ".")
                if let list = rules[parent] { out += list }
            }
        }
        return out
    }

    func exportJSON() -> String {
        guard let data = try? JSONEncoder().encode(rules) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    func importJSON(_ text: String) -> Bool {
        guard let data = text.data(using: .utf8),
              let dict = try? JSONDecoder().decode([String: [String]].self, from: data) else { return false }
        for (rawKey, values) in dict {
            let key = normalizeHost(rawKey)
            var list = rules[key] ?? []
            for v in values where !v.isEmpty && !list.contains(v) { list.append(v) }
            rules[key] = list
        }
        save()
        return true
    }
}
