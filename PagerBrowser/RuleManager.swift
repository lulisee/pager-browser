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

    func add(selector: String, host: String) {
        let key = host.isEmpty ? Self.globalKey : host
        var list = rules[key] ?? []
        if !list.contains(selector) {
            list.append(selector)
            rules[key] = list
            save()
            AppSettings.shared.addLog("屏蔽 \(key): \(selector)", source: "Blocker")
        }
    }

    func remove(host: String, selector: String) {
        guard var list = rules[host] else { return }
        list.removeAll { $0 == selector }
        if list.isEmpty { rules.removeValue(forKey: host) } else { rules[host] = list }
        save()
    }

    func removeHost(_ host: String) {
        rules.removeValue(forKey: host)
        save()
        NotificationCenter.default.post(name: .pagerRulesChanged, object: nil)
    }

    func selectors(forHost host: String) -> [String] {
        var out = rules[Self.globalKey] ?? []
        if !host.isEmpty { out += rules[host] ?? [] }
        return out
    }

    func exportJSON() -> String {
        guard let data = try? JSONEncoder().encode(rules) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    func importJSON(_ text: String) -> Bool {
        guard let data = text.data(using: .utf8),
              let dict = try? JSONDecoder().decode([String: [String]].self, from: data) else { return false }
        for (k, v) in dict { rules[k] = Array(Set((rules[k] ?? []) + v)) }
        save()
        return true
    }
}
