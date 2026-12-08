import SwiftUI

/* 配色取自小程序 app.wxss：底 #1b1f27、卡片 #232833、主色 #e62429。
 * 原生端只保留这一份色板，别在视图里写死 RGB —— 以后调色只改这里。 */
enum Theme {
    static let bg = Color(red: 0.106, green: 0.122, blue: 0.153)
    static let card = Color(red: 0.137, green: 0.157, blue: 0.196)
    static let cardHi = Color(red: 0.176, green: 0.200, blue: 0.243)
    static let line = Color(white: 0.22)
    static let red = Color(red: 0.902, green: 0.141, blue: 0.161)
    static let text = Color.white
    static let sub = Color(white: 0.63)
    static let dim = Color(white: 0.45)

    /// 弱文字专用（替代 Theme.dim 做前景文字）。
    /// dim(0.45) 在 cardHi 上只有 2.67:1，低于 WCAG AA 4.5:1；
    /// 0.61 是三个背景全部过 4.5:1 的最小值（bg 5.97 / card 5.35 / cardHi 4.60）。
    /// 不要提到 0.62 以上：会与 sub(0.63) 撞成同一个颜色，三级文字层级退化成两级。
    /// 图标、tint、分隔线、占位符继续用 Theme.dim —— 那些不受 4.5:1 约束。
    static let dimText = Color(white: 0.61)

    /// 红色文字专用（替代 Theme.red 做前景文字）。
    /// red 原值在 cardHi 上只有 2.81:1。
    /// 这一支在 cardHi 上 4.69:1，是三个背景全部过线的最小值。
    /// 图标、勾选圆圈、tab tint、按钮底色继续用 Theme.red。
    static let redText = Color(red: 0.98, green: 0.45, blue: 0.46)

    /// 「有旧内容但没拉到最新」这类提示色，取小程序里那支警示橙的低饱和版本
    static let orange = Color(red: 0.86, green: 0.60, blue: 0.24)
}
