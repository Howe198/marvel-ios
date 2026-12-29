import UIKit

/* 播放器方向闸门（第七批第 2 步）。
 *
 * 根因：Info.plist 的 UISupportedInterfaceOrientations 原来只有 Portrait —— 系统层面就不让转，
 * 所以点播播放页既不能全屏也不能横屏，跟手机「方向锁定」无关（wan 已试过解锁再转，仍不行）。
 * AVPlayerViewController 的全屏按钮同样受 App 方向掩码约束，只能竖着放大。
 *
 * 改法：plist 放开横屏，但 App 平时仍锁竖屏 —— AppDelegate 的
 * application(_:supportedInterfaceOrientationsFor:) 按 allowLandscape 返回掩码：
 *   · 默认 .portrait：其余页面不会突然横过来；
 *   · 播放页 onAppear 置 true：播放器可旋转、可全屏；
 *   · 播放页 onDisappear 置回 false，并把界面转回竖屏。
 * 退出播放后恢复竖屏用的是 requestGeometryUpdate（公开 API），
 * 不用 UIDevice.setValue(forKey: "orientation") 那套私有 KVC。
 */
enum PlayerOrientation {
    /// 只有播放页在屏上时为 true；AppDelegate 据此决定整个 App 的方向集合。
    static var allowLandscape = false

    static func setPlaying(_ playing: Bool) {
        allowLandscape = playing
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else { return }
        /* 要问的是**最上层**的 VC：播放页是 fullScreenCover 弹出来的，
         * 系统判断方向时看的是当前呈现链的顶端，只通知根 VC 有可能不生效。 */
        topMost(scene.keyWindow?.rootViewController)?.setNeedsUpdateOfSupportedInterfaceOrientations()
        if !playing && UIDevice.current.userInterfaceIdiom == .phone {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
        }
    }

    /// 强制切到某个方向（播放页的全屏按钮用）。
    /// 用的还是系统公开的 requestGeometryUpdate —— 和「退出播放转回竖屏」同一条路；
    /// 系统锁定旋转时，App 自己的方向掩码（allowLandscape）仍然放开横屏，
    /// 所以这里请求横屏不受「控制中心锁竖排」影响（这一条要真机验，见 README）。
    static func request(_ mask: UIInterfaceOrientationMask) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else { return }
        topMost(scene.keyWindow?.rootViewController)?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }

    /// 顺着 presented / nav / tab 链找到当前最上层 VC。
    private static func topMost(_ base: UIViewController?) -> UIViewController? {
        guard let base else { return nil }
        if let nav = base as? UINavigationController {
            return topMost(nav.visibleViewController ?? nav)
        }
        if let tab = base as? UITabBarController {
            return topMost(tab.selectedViewController ?? tab)
        }
        if let presented = base.presentedViewController {
            return topMost(presented)
        }
        return base
    }
}
