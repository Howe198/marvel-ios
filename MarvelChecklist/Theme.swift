import SwiftUI
import UIKit

/* 配色取自小程序 app.wxss：底 #1b1f27、卡片 #232833、主色 #e62429。
 * 原生端只保留这一份色板，别在视图里写死 RGB —— 以后调色只改这里。 */
enum Theme {
    private static func adaptive(_ dark: UIColor, _ light: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
    static let bg = adaptive(UIColor(red: 0.106, green: 0.122, blue: 0.153, alpha: 1),
                             UIColor(red: 0.949, green: 0.957, blue: 0.973, alpha: 1))
    static let card = adaptive(UIColor(red: 0.137, green: 0.157, blue: 0.196, alpha: 1), .white)
    static let cardHi = adaptive(UIColor(red: 0.176, green: 0.200, blue: 0.243, alpha: 1), UIColor(red: 0.90, green: 0.92, blue: 0.95, alpha: 1))
    static let line = adaptive(UIColor(white: 0.22, alpha: 1), UIColor(white: 0.78, alpha: 1))
    static let red = Color(red: 0.902, green: 0.141, blue: 0.161)
    static let text = adaptive(.white, UIColor(white: 0.10, alpha: 1))
    static let sub = adaptive(UIColor(white: 0.63, alpha: 1), UIColor(white: 0.29, alpha: 1))
    static let dim = adaptive(UIColor(white: 0.45, alpha: 1), UIColor(white: 0.47, alpha: 1))

    /// 弱文字专用（替代 Theme.dim 做前景文字）。
    /// dim(0.45) 在 cardHi 上只有 2.67:1，低于 WCAG AA 4.5:1；
    /// 0.61 是三个背景全部过 4.5:1 的最小值（bg 5.97 / card 5.35 / cardHi 4.60）。
    /// 不要提到 0.62 以上：会与 sub(0.63) 撞成同一个颜色，三级文字层级退化成两级。
    /// 图标、tint、分隔线、占位符继续用 Theme.dim —— 那些不受 4.5:1 约束。
    static let dimText = adaptive(UIColor(white: 0.61, alpha: 1), UIColor(white: 0.35, alpha: 1))

    /// 红色文字专用（替代 Theme.red 做前景文字）。
    /// red 原值在 cardHi 上只有 2.81:1。
    /// 这一支在 cardHi 上 4.69:1，是三个背景全部过线的最小值。
    /// 图标、勾选圆圈、tab tint、按钮底色继续用 Theme.red。
    static let redText = adaptive(UIColor(red: 0.98, green: 0.45, blue: 0.46, alpha: 1), UIColor(red: 0.69, green: 0.09, blue: 0.12, alpha: 1))

    /// 「有旧内容但没拉到最新」这类提示色，取小程序里那支警示橙的低饱和版本
    static let orange = adaptive(UIColor(red: 0.86, green: 0.60, blue: 0.24, alpha: 1), UIColor(red: 0.50, green: 0.29, blue: 0.05, alpha: 1))
}
