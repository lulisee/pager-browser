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

enum DownloadStatus: String, Codable, CaseIterable {
    case waiting, downloading, paused, completed, failed, canceled

    var title: String {
        switch self {
        case .waiting: return "等待中"
        case .downloading: return "下载中"
        case .paused: return "已暂停"
        case .completed: return "已完成"
        case .failed: return "失败"
        case .canceled: return "已取消"
        }
    }

    var isActive: Bool { self == .waiting || self == .downloading || self == .paused }
}

struct DownloadRecord: Codable, Equatable {
    var id: String
    var filename: String
    let url: String
    let mime: String
    var size: Int64
    let date: Date
    var localPath: String
    var kind: String? = nil   // 手动任务：magnet / ed2k / thunder / torrent；nil 表示普通下载
    var status: DownloadStatus = .completed
    var downloadedBytes: Int64 = 0
    var progress: Double = 0
    var errorMessage: String? = nil
    var resumeData: Data? = nil
    var userAgent: String? = nil
    var referer: String? = nil
    var cookieHeader: String? = nil

    init(id: String = UUID().uuidString,
         filename: String,
         url: String,
         mime: String,
         size: Int64,
         date: Date,
         localPath: String,
         kind: String? = nil,
         status: DownloadStatus = .completed,
         downloadedBytes: Int64 = 0,
         progress: Double = 0,
         errorMessage: String? = nil,
         resumeData: Data? = nil,
         userAgent: String? = nil,
         referer: String? = nil,
         cookieHeader: String? = nil) {
        self.id = id
        self.filename = filename
        self.url = url
        self.mime = mime
        self.size = size
        self.date = date
        self.localPath = localPath
        self.kind = kind
        self.status = status
        self.downloadedBytes = downloadedBytes
        self.progress = progress
        self.errorMessage = errorMessage
        self.resumeData = resumeData
        self.userAgent = userAgent
        self.referer = referer
        self.cookieHeader = cookieHeader
    }

    private enum CodingKeys: String, CodingKey {
        case id, filename, url, mime, size, date, localPath, kind, status,
             downloadedBytes, progress, errorMessage, resumeData, userAgent, referer, cookieHeader
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        filename = try c.decode(String.self, forKey: .filename)
        url = try c.decode(String.self, forKey: .url)
        mime = try c.decodeIfPresent(String.self, forKey: .mime) ?? ""
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        date = try c.decodeIfPresent(Date.self, forKey: .date) ?? Date()
        localPath = try c.decodeIfPresent(String.self, forKey: .localPath) ?? ""
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        status = try c.decodeIfPresent(DownloadStatus.self, forKey: .status) ?? .completed
        downloadedBytes = try c.decodeIfPresent(Int64.self, forKey: .downloadedBytes) ?? 0
        progress = try c.decodeIfPresent(Double.self, forKey: .progress) ?? (status == .completed ? 1 : 0)
        errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
        resumeData = try c.decodeIfPresent(Data.self, forKey: .resumeData)
        userAgent = try c.decodeIfPresent(String.self, forKey: .userAgent)
        referer = try c.decodeIfPresent(String.self, forKey: .referer)
        cookieHeader = try c.decodeIfPresent(String.self, forKey: .cookieHeader)
    }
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

/// 下载与嗅探共用的文件分类
enum FileCategory: String, CaseIterable {
    case document, archive, media, image, installer, other

    var title: String {
        switch self {
        case .document: return "文档"
        case .archive: return "压缩包"
        case .media: return "音视频"
        case .image: return "图片"
        case .installer: return "安装包 / 程序"
        case .other: return "其他文件"
        }
    }

    private static let documentExts: Set<String> = [
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "csv",
        "rtf", "epub", "mobi", "azw3", "md", "wps", "ofd"
    ]
    private static let archiveExts: Set<String> = [
        "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "tgz", "iso"
    ]
    private static let mediaExts: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "flv", "wmv", "ts",
        "mp3", "m4a", "flac", "wav", "aac", "ogg", "m3u8"
    ]
    private static let imageExts: Set<String> = [
        "jpg", "jpeg", "png", "gif", "webp", "bmp", "heic", "heif", "tif", "tiff", "svg"
    ]
    private static let installerExts: Set<String> = [
        "apk", "ipa", "exe", "dmg", "msi", "pkg", "deb", "rpm", "bin"
    ]

    /// 优先按扩展名判断，其次按 MIME 兜底
    static func of(name: String, mime: String = "") -> FileCategory {
        let ext = (name as NSString).pathExtension.lowercased()
        if documentExts.contains(ext) { return .document }
        if archiveExts.contains(ext) { return .archive }
        if mediaExts.contains(ext) { return .media }
        if imageExts.contains(ext) { return .image }
        if installerExts.contains(ext) { return .installer }
        let lower = mime.lowercased()
        if !lower.isEmpty {
            if lower.hasPrefix("image/") { return .image }
            if lower.hasPrefix("video/") || lower.hasPrefix("audio/") { return .media }
            if lower.hasPrefix("text/") || lower.contains("pdf") || lower.contains("msword") ||
                lower.contains("officedocument") || lower.contains("ms-excel") ||
                lower.contains("ms-powerpoint") || lower.contains("epub") { return .document }
            if lower.contains("zip") || lower.contains("rar") || lower.contains("7z") ||
                lower.contains("tar") || lower.contains("gzip") { return .archive }
            if lower.contains("android.package") || lower.contains("x-msdownload") ||
                lower.contains("x-apple-diskimage") || lower.contains("x-msi") { return .installer }
        }
        return .other
    }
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
