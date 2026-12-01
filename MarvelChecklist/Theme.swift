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
    /// 「有旧内容但没拉到最新」这类提示色，取小程序里那支警示橙的低饱和版本
    static let orange = Color(red: 0.86, green: 0.60, blue: 0.24)
}
