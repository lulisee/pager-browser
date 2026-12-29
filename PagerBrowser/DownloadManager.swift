import Foundation
import UIKit

/// ALook 风格内部下载器：任务持久化、后台下载、进度、暂停/继续、重试与文件管理。
final class DownloadManager: NSObject, URLSessionDownloadDelegate {
    static let shared = DownloadManager()

    private let fm = FileManager.default
    private let lock = NSRecursiveLock()
    let dir: URL
    private let indexURL: URL
    private var records: [DownloadRecord] = []
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var completions: [String: (Result<URL, PagerError>) -> Void] = [:]
    private var session: URLSession!

    private static let defaultUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 15_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.2 Mobile/15E148 Safari/604.1"
    private static let sessionIdentifier = "com.pager.browser.downloads"

    private override init() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        indexURL = dir.appendingPathComponent("records.json")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        super.init()
        load()
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.waitsForConnectivity = true
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    deinit { session?.invalidateAndCancel() }

    var all: [DownloadRecord] {
        lock.lock(); defer { lock.unlock() }
        return records
    }

    var active: [DownloadRecord] {
        all.filter { $0.status.isActive }
    }

    var completed: [DownloadRecord] {
        all.filter { $0.status == .completed }
    }

    func record(id: String) -> DownloadRecord? {
        all.first { $0.id == id }
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([DownloadRecord].self, from: data) else { return }
        records = list.map { item in
            var item = item
            // App 被系统挂起或终止后，旧任务无法自动恢复句柄，统一降级为暂停，用户可继续/重试。
            if item.status == .downloading || item.status == .waiting { item.status = .paused }
            return item
        }
    }

    private func saveLocked() {
        let snapshot = records
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    private func notifyChanged() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: .pagerDownloadsChanged, object: nil) }
    }

    private func update(id: String, _ mutate: (inout DownloadRecord) -> Void) {
        lock.lock()
        guard let idx = records.firstIndex(where: { $0.id == id }) else { lock.unlock(); return }
        mutate(&records[idx])
        saveLocked()
        lock.unlock()
        notifyChanged()
    }

    // MARK: - 创建任务

    @discardableResult
    func enqueue(url: URL,
                 suggestedName: String? = nil,
                 mime: String = "",
                 cookieHeader: String? = nil,
                 userAgent: String? = nil,
                 referer: String? = nil) -> String {
        let suggested = suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = Self.safeFilename((suggested?.isEmpty == false) ? suggested! : (url.lastPathComponent.isEmpty ? "download.bin" : url.lastPathComponent))
        let rec = DownloadRecord(filename: name,
                                 url: url.absoluteString,
                                 mime: mime,
                                 size: 0,
                                 date: Date(),
                                 localPath: "",
                                 status: .waiting,
                                 userAgent: userAgent,
                                 referer: referer,
                                 cookieHeader: cookieHeader)
        lock.lock()
        records.insert(rec, at: 0)
        if records.count > 500 { records = Array(records.prefix(500)) }
        saveLocked()
        lock.unlock()
        notifyChanged()
        start(id: rec.id)
        return rec.id
    }

    /// 兼容现有调用方：内部创建任务，完成或失败后回调。
    func download(url: URL,
                  suggestedName: String? = nil,
                  mime: String = "",
                  cookieHeader: String? = nil,
                  userAgent: String? = nil,
                  referer: String? = nil,
                  completion: ((Result<URL, PagerError>) -> Void)? = nil) {
        let id = enqueue(url: url, suggestedName: suggestedName, mime: mime,
                         cookieHeader: cookieHeader, userAgent: userAgent, referer: referer)
        if let completion = completion {
            lock.lock(); completions[id] = completion; lock.unlock()
        }
    }

    private func takeCompletion(_ id: String) -> ((Result<URL, PagerError>) -> Void)? {
        lock.lock(); defer { lock.unlock() }
        return completions.removeValue(forKey: id)
    }

    func recordManual(kind: String, filename: String, url: String, localPath: String = "") {
        let rec = DownloadRecord(filename: filename, url: url, mime: "", size: 0,
                                 date: Date(), localPath: localPath, kind: kind,
                                 status: .completed)
        lock.lock()
        records.insert(rec, at: 0)
        saveLocked()
        lock.unlock()
        notifyChanged()
        DispatchQueue.main.async { NotificationCenter.default.post(name: .pagerDownloadFinished, object: rec) }
    }

    // MARK: - 任务控制

    func start(id: String) {
        lock.lock()
        guard let idx = records.firstIndex(where: { $0.id == id }), records[idx].kind == nil,
              let url = URL(string: records[idx].url), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            lock.unlock(); return
        }
        let rec = records[idx]
        lock.unlock()

        let task: URLSessionDownloadTask
        if let data = rec.resumeData, !data.isEmpty {
            task = session.downloadTask(withResumeData: data)
        } else {
            var req = URLRequest(url: url)
            req.timeoutInterval = 60
            let ua = rec.userAgent?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? rec.userAgent! : Self.defaultUA
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            if let referer = rec.referer, !referer.isEmpty { req.setValue(referer, forHTTPHeaderField: "Referer") }
            if let cookie = rec.cookieHeader, !cookie.isEmpty { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
            task = session.downloadTask(with: req)
        }
        task.taskDescription = id
        lock.lock(); tasks[id] = task; lock.unlock()
        update(id: id, { $0.status = .downloading; $0.errorMessage = nil })
        task.resume()
        AppSettings.shared.addLog("开始下载：\(rec.filename)", source: "Download")
    }

    func pause(id: String) {
        lock.lock()
        guard let task = tasks[id], let idx = records.firstIndex(where: { $0.id == id }) else { lock.unlock(); return }
        records[idx].status = .paused
        records[idx].resumeData = nil
        saveLocked()
        lock.unlock()
        task.cancel(byProducingResumeData: { [weak self] data in
            guard let self = self, let data = data, !data.isEmpty else { return }
            self.update(id: id, { $0.resumeData = data; $0.status = .paused })
        })
        notifyChanged()
    }

    func resume(id: String) { start(id: id) }

    func retry(id: String) {
        lock.lock()
        guard let idx = records.firstIndex(where: { $0.id == id }) else { lock.unlock(); return }
        records[idx].status = .waiting
        records[idx].downloadedBytes = 0
        records[idx].progress = 0
        records[idx].errorMessage = nil
        records[idx].resumeData = nil
        saveLocked()
        lock.unlock()
        start(id: id)
    }

    func cancel(id: String) {
        lock.lock()
        tasks[id]?.cancel()
        tasks[id] = nil
        if let idx = records.firstIndex(where: { $0.id == id }) {
            records[idx].status = .canceled
            records[idx].resumeData = nil
            saveLocked()
        }
        lock.unlock()
        notifyChanged()
    }

    func pauseAll() { active.forEach { if $0.status != .paused { pause(id: $0.id) } } }
    func resumeAll() { active.forEach { if $0.status == .paused { resume(id: $0.id) } } }

    // MARK: - URLSessionDownloadDelegate

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { NotificationCenter.default.post(name: .pagerBackgroundDownloadsFinished, object: nil) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription else { return }
        let expected = max(0, totalBytesExpectedToWrite)
        let progress = expected > 0 ? min(1.0, Double(totalBytesWritten) / Double(expected)) : 0
        update(id: id, {
            $0.downloadedBytes = totalBytesWritten
            $0.size = expected
            $0.progress = progress
            $0.status = .downloading
        })
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }
        lock.lock(); tasks[id] = nil; lock.unlock()
        let rec = record(id: id)
        let serverName = Self.serverFilename(from: downloadTask.response)
        let trimmedSuggested = rec?.filename.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawName: String
        if !trimmedSuggested.isEmpty, (trimmedSuggested as NSString).pathExtension.isEmpty, let serverName = serverName {
            rawName = serverName
        } else {
            rawName = trimmedSuggested.isEmpty ? location.lastPathComponent : trimmedSuggested
        }
        do {
            let safe = Self.safeFilename(rawName)
            lock.lock()
            let dest = Self.uniqueDestination(for: safe, in: dir, fm: fm)
            try fm.moveItem(at: location, to: dest)
            let attrs = try? fm.attributesOfItem(atPath: dest.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            if let idx = records.firstIndex(where: { $0.id == id }) {
                records[idx].localPath = dest.path
                records[idx].filename = dest.lastPathComponent
                records[idx].size = size
                records[idx].status = .completed
                records[idx].progress = 1
                records[idx].downloadedBytes = size
                records[idx].errorMessage = nil
                records[idx].resumeData = nil
            }
            saveLocked()
            lock.unlock()
            AppSettings.shared.addLog("下载完成：\(dest.lastPathComponent)", source: "Download")
            notifyChanged()
            let done = record(id: id) ?? rec
            if let done = done { DispatchQueue.main.async { NotificationCenter.default.post(name: .pagerDownloadFinished, object: done) } }
            let completion = takeCompletion(id)
            DispatchQueue.main.async { completion?(.success(dest)) }
        } catch {
            try? fm.removeItem(at: location)
            finishFailure(id: id, message: error.localizedDescription)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription else { return }
        lock.lock(); tasks[id] = nil; lock.unlock()
        guard let error = error else { return }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
            // 暂停/取消已由控制方法写入状态，这里不覆盖。
            return
        }
        let resumeData = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        finishFailure(id: id, message: error.localizedDescription, resumeData: resumeData)
    }

    private func finishFailure(id: String, message: String, resumeData: Data? = nil) {
        update(id: id, {
            $0.status = .failed
            $0.errorMessage = message
            $0.resumeData = resumeData
        })
        AppSettings.shared.addLog("下载失败：\(message)", source: "Download")
        let completion = takeCompletion(id)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .pagerDownloadFailed, object: message)
            completion?(.failure(PagerError(message)))
        }
    }

    // MARK: - 文件与 Blob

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
            do { try data.write(to: dest, options: .atomic) }
            catch {
                self.lock.unlock()
                AppSettings.shared.addLog("保存 Blob 失败：\(error.localizedDescription)", source: "Download")
                return
            }
            let rec = DownloadRecord(filename: dest.lastPathComponent, url: "blob:", mime: mime,
                                     size: Int64(data.count), date: Date(), localPath: dest.path,
                                     status: .completed, downloadedBytes: Int64(data.count), progress: 1)
            self.records.insert(rec, at: 0)
            self.saveLocked()
            self.lock.unlock()
            self.notifyChanged()
            DispatchQueue.main.async { NotificationCenter.default.post(name: .pagerDownloadFinished, object: rec) }
        }
    }

    func delete(_ record: DownloadRecord) {
        lock.lock()
        if record.status.isActive { tasks[record.id]?.cancel(); tasks[record.id] = nil }
        records.removeAll { $0.id == record.id }
        let stillReferenced = records.contains { !$0.localPath.isEmpty && $0.localPath == record.localPath }
        if !stillReferenced && !record.localPath.isEmpty { try? fm.removeItem(atPath: record.localPath) }
        saveLocked()
        lock.unlock()
        notifyChanged()
    }

    static func share(fileURL: URL, from: UIViewController) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        let vc = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = from.view
        vc.popoverPresentationController?.sourceRect = CGRect(x: from.view.bounds.midX,
                                                             y: from.view.bounds.midY, width: 1, height: 1)
        from.present(vc, animated: true)
    }

    // MARK: - 下载类型判断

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

    static func isMainFrameDownload(mime: String, ext: String) -> Bool {
        let lower = mime.lowercased()
        if lower.hasPrefix("image/") || lower.hasPrefix("video/") || lower.hasPrefix("audio/") { return false }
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
            lower.hasPrefix("application/vnd.oasis") { return true }
        return documentExtensions.contains(ext.lowercased())
    }

    // MARK: - 文件名工具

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

    private static func serverFilename(from response: URLResponse?) -> String? {
        guard let http = response as? HTTPURLResponse,
              let disp = http.value(forHTTPHeaderField: "Content-Disposition") else { return nil }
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
        return nil
    }

    static func safeName(_ name: String) -> String { safeFilename(name) }

    private static func safeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?*\"<>|\n\r\t\u{0000}")
        var clean = name.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty || clean == "." || clean == ".." { clean = "download.bin" }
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
