import Foundation
import UIKit

final class DownloadManager {
    static let shared = DownloadManager()

    private let fm = FileManager.default
    let dir: URL
    private let indexURL: URL
    private var records: [DownloadRecord] = []

    init() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        indexURL = dir.appendingPathComponent("records.json")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        load()
    }

    var all: [DownloadRecord] { records }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([DownloadRecord].self, from: data) else { return }
        records = list
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    func download(url: URL, suggestedName: String? = nil, mime: String = "",
                  cookieHeader: String? = nil, completion: ((Result<URL, PagerError>) -> Void)? = nil) {
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 15_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.2 Mobile/15E148 Safari/604.1",
                     forHTTPHeaderField: "User-Agent")
        if let cookieHeader = cookieHeader, !cookieHeader.isEmpty {
            req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            if let error = error { completion?(.failure(PagerError(error.localizedDescription))); return }
            guard let data = data, !data.isEmpty else { completion?(.failure(PagerError("下载内容为空"))); return }
            let http = response as? HTTPURLResponse
            let name = suggestedName ?? Self.filename(from: response, fallback: url.lastPathComponent)
            self?.persist(data: data, name: name, url: url.absoluteString,
                          mime: http?.mimeType ?? mime, completion: completion)
        }.resume()
    }

    func saveBlob(base64: String, name: String, mime: String) {
        guard let data = Data(base64Encoded: base64) else { return }
        persist(data: data, name: name, url: "blob:", mime: mime)
    }

    private func persist(data: Data, name: String, url: String, mime: String,
                         completion: ((Result<URL, PagerError>) -> Void)? = nil) {
        let safe = Self.safeFilename(name)
        let dest = dir.appendingPathComponent(safe)
        do {
            try data.write(to: dest, options: .atomic)
            let rec = DownloadRecord(filename: safe, url: url, mime: mime,
                                     size: Int64(data.count), date: Date(), localPath: dest.path)
            records.insert(rec, at: 0)
            records = Array(records.prefix(200))
            save()
            NotificationCenter.default.post(name: .pagerDownloadFinished, object: rec)
            completion?(.success(dest))
        } catch {
            completion?(.failure(PagerError(error.localizedDescription)))
        }
    }

    func delete(_ record: DownloadRecord) {
        try? fm.removeItem(atPath: record.localPath)
        records.removeAll { $0.localPath == record.localPath }
        save()
    }

    static func share(fileURL: URL, from: UIViewController) {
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
           let disp = http.value(forHTTPHeaderField: "Content-Disposition"),
           let range = disp.range(of: "filename=") {
            var name = String(disp[range.upperBound...])
            name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            name = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !name.isEmpty { return name }
        }
        return fallback.isEmpty ? "download.bin" : fallback
    }

    private static func safeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?*\"<>|")
        var clean = name.components(separatedBy: invalid).joined(separator: "_")
        if clean.isEmpty { clean = "download.bin" }
        return clean
    }
}
