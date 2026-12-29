import UIKit

@main
class AppDelegate: UIResponder, UIApplicationDelegate {

    private var backgroundDownloadCompletion: (() -> Void)?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        URLCache.shared.memoryCapacity = 64 * 1024 * 1024
        URLCache.shared.diskCapacity = 256 * 1024 * 1024
        // 异步预热广告拦截规则，绝不阻塞启动主线程
        AdBlockManager.shared.ensureRuleList()
        // 提前创建后台下载会话，确保系统终止 App 后的事件能被接住。
        _ = DownloadManager.shared
        return true
    }

    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        backgroundDownloadCompletion = completionHandler
        _ = DownloadManager.shared
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        if let completion = backgroundDownloadCompletion {
            backgroundDownloadCompletion = nil
            completion()
        }
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }

    func application(_ application: UIApplication,
                     open url: URL,
                     options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        NotificationCenter.default.post(name: .pagerOpenExternalURL, object: url)
        return true
    }
}

extension Notification.Name {
    static let pagerOpenExternalURL = Notification.Name("pagerOpenExternalURL")
    static let pagerSniffUpdated = Notification.Name("pagerSniffUpdated")
    static let pagerChromeChanged = Notification.Name("pagerChromeChanged")
    static let pagerDownloadFailed = Notification.Name("pagerDownloadFailed")
    static let pagerDownloadsChanged = Notification.Name("pagerDownloadsChanged")
    static let pagerAppearanceChanged = Notification.Name("pagerAppearanceChanged")
    static let pagerAdBlockChanged = Notification.Name("pagerAdBlockChanged")
    static let pagerAdBlockRulesReady = Notification.Name("pagerAdBlockRulesReady")
}
