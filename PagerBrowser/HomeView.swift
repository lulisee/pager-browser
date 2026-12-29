import Foundation
import UIKit

/// ALook 风格原生首页：没有信息流，只有搜索、搜索引擎和常用网站。
final class HomeView: UIView {
    var onSubmit: ((String) -> Void)?
    var onOpenURL: ((URL) -> Void)?
    var onChangeEngine: ((UIButton) -> Void)?

    private let scrollView = UIScrollView()
    private let content = UIStackView()
    private let logoView = UIView()
    private let logoLabel = UILabel()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let searchRow = UIStackView()
    private let searchField = UITextField()
    private let engineButton = UIButton(type: .system)
    private let goButton = UIButton(type: .system)
    private let quickTitle = UILabel()
    private let quickGrid = UIStackView()

    private struct Site {
        let title: String
        let subtitle: String
        let url: URL
        let color: UIColor
    }

    private let sites: [Site] = [
        Site(title: "Bing", subtitle: "B", url: URL(string: "https://www.bing.com/")!, color: .systemBlue),
        Site(title: "百度", subtitle: "百", url: URL(string: "https://m.baidu.com/")!, color: .systemBlue),
        Site(title: "Google", subtitle: "G", url: URL(string: "https://www.google.com/")!, color: .systemRed),
        Site(title: "知乎", subtitle: "知", url: URL(string: "https://www.zhihu.com/")!, color: .systemIndigo),
        Site(title: "微博", subtitle: "微", url: URL(string: "https://m.weibo.cn/")!, color: .systemOrange),
        Site(title: "YouTube", subtitle: "▶", url: URL(string: "https://m.youtube.com/")!, color: .systemRed),
        Site(title: "维基百科", subtitle: "W", url: URL(string: "https://zh.m.wikipedia.org/")!, color: .label),
        Site(title: "GitHub", subtitle: "GH", url: URL(string: "https://github.com/")!, color: .label)
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UITheme.background
        build()
        refreshEngine()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func refreshEngine() {
        engineButton.setTitle(AppSettings.shared.searchEngine.title + " ▾", for: .normal)
    }

    func focusSearch() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.searchField.becomeFirstResponder()
        }
    }

    private func build() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .onDrag
        addSubview(scrollView)

        content.axis = .vertical
        content.alignment = .center
        content.spacing = 18
        content.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(content)

        logoView.backgroundColor = UITheme.accent
        logoView.layer.cornerRadius = 26
        logoView.layer.shadowColor = UITheme.accent.cgColor
        logoView.layer.shadowOpacity = 0.22
        logoView.layer.shadowRadius = 16
        logoView.layer.shadowOffset = CGSize(width: 0, height: 8)
        logoView.translatesAutoresizingMaskIntoConstraints = false
        logoView.addSubview(logoLabel)
        logoLabel.text = "P"
        logoLabel.font = .systemFont(ofSize: 34, weight: .bold)
        logoLabel.textColor = .white
        logoLabel.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.text = "Pager"
        titleLabel.font = .systemFont(ofSize: 30, weight: .bold)
        titleLabel.textColor = UITheme.text
        subtitleLabel.text = "无推送 · 无新闻 · 无广告"
        subtitleLabel.font = .systemFont(ofSize: 13)
        subtitleLabel.textColor = UITheme.secondary

        searchRow.axis = .horizontal
        searchRow.spacing = 0
        searchRow.alignment = .center
        searchRow.layer.cornerRadius = 14
        searchRow.clipsToBounds = true
        searchRow.backgroundColor = UITheme.surface
        searchRow.layer.borderWidth = 0.5
        searchRow.layer.borderColor = UITheme.separator.cgColor

        engineButton.setTitle("Bing ▾", for: .normal)
        engineButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        engineButton.tintColor = UITheme.accent
        engineButton.widthAnchor.constraint(equalToConstant: 76).isActive = true
        engineButton.heightAnchor.constraint(equalToConstant: 48).isActive = true
        engineButton.addTarget(self, action: #selector(engineTapped), for: .touchUpInside)

        searchField.placeholder = "搜索或输入网址"
        searchField.font = .systemFont(ofSize: 16)
        searchField.autocapitalizationType = .none
        searchField.autocorrectionType = .no
        searchField.returnKeyType = .go
        searchField.delegate = self
        searchField.tintColor = UITheme.accent

        goButton.setImage(UIImage(systemName: "arrow.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold)), for: .normal)
        goButton.tintColor = .white
        goButton.backgroundColor = UITheme.accent
        goButton.layer.cornerRadius = 10
        goButton.widthAnchor.constraint(equalToConstant: 38).isActive = true
        goButton.heightAnchor.constraint(equalToConstant: 38).isActive = true
        goButton.addTarget(self, action: #selector(submit), for: .touchUpInside)

        searchRow.addArrangedSubview(engineButton)
        searchRow.addArrangedSubview(searchField)
        let goContainer = UIView()
        goContainer.widthAnchor.constraint(equalToConstant: 48).isActive = true
        goContainer.heightAnchor.constraint(equalToConstant: 48).isActive = true
        goContainer.addSubview(goButton)
        goButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            goButton.centerXAnchor.constraint(equalTo: goContainer.centerXAnchor),
            goButton.centerYAnchor.constraint(equalTo: goContainer.centerYAnchor)
        ])
        searchRow.addArrangedSubview(goContainer)

        quickTitle.text = "常用网站"
        quickTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        quickTitle.textColor = UITheme.secondary
        quickTitle.textAlignment = .left

        quickGrid.axis = .vertical
        quickGrid.spacing = 18
        quickGrid.alignment = .fill
        for row in 0..<2 {
            let line = UIStackView()
            line.axis = .horizontal
            line.spacing = 12
            line.distribution = .fillEqually
            for column in 0..<4 {
                let site = sites[row * 4 + column]
                line.addArrangedSubview(siteButton(site))
            }
            quickGrid.addArrangedSubview(line)
        }

        content.addArrangedSubview(logoView)
        content.addArrangedSubview(titleLabel)
        content.addArrangedSubview(subtitleLabel)
        content.addArrangedSubview(searchRow)
        content.addArrangedSubview(quickTitle)
        content.addArrangedSubview(quickGrid)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: 24),
            content.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: -24),
            content.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 54),
            content.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -36),
            content.widthAnchor.constraint(equalTo: scrollView.widthAnchor, constant: -48),
            logoView.widthAnchor.constraint(equalToConstant: 64),
            logoView.heightAnchor.constraint(equalToConstant: 64),
            logoLabel.centerXAnchor.constraint(equalTo: logoView.centerXAnchor),
            logoLabel.centerYAnchor.constraint(equalTo: logoView.centerYAnchor),
            searchRow.heightAnchor.constraint(equalToConstant: 50),
            quickTitle.widthAnchor.constraint(equalTo: content.widthAnchor),
            quickGrid.widthAnchor.constraint(equalTo: content.widthAnchor)
        ])
    }

    private func siteButton(_ site: Site) -> UIButton {
        let button = UIButton(type: .system)
        button.backgroundColor = UITheme.surface
        button.layer.cornerRadius = 14
        button.layer.borderWidth = 0.5
        button.layer.borderColor = UITheme.separator.cgColor
        button.heightAnchor.constraint(equalToConstant: 78).isActive = true
        button.setTitle(site.title, for: .normal)
        button.setTitleColor(UITheme.text, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 12, weight: .medium)
        button.titleLabel?.numberOfLines = 1
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.setImage(UIImage(systemName: "globe", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .medium)), for: .normal)
        button.tintColor = site.color
        button.imageEdgeInsets = UIEdgeInsets(top: -22, left: 0, bottom: 18, right: -max(0, (button.titleLabel?.intrinsicContentSize.width ?? 40) - 24))
        button.titleEdgeInsets = UIEdgeInsets(top: 34, left: -22, bottom: 0, right: 0)
        button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        button.accessibilityLabel = site.title
        button.addTarget(self, action: #selector(openSite(_:)), for: .touchUpInside)
        button.accessibilityValue = site.url.absoluteString
        return button
    }

    @objc private func engineTapped() { onChangeEngine?(engineButton) }
    @objc private func submit() {
        let text = searchField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { return }
        searchField.resignFirstResponder()
        onSubmit?(text)
    }

    @objc private func openSite(_ button: UIButton) {
        guard let raw = button.accessibilityValue, let url = URL(string: raw) else { return }
        searchField.resignFirstResponder()
        onOpenURL?(url)
    }
}

extension HomeView: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        submit()
        return true
    }
}
