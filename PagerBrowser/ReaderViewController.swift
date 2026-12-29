import Foundation
import UIKit

/// ALook「阅读/小说模式」的轻量复刻：提取正文、原生排版、字号调整与分享。
final class ReaderViewController: UIViewController {
    private let textView = UITextView()
    private let titleText: String
    private let body: String
    private var fontSize: CGFloat = 18

    init(title: String, body: String) {
        self.titleText = title
        self.body = body
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UITheme.surface
        title = titleText
        textView.isEditable = false
        textView.isSelectable = true
        textView.backgroundColor = UITheme.surface
        textView.textColor = UITheme.text
        textView.font = .systemFont(ofSize: fontSize)
        textView.textContainerInset = UIEdgeInsets(top: 20, leading: 20, bottom: 28, right: 20)
        textView.text = body
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        let smaller = UIBarButtonItem(title: "A−", style: .plain, target: self, action: #selector(decreaseFont))
        let larger = UIBarButtonItem(title: "A＋", style: .plain, target: self, action: #selector(increaseFont))
        let share = UIBarButtonItem(barButtonSystemItem: .action, target: self, action: #selector(shareText))
        let space = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
        toolbarItems = [smaller, space, larger, space, share]
        navigationController?.setToolbarHidden(false, animated: false)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(false, animated: false)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setToolbarHidden(true, animated: false)
    }

    @objc private func decreaseFont() { fontSize = max(12, fontSize - 1); textView.font = .systemFont(ofSize: fontSize) }
    @objc private func increaseFont() { fontSize = min(30, fontSize + 1); textView.font = .systemFont(ofSize: fontSize) }
    @objc private func shareText() {
        let vc = UIActivityViewController(activityItems: [titleText, body], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = view
        vc.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(vc, animated: true)
    }
}
