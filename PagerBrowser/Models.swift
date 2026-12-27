import Foundation

struct PagerError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

struct Bookmark: Codable, Equatable {
    let title: String
    let url: String
    let date: Date
}

struct HistoryItem: Codable, Equatable {
    let title: String
    let url: String
    let date: Date
}

struct LogEntry: Codable, Equatable {
    let date: Date
    let message: String
    let source: String
}

struct DownloadRecord: Codable, Equatable {
    let filename: String
    let url: String
    let mime: String
    let size: Int64
    let date: Date
    let localPath: String
}

struct UserScript: Codable, Equatable {
    var id: String
    var name: String
    var version: String
    var description: String
    var matches: [String]
    var excludes: [String]
    var runAt: String
    var grants: [String]
    var source: String          // 完整 .user.js 代码
    var origin: String          // "local" / "paste" / "url"
    var sourceURL: String?      // 网络来源直链，用于检查更新
    var enabled: Bool
    var updatedAt: Date
}

enum ScriptParse {
    static func metadata(from code: String) -> (name: String, version: String, description: String,
                                                 matches: [String], excludes: [String],
                                                 runAt: String, grants: [String]) {
        var name = "未命名脚本"
        var version = "1.0"
        var description = ""
        var matches: [String] = []
        var excludes: [String] = []
        var runAt = "document-end"
        var grants: [String] = []
        var inHeader = false

        // 去掉 UTF-8 BOM，并兼容 Windows 常见的 CRLF 换行（否则 @match 等值会带上 \r 导致匹配失效）
        let normalized = code.replacingOccurrences(of: "\u{FEFF}", with: "")
        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            // 油猴元数据行以 // 注释开头，需先剥掉注释符再判断
            if line.hasPrefix("//") {
                line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if line.hasPrefix("==UserScript==") { inHeader = true; continue }
            if line.hasPrefix("==/UserScript==") { break }
            guard inHeader, line.hasPrefix("@") else { continue }
            // 兼容用空格或 Tab 分隔的元数据行
            let parts = line.dropFirst().split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard let key = parts.first.map(String.init) else { continue }
            let value = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
            switch key {
            case "name": if !value.isEmpty { name = value }
            case "version": if !value.isEmpty { version = value }
            case "description": description = value
            case "match", "include": if !value.isEmpty { matches.append(value) }
            case "exclude": if !value.isEmpty { excludes.append(value) }
            case "run-at": if !value.isEmpty { runAt = value }
            case "grant": if !value.isEmpty { grants.append(value) }
            default: break
            }
        }
        if matches.isEmpty { matches = ["*://*/*"] }
        return (name, version, description, matches, excludes, runAt, grants)
    }

    /// 将 @match / @include 的 glob 模式转为正则；@match 按 Chrome 语义要求协议与路径
    static func matchPattern(_ pattern: String) -> String? {
        var p = pattern.trimmingCharacters(in: .whitespaces)
        if p.hasPrefix("@match ") { p = String(p.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
        if p.hasPrefix("@include ") { p = String(p.dropFirst(9)).trimmingCharacters(in: .whitespaces) }
        if p.isEmpty { return nil }
        // 油猴 @include 允许直接写正则 /.../
        if p.hasPrefix("/"), p.hasSuffix("/"), p.count > 2 {
            return String(p.dropFirst().dropLast())
        }

        let scheme: String
        let rest: String
        if p.hasPrefix("*://") {
            scheme = "(https?|file)"
            rest = String(p.dropFirst(4))
        } else if p.hasPrefix("http://") {
            scheme = "http"
            rest = String(p.dropFirst(7))
        } else if p.hasPrefix("https://") {
            scheme = "https"
            rest = String(p.dropFirst(8))
        } else if p.hasPrefix("*") {
            scheme = ".*"
            rest = p
        } else {
            scheme = "https?"
            rest = p
        }

        let slashIdx = rest.firstIndex(of: "/")
        let hostPart = slashIdx.map { String(rest[..<$0]) } ?? rest
        let pathPart = slashIdx.map { String(rest[$0...]) } ?? "/*"

        var hostRegex = ""
        let chars = Array(hostPart)
        var i = 0
        // *.example.com 同时匹配 example.com 本身与任意子域名
        if hostPart.hasPrefix("*.") {
            hostRegex += "([^/]+\\.)?"
            i = 2
        }
        while i < chars.count {
            let ch = chars[i]
            switch ch {
            case "*": hostRegex += "[^/]*"
            case ".": hostRegex += "\\."
            case "?": hostRegex += "[^/]"
            default: hostRegex += NSRegularExpression.escapedPattern(for: String(ch))
            }
            i += 1
        }
        var pathRegex = ""
        for ch in pathPart {
            switch ch {
            case "*": pathRegex += ".*"
            case "?": pathRegex += "."
            default: pathRegex += NSRegularExpression.escapedPattern(for: String(ch))
            }
        }
        return "^" + scheme + "://" + hostRegex + pathRegex + "$"
    }

    static func matches(url: String, include: [String], exclude: [String]) -> Bool {
        let nsURL = url as NSString
        let fullRange = NSRange(location: 0, length: nsURL.length)
        func hit(_ pattern: String) -> Bool {
            // 用户写的 /.../ 正则或异常 glob 可能是非法正则，必须用 try? 兜底，否则 NSString 正则会抛异常闪退
            guard let rx = matchPattern(pattern),
                  let re = try? NSRegularExpression(pattern: rx, options: [.caseInsensitive]) else { return false }
            return re.firstMatch(in: url, options: [], range: fullRange) != nil
        }
        for pattern in exclude where hit(pattern) { return false }
        return include.contains(where: hit)
    }
}
