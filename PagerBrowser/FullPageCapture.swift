import Foundation
import UIKit

/// 整页截屏：逐屏滚动调用 WKWebView.takeSnapshot 并拼接为一张长图，完成后弹出分享（可存储到相册/文件）
extension ViewController {

    func captureFullPage() {
        guard let tab = current else { return }
        let wv = tab.webView
        guard wv.bounds.width > 0, wv.bounds.height > 0 else {
            showToast("页面尚未准备好"); return
        }
        wv.evaluateJavaScript("({h: Math.ceil(document.documentElement.scrollHeight), y: Math.round(window.scrollY||window.pageYOffset||0), ih: Math.round(window.innerHeight)})") { [weak self] (result, _) in
            guard let self = self,
                  let d = result as? [String: Any],
                  let docH = d["h"] as? Int, docH > 0 else { return }
            let origY = (d["y"] as? Int) ?? 0
            let viewH = wv.bounds.height
            // iOS 位图上下文单边像素上限约 16384，按屏幕缩放换算成安全点数上限
            let maxPoints = floor(16000 / UIScreen.main.scale)
            let totalH = min(CGFloat(docH), maxPoints)
            let step = max(80, viewH * 0.9)
            let totalSteps = max(1, Int(ceil(totalH / step)))
            DispatchQueue.main.async {
                self.showToast("正在截屏（0/\(totalSteps)）")
                UIGraphicsBeginImageContextWithOptions(
                    CGSize(width: wv.bounds.width, height: totalH), false, UIScreen.main.scale)
                guard UIGraphicsGetCurrentContext() != nil else {
                    UIGraphicsEndImageContext()
                    self.showToast("截屏初始化失败")
                    return
                }
                var offset: CGFloat = 0
                var stepNo = 0

                func finish() {
                    let img = UIGraphicsGetImageFromCurrentImageContext()
                    UIGraphicsEndImageContext()
                    wv.evaluateJavaScript("window.scrollTo(0, \(origY));", completionHandler: nil)
                    guard let image = img else {
                        self.showToast("截屏失败")
                        return
                    }
                    self.showToast("整页截屏完成")
                    let ac = UIActivityViewController(activityItems: [image], applicationActivities: nil)
                    ac.popoverPresentationController?.sourceView = self.view
                    ac.popoverPresentationController?.sourceRect = CGRect(x: self.view.bounds.midX,
                                                                         y: self.view.bounds.midY,
                                                                         width: 1, height: 1)
                    self.present(ac, animated: true)
                }

                func next() {
                    if offset >= totalH { finish(); return }
                    let targetY = min(Int(offset), max(0, docH - Int(viewH)))
                    wv.evaluateJavaScript("window.scrollTo(0, \(targetY));") { _, _ in
                        DispatchQueue.main.async {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                wv.takeSnapshot(with: nil) { snap, _ in
                                    if let s = snap {
                                        s.draw(in: CGRect(x: 0, y: offset,
                                                          width: s.size.width, height: s.size.height))
                                    }
                                    stepNo += 1
                                    offset += step
                                    if stepNo % 3 == 0 || offset >= totalH {
                                        self.showToast("正在截屏（\(min(stepNo, totalSteps))/\(totalSteps)）")
                                    }
                                    next()
                                }
                            }
                        }
                    }
                }
                next()
            }
        }
    }
}
