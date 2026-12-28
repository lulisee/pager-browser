import Foundation
import UIKit
import AVKit
import AVFoundation

/// 独立视频播放器：快进/快退、倍速、下载视频
final class VideoPlayerViewController: UIViewController {

    private let url: URL
    private let name: String
    private let headers: [String: String]
    private let onDownload: ((URL, String) -> Void)?
    private let player = AVPlayer()
    private let speeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]
    private var speedIndex = 2
    private let speedButton = UIButton(type: .system)
    private let playButton = UIButton(type: .system)

    init(url: URL, name: String, headers: [String: String] = [:],
         onDownload: ((URL, String) -> Void)? = nil) {
        self.url = url
        self.name = name
        self.headers = headers
        self.onDownload = onDownload
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        title = name
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))

        let asset = AVURLAsset(url: url, options: headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        player.rate = 1.0
        NotificationCenter.default.addObserver(self, selector: #selector(itemFailed(_:)),
                                               name: .AVPlayerItemFailedToPlayToEndTime, object: item)

        let av = AVPlayerViewController()
        av.player = player
        av.exitsFullScreenWhenPlaybackEnds = false
        addChild(av)
        view.addSubview(av.view)
        av.view.translatesAutoresizingMaskIntoConstraints = false
        av.didMove(toParent: self)

        let bar = UIStackView()
        bar.axis = .horizontal
        bar.distribution = .equalSpacing
        bar.alignment = .center
        bar.backgroundColor = UIColor(white: 0.12, alpha: 1)
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)

        func makeBtn(_ text: String, _ action: Selector, width: CGFloat = 56) -> UIButton {
            let b = UIButton(type: .system)
            b.setTitle(text, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
            b.tintColor = .white
            b.widthAnchor.constraint(equalToConstant: width).isActive = true
            b.heightAnchor.constraint(equalToConstant: 44).isActive = true
            b.addTarget(self, action: action, for: .touchUpInside)
            return b
        }
        playButton.setTitle("播放", for: .normal)
        playButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        playButton.tintColor = .white
        playButton.widthAnchor.constraint(equalToConstant: 56).isActive = true
        playButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        playButton.addTarget(self, action: #selector(togglePlay), for: .touchUpInside)
        speedButton.setTitle("1.0x", for: .normal)
        speedButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        speedButton.tintColor = .white
        speedButton.widthAnchor.constraint(equalToConstant: 60).isActive = true
        speedButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        speedButton.addTarget(self, action: #selector(cycleSpeed), for: .touchUpInside)

        bar.addArrangedSubview(makeBtn("⏪ -10s", #selector(seekBack), width: 72))
        bar.addArrangedSubview(playButton)
        bar.addArrangedSubview(makeBtn("+10s ⏩", #selector(seekForward), width: 72))
        bar.addArrangedSubview(speedButton)
        bar.addArrangedSubview(makeBtn("下载视频", #selector(downloadVideo), width: 80))

        NSLayoutConstraint.activate([
            av.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            av.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            av.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            av.view.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            bar.heightAnchor.constraint(equalToConstant: 52)
        ])
        player.play()
        updatePlayButton()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        player.pause()
    }

    private func updatePlayButton() {
        playButton.setTitle(player.rate > 0 ? "暂停" : "播放", for: .normal)
    }

    @objc private func togglePlay() {
        if player.rate > 0 { player.pause() } else { player.play() }
        updatePlayButton()
    }

    @objc private func seekBack() { seek(-10) }
    @objc private func seekForward() { seek(10) }
    private func seek(_ delta: Double) {
        let t = player.currentTime()
        let next = max(0, min(t.seconds + delta, player.currentItem?.duration.seconds ?? 0))
        player.seek(to: CMTime(seconds: next, preferredTimescale: 600))
    }

    @objc private func cycleSpeed() {
        speedIndex = (speedIndex + 1) % speeds.count
        let rate = speeds[speedIndex]
        player.rate = rate
        speedButton.setTitle(String(format: "%.2gx", rate).replacingOccurrences(of: ".00", with: ".0"), for: .normal)
        updatePlayButton()
    }

    @objc private func downloadVideo() {
        guard let cb = onDownload else { return }
        cb(url, name)
    }

    @objc private func itemFailed(_ note: Notification) {
        let msg = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription ?? "无法播放该视频"
        DispatchQueue.main.async { showMessage(msg, from: self) }
    }

    @objc private func close() { dismiss(animated: true) }
}

/// 当前页面视频清单，点选进入独立播放器
final class VideoListViewController: UITableViewController {

    let items: [[String: String]]
    let headers: [String: String]
    let onDownload: (URL, String) -> Void

    init(items: [[String: String]], headers: [String: String],
         onDownload: @escaping (URL, String) -> Void) {
        self.items = items
        self.headers = headers
        self.onDownload = onDownload
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "网页视频（\(items.count)）"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
                                                           target: self, action: #selector(close))
    }
    @objc private func close() { dismiss(animated: true) }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { items.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let item = items[indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.text = item["name"] ?? "网页视频"
        cell.textLabel?.font = .systemFont(ofSize: 14)
        cell.detailTextLabel?.text = item["url"] ?? ""
        cell.detailTextLabel?.numberOfLines = 1
        cell.detailTextLabel?.font = .systemFont(ofSize: 11)
        cell.detailTextLabel?.textColor = .secondaryLabel
        cell.accessoryType = .disclosureIndicator
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let item = items[indexPath.row]
        guard let u = URL(string: item["url"] ?? "") else { return }
        let vc = VideoPlayerViewController(url: u, name: item["name"] ?? "网页视频",
                                           headers: headers, onDownload: onDownload)
        navigationController?.pushViewController(vc, animated: true)
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "支持快进/快退 10 秒、0.5–3 倍速与视频下载；部分站点视频需要 Cookie/Referer，已在播放器中自动附带。"
    }
}
