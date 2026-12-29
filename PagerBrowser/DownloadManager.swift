import Foundation
import UIKit

final class DownloadManager {
    static let shared = DownloadManager()

    private let fm = FileManager.default
    private let lock = NSLock()
    let dir: URL
    private let indexURL: URL
    private var records: [DownloadRecord] = []

    private static let defaultUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 15_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.2 Mobile/15E148 Safari/604.1"

    init() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        indexURL = dir.appendingPathComponent("records.json")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        load()
    }

    var all: [DownloadRecord] {
        lock.lock(); defer { lock.unlock() }
        return records
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([DownloadRecord].self, from: data) else { return }
        lock.lock(); records = list; lock.unlock()
    }

    /// 必须在持锁状态下调用
    private func saveLocked() {
        let snapshot = records
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    /// 在任意线程记录一条下载并在主线程发出通知
    private func record(filename: String, url: String, mime: String, size: Int64, path: String, kind: String? = nil) {
        DispatchQueue.main.async {
            let rec = DownloadRecord(filename: filename, url: url, mime: mime,
                                     size: size, date: Date(), localPath: path, kind: kind)
            self.lock.lock()
            self.records.insert(rec, at: 0)
            if self.records.count > 200 { self.records = Array(self.records.prefix(200)) }
            self.saveLocked()
            self.lock.unlock()
            NotificationCenter.default.post(name: .pagerDownloadFinished, object: rec)
        }
    }

    /// 手动添加的非直链任务（磁力 / 电驴 / 迅雷链接），只保存条目，不落文件
    func recordManual(kind: String, filename: String, url: String, localPath: String = "") {
        record(filename: filename, url: url, mime: "", size: 0, path: localPath, kind: kind)
    }

    static func safeName(_ name: String) -> String { safeFilename(name) }

    func download(url: URL, suggestedName: String? = nil, mime: String = "",
                  cookieHeader: String? = nil, userAgent: String? = nil,
                  referer: String? = nil, completion: ((Result<URL, PagerError>) -> Void)? = nil) {
        var req = URLRequest(url: url)
        req.timeoutInterval = 60
        let ua = (userAgent?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? userAgent! : Self.defaultUA
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        if let referer = referer, !referer.isEmpty {
            req.setValue(referer, forHTTPHeaderField: "Referer")
        }
        if let cookieHeader = cookieHeader, !cookieHeader.isEmpty {
            req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        let task = URLSession.shared.downloadTask(with: req) { [weak self] tmpURL, response, error in
            let done: (Result<URL, PagerError>) -> Void = { result in
                DispatchQueue.main.async { completion?(result) }
            }
            guard let self = self else { return }
            if let error = error {
                AppSettings.shared.addLog("下载失败：\(error.localizedDescription)", source: "Download")
                done(.failure(PagerError(error.localizedDescription)))
                return
            }
            let http = response as? HTTPURLResponse
            if let code = http?.statusCode, !(200...299).contains(code) {
                if let tmpURL = tmpURL { try? self.fm.removeItem(at: tmpURL) }
                AppSettings.shared.addLog("下载失败：HTTP \(code)", source: "Download")
                done(.failure(PagerError("服务器返回 HTTP \(code)")))
                return
            }
            guard let tmpURL = tmpURL else {
                done(.failure(PagerError("下载内容为空")))
                return
            }
            // 前端 <a download> 给的名字可能没扩展名，服务器 Content-Disposition 里有时优先用服务器的
            let serverName = Self.serverFilename(from: response)
            let trimmedSuggested = suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawName: String
            if let sug = trimmedSuggested, !sug.isEmpty {
                if (sug as NSString).pathExtension.isEmpty, let srv = serverName {
                    rawName = srv
                } else {
                    rawName = sug
                }
            } else if let srv = serverName {
                rawName = srv
            } else {
                rawName = url.lastPathComponent.isEmpty ? "download.bin" : url.lastPathComponent
            }
            do {
                let safe = Self.safeFilename(rawName)
                // 同名文件不覆盖旧文件：在锁内挑选唯一文件名并完成移动，避免并发下载撞名
                self.lock.lock()
                let dest = Self.uniqueDestination(for: safe, in: self.dir, fm: self.fm)
                let moved: Error?
                do {
                    try self.fm.moveItem(at: tmpURL, to: dest)
                    moved = nil
                } catch {
                    moved = error
                }
                self.lock.unlock()
                if let error = moved { throw error }
                let attrs = try? self.fm.attributesOfItem(atPath: dest.path)
                let size = ((attrs?[.size] as? NSNumber)?.int64Value) ?? 0
                self.record(filename: dest.lastPathComponent, url: url.absoluteString,
                            mime: http?.mimeType ?? mime, size: size, path: dest.path)
                done(.success(dest))
            } catch {
                try? self.fm.removeItem(at: tmpURL)
                AppSettings.shared.addLog("保存失败：\(error.localizedDescription)", source: "Download")
                done(.failure(PagerError(error.localizedDescription)))
            }
        }
        task.resume()
    }

    func saveBlob(base64: String, name: String, mime: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            guard let data = Data(base64Encoded: base64), !data.isEmpty else {
                AppSettings.shared.addLog("Blob 数据无效，已忽略", source: "Download")
                return
            }
            let safe = Self.safeFilename(name)
            self.lock.lock()
            let dest = Self.uniqueDestination(for: safe, in: self.dir, fm: self.fm)
            var failed: Error?
            do {
                try data.write(to: dest, options: .atomic)
            } catch {
                failed = error
            }
            self.lock.unlock()
            if let error = failed {
                AppSettings.shared.addLog("保存 Blob 失败：\(error.localizedDescription)", source: "Download")
                return
            }
            self.record(filename: dest.lastPathComponent, url: "blob:", mime: mime,
                        size: Int64(data.count), path: dest.path)
        }
    }

    func delete(_ record: DownloadRecord) {
        lock.lock()
        if let idx = records.firstIndex(where: { $0.localPath == record.localPath }) {
            records.remove(at: idx)
        }
        let stillReferenced = records.contains { $0.localPath == record.localPath }
        if !stillReferenced && !record.localPath.isEmpty {
            try? fm.removeItem(atPath: record.localPath)
        }
        saveLocked()
        lock.unlock()
    }

    static func share(fileURL: URL, from: UIViewController) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        let vc = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = from.view
        vc.popoverPresentationController?.sourceRect = CGRect(x: from.view.bounds.midX,
                                                             y: from.view.bounds.midY, width: 1, height: 1)
        from.present(vc, animated: true)
    }

    /// 子框架嗅探：只认明确的附件 / 文档 / 压缩包 / 安装包；图片、音视频等内联资源不当作下载，避免误伤页面内容
    static func isSubframeDownload(mime: String, ext: String) -> Bool {
        let lower = mime.lowercased()
        if lower.isEmpty { return documentExtensions.contains(ext.lowercased()) }
        if lower.hasPrefix("text/") || lower.hasPrefix("application/xhtml") ||
            lower.hasPrefix("application/javascript") || lower.hasPrefix("application/json") ||
            lower.hasPrefix("application/xml") || lower.hasPrefix("image/") ||
            lower.hasPrefix("video/") || lower.hasPrefix("audio/") || lower.hasPrefix("font/") {
            return false
        }
        if lower.hasPrefix("application/pdf") || lower == "application/octet-stream" ||
            lower.hasPrefix("application/zip") || lower.hasPrefix("application/x-zip") ||
            lower.hasPrefix("application/x-rar") || lower.hasPrefix("application/x-7z") ||
            lower.hasPrefix("application/x-tar") || lower.hasPrefix("application/gzip") ||
            lower.hasPrefix("application/java-archive") ||
            lower.hasPrefix("application/vnd.android.package-archive") ||
            lower.hasPrefix("application/msword") ||
            lower.hasPrefix("application/vnd.openxmlformats") ||
            lower.hasPrefix("application/vnd.ms-") ||
            lower.hasPrefix("application/vnd.oasis") ||
            lower.hasPrefix("application/epub") {
            return true
        }
        return documentExtensions.contains(ext.lowercased())
    }

    private static let documentExtensions: Set<String> = [
        "pdf", "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "tgz", "iso",
        "docx", "doc", "xlsx", "xls", "pptx", "ppt", "txt", "csv", "rtf",
        "epub", "mobi", "azw3", "wps", "ofd",
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "flv", "wmv", "ts",
        "mp3", "m4a", "flac", "wav", "aac", "ogg", "m3u8",
        "apk", "ipa", "dmg", "exe", "bin", "msi", "pkg", "deb", "rpm"
    ]

    /// 主框架是否应直接当作文件下载（视频/音频/图片仍交给 WebView 内联展示）
    static func isMainFrameDownload(mime: String, ext: String) -> Bool {
        let lower = mime.lowercased()
        if lower.hasPrefix("image/") || lower.hasPrefix("video/") || lower.hasPrefix("audio/") {
            return false
        }
        if lower.hasPrefix("text/") || lower.hasPrefix("application/xhtml") { return false }
        if lower.isEmpty { return documentExtensions.contains(ext.lowercased()) }
        if lower.hasPrefix("application/pdf") || lower == "application/octet-stream" ||
            lower.hasPrefix("application/zip") || lower.hasPrefix("application/x-zip") ||
            lower.hasPrefix("application/x-rar") || lower.hasPrefix("application/x-7z") ||
            lower.hasPrefix("application/java-archive") ||
            lower.hasPrefix("application/vnd.android.package-archive") ||
            lower.hasPrefix("application/msword") ||
            lower.hasPrefix("application/vnd.openxmlformats") ||
            lower.hasPrefix("application/vnd.ms-") ||
            lower.hasPrefix("application/vnd.oasis") {
            return true
        }
        return documentExtensions.contains(ext.lowercased())
    }

    private static func uniqueDestination(for safeName: String, in dir: URL, fm: FileManager) -> URL {
        let ns = safeName as NSString
        let ext = ns.pathExtension
        let base = ns.deletingPathExtension
        var candidate = safeName
        var index = 1
        while fm.fileExists(atPath: dir.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base)(\(index))" : "\(base)(\(index)).\(ext)"
            index += 1
        }
        return dir.appendingPathComponent(candidate)
    }

    /// 解析服务器 Content-Disposition 里的文件名，没有则返回 nil
    private static func serverFilename(from response: URLResponse?) -> String? {
        if let http = response as? HTTPURLResponse,
           let disp = http.value(forHTTPHeaderField: "Content-Disposition") {
            // 优先处理 RFC 5987 的 filename*=UTF-8''
            if let starRange = disp.range(of: "filename*=") {
                var raw = String(disp[starRange.upperBound...])
                if let semi = raw.firstIndex(of: ";") { raw = String(raw[..<semi]) }
                raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if let quote = raw.range(of: "''") { raw = String(raw[quote.upperBound...]) }
                if let decoded = raw.removingPercentEncoding, !decoded.isEmpty { return decoded }
            }
            if let range = disp.range(of: "filename=") {
                var name = String(disp[range.upperBound...])
                if let semi = name.firstIndex(of: ";") { name = String(name[..<semi]) }
                name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                name = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if !name.isEmpty { return name }
            }
        }
        return nil
    }

    private static func safeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?*\"<>|\n\r\t\u{0000}")
        var clean = name.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty || clean == "." || clean == ".." { clean = "download.bin" }
        // 文件名过长会导致文件系统写入失败，保留扩展名截断主名
        let ns = clean as NSString
        let ext = ns.pathExtension
        let base = ns.deletingPathExtension
        if base.count > 120 {
            let cut = String(base.prefix(120))
            clean = ext.isEmpty ? cut : "\(cut).\(ext)"
        }
        return clean
    }
}
