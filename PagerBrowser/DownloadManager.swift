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
    private func record(filename: String, url: String, mime: String, size: Int64, path: String) {
        DispatchQueue.main.async {
            let rec = DownloadRecord(filename: filename, url: url, mime: mime,
                                     size: size, date: Date(), localPath: path)
            self.lock.lock()
            self.records.insert(rec, at: 0)
            if self.records.count > 200 { self.records = Array(self.records.prefix(200)) }
            self.saveLocked()
            self.lock.unlock()
            NotificationCenter.default.post(name: .pagerDownloadFinished, object: rec)
        }
    }

    func download(url: URL, suggestedName: String? = nil, mime: String = "",
                  cookieHeader: String? = nil, completion: ((Result<URL, PagerError>) -> Void)? = nil) {
        var req = URLRequest(url: url)
        req.timeoutInterval = 60
        req.setValue(Self.defaultUA, forHTTPHeaderField: "User-Agent")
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
            let name = suggestedName ?? Self.filename(from: response, fallback: url.lastPathComponent)
            let safe = Self.safeFilename(name)
            let dest = self.dir.appendingPathComponent(safe)
            do {
                try? self.fm.removeItem(at: dest)
                try self.fm.moveItem(at: tmpURL, to: dest)
                let attrs = try? self.fm.attributesOfItem(atPath: dest.path)
                let size = ((attrs?[.size] as? NSNumber)?.int64Value) ?? 0
                self.record(filename: safe, url: url.absoluteString,
                            mime: http?.mimeType ?? mime, size: size, path: dest.path)
                done(.success(dest))
            } catch {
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
            let dest = self.dir.appendingPathComponent(safe)
            do {
                try data.write(to: dest, options: .atomic)
                self.record(filename: safe, url: "blob:", mime: mime,
                            size: Int64(data.count), path: dest.path)
            } catch {
                AppSettings.shared.addLog("保存 Blob 失败：\(error.localizedDescription)", source: "Download")
            }
        }
    }

    func delete(_ record: DownloadRecord) {
        try? fm.removeItem(atPath: record.localPath)
        lock.lock()
        records.removeAll { $0.localPath == record.localPath }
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

    static func isDownloadable(mime: String, ext: String) -> Bool {
        let lower = mime.lowercased()
        if lower.isEmpty || lower.hasPrefix("text/html") || lower.hasPrefix("application/xhtml") ||
            lower.hasPrefix("application/javascript") || lower.hasPrefix("text/javascript") ||
            lower.hasPrefix("text/css") || lower.hasPrefix("application/json") ||
            lower.hasPrefix("image/svg") || lower == "text/plain" { return false }
        let allowPrefix = ["application/", "video/", "audio/", "image/", "font/", "model/"]
        if allowPrefix.contains(where: { lower.hasPrefix($0) }) { return true }
        let exts = ["pdf","zip","rar","7z","tar","gz","docx","doc","xlsx","xls","pptx","ppt",
                    "mp4","mov","m4v","mkv","mp3","m4a","flac","apk","ipa","dmg","exe","bin","m3u8"]
        return exts.contains(ext.lowercased())
    }

    private static func filename(from response: URLResponse?, fallback: String) -> String {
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
        return fallback.isEmpty ? "download.bin" : fallback
    }

    private static func safeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?*\"<>|\n\r\t")
        var clean = name.components(separatedBy: invalid).joined(separator: "_")
        if clean.isEmpty || clean == "." || clean == ".." { clean = "download.bin" }
        return clean
    }
}
