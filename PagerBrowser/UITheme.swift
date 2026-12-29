import Foundation
import UIKit

/// ALook 风格的轻量视觉令牌：大留白、系统蓝强调、低对比分割线、圆角搜索框。
enum UITheme {
    static let accent = UIColor.systemBlue
    static let background: UIColor = {
        if #available(iOS 13.0, *) { return UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1)
                : UIColor(red: 0.97, green: 0.97, blue: 0.98, alpha: 1)
        } }
        return UIColor(white: 0.97, alpha: 1)
    }()
    static let surface: UIColor = {
        if #available(iOS 13.0, *) { return UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1)
                : UIColor.white
        } }
        return .white
    }()
    static let text: UIColor = {
        if #available(iOS 13.0, *) { return UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 0.94, alpha: 1)
                : UIColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1)
        } }
        return UIColor(white: 0.09, alpha: 1)
    }()
    static let secondary: UIColor = .secondaryLabel
    static let separator: UIColor = .separator

    static func apply(_ controller: UIViewController) {
        controller.view.backgroundColor = background
        controller.navigationController?.navigationBar.preferLargeTitles = false
    }
}

/// 工具条按钮：图标在上、文字在下，所有按钮由 StackView 等宽分配。
final class ToolbarButton: UIButton {
    private let spacing: CGFloat = 3

    init(symbol: String, title: String, action: Selector, target: AnyObject?) {
        super.init(frame: .zero)
        setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .medium)), for: .normal)
        setTitle(title, for: .normal)
        titleLabel?.font = .systemFont(ofSize: 10, weight: .medium)
        titleLabel?.textAlignment = .center
        tintColor = UITheme.text
        contentEdgeInsets = UIEdgeInsets(top: 5, left: 2, bottom: 5, right: 2)
        accessibilityLabel = title
        addTarget(target, action: action, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let imageView = imageView, let titleLabel = titleLabel else { return }
        let imageSize = imageView.image?.size ?? CGSize(width: 21, height: 21)
        let titleSize = titleLabel.sizeThatFits(CGSize(width: bounds.width - 4, height: .greatestFiniteMagnitude))
        let totalHeight = min(imageSize.height, 24) + spacing + titleSize.height
        let originY = max(0, (bounds.height - totalHeight) / 2)
        imageView.frame = CGRect(x: (bounds.width - min(imageSize.width, 26)) / 2,
                                 y: originY,
                                 width: min(imageSize.width, 26),
                                 height: min(imageSize.height, 24))
        titleLabel.frame = CGRect(x: 2, y: originY + min(imageSize.height, 24) + spacing,
                                  width: max(0, bounds.width - 4), height: titleSize.height)
    }

    override var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1.0 : 0.32 }
    }
}
