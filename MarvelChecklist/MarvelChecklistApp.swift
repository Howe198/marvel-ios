import SwiftUI
import WebKit

/* 这一版是壳：把已经做完的网页版（www/index.html + 501 张剧照）装进 WKWebView。
 *
 * 为什么先做壳而不是直接原生重写：
 * 网页版已经覆盖小程序的全部功能（清单、专题、打卡、徽章、导出、搜索、热门、热评、解析），
 * 原生重写等于把同一套逻辑在 Swift 里再实现一遍，而当前环境没有 Mac，编译验证只能靠 CI 日志。
 * 先把"能装到手机上跑"这件事确认掉，再逐页换成原生。
 *
 * 两个必须的改造（已构建期处理，见 tools 说明）：
 * 1. 图片路径 /img/ → img/：file:// 下以 / 开头会解析到磁盘根目录，必然 404。
 * 2. 接口 /api → 线上绝对地址：打包后没有同源后端，热门/热评/解析要走 pages.dev。
 *    这三个功能断网时不可用，与网页版表现一致，不额外造离线假数据。
 */
@main
struct MarvelChecklistApp: App {
    var body: some Scene {
        WindowGroup {
            WebShell()
                .ignoresSafeArea()
                .preferredColorScheme(.dark)   // 网页版是暗色主题，避免启动瞬间白闪
        }
    }
}

struct WebShell: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        // localStorage 由 WebKit 按应用隔离持久化，打卡记录不需要额外桥接
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = context.coordinator
        web.scrollView.bounces = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isOpaque = false
        web.backgroundColor = UIColor(red: 0.043, green: 0.047, blue: 0.055, alpha: 1)

        // www 作为文件夹引用被整体拷进 Bundle：读权限必须给到 www 目录本身
        guard let index = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "www") else {
            web.loadHTMLString("<h3 style=\"color:#fff;font-family:-apple-system;padding:24px\">未找到 www/index.html</h3>", baseURL: nil)
            return web
        }
        web.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate {
        // 页面里指向站外的链接（豆瓣条目等）交给系统浏览器，别在壳里迷路
        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https",
               navigationAction.navigationType == .linkActivated {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
