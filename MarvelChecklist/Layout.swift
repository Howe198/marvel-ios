import SwiftUI

/* iPad 适配的版式常量（2026-12-19 任务书）。
 *
 * 比例照网页版 web/index.html 平移，不自创一套：
 *   .view{max-width:1180px;margin:0 auto}                    → contentMaxWidth
 *   .main{padding:22px 32px 64px}                            → 宽屏左右 32pt
 *   .mlist.is-grid{auto-fill,minmax(140px,1fr)}              → 海报墙随宽度加列
 *   .topicsgrid{auto-fill,minmax(330px,1fr)}                 → 专题目录 1 / 2 / 3 列
 *   @media(min-width:900px){#mineGrid 6 列}                  → 我的统计 3 / 6 列
 * 断点：<700 = 手机（含 iPad 分屏窄栏），≥700 = 宽屏（iPad 竖屏 768 落在这一档）。
 * 任务书下限：iPad 竖屏 ≥5 列、横屏 ≥6 列；这里 768 → 5 列、1024 → 6 列。
 *
 * 红线：iPhone（<700）走到的每个分支都必须与改造前一致 —— 3 列、16pt 边距、单栏详情。
 * 本文件只有常量与纯函数，不碰数据层 / 点播源 / 弹幕。
 */
enum Layout {
    /// 网页版 .view 的内容上限；比它宽的屏幕两侧留白，不把卡片拉成一条。
    static let contentMaxWidth: CGFloat = 1180
    static let phoneHPadding: CGFloat = 16
    static let wideHPadding: CGFloat = 32
    /// 宽屏起点：iPad 竖屏 768 在这里之上，iPhone 最大 440 在其下。
    static let wideMinWidth: CGFloat = 700
    /// 第二档：iPad 横屏 1024 起再加密一列。
    static let midMinWidth: CGFloat = 1000

    static func isWide(_ width: CGFloat) -> Bool {
        if width >= wideMinWidth { return true }
        return false
    }

    /// 页面左右边距：手机 16（原值不变），宽屏 32（网页版 .main）。
    static func hPadding(_ width: CGFloat) -> CGFloat {
        if width >= wideMinWidth { return wideHPadding }
        return phoneHPadding
    }

    /// 海报墙列数：手机 3 列（原值），iPad 竖屏 5、横屏 6。
    static func posterColumns(_ width: CGFloat) -> Int {
        if width >= midMinWidth { return 6 }
        if width >= wideMinWidth { return 5 }
        return 3
    }

    /// 专题 / 清单目录卡列数：手机 1 列（原值），iPad 竖屏 2、横屏 3。
    static func topicColumns(_ width: CGFloat) -> Int {
        if width >= midMinWidth { return 3 }
        if width >= wideMinWidth { return 2 }
        return 1
    }

    /// 「我的」统计格：手机 3 列（原值），宽屏 6 列（网页版 mgrid 900 起 6 列）。
    static func statColumns(_ width: CGFloat) -> Int {
        if width >= wideMinWidth { return 6 }
        return 3
    }

    /// 徽章格：手机 4 列（原值），宽屏 8 列。
    static func badgeColumns(_ width: CGFloat) -> Int {
        if width >= wideMinWidth { return 8 }
        return 4
    }

    /// 多列海报墙里单张卡的宽度（左右边距、列间距都算进去；手机结果与改造前一致）。
    static func posterWidth(pageWidth: CGFloat, columns: Int, spacing: CGFloat) -> CGFloat {
        let content = min(pageWidth, contentMaxWidth) - hPadding(pageWidth) * 2
        let usable = max(0, content - spacing * CGFloat(max(1, columns) - 1))
        return max(72, usable / CGFloat(max(1, columns)))
    }
}

// MARK: - 宽度读取

extension View {
    /// 读页面可用宽度。用背景里的 GeometryReader 量，不改任何布局、不引入 PreferenceKey。
    /// 旋转 / 分屏改变宽度时由 onChange 更新，列数随之重算。
    func readPageWidth(into width: Binding<CGFloat>) -> some View {
        background(GeometryReader { geo in
            Color.clear
                .onAppear { setWidth(width, geo.size.width) }
                .onChange(of: geo.size.width) { _, value in setWidth(width, value) }
        })
    }

    /// 宽屏内容最多 1180pt 并居中（网页版 .view）；iPhone 原样铺满，尺寸不变。
    func contentColumn() -> some View {
        frame(maxWidth: Layout.contentMaxWidth)
            .frame(maxWidth: .infinity)
    }
}

/// 只有真的变了才写，避免 onAppear / onChange 反复触发重绘。
private func setWidth(_ binding: Binding<CGFloat>, _ value: CGFloat) {
    if abs(binding.wrappedValue - value) > 0.5 { binding.wrappedValue = value }
}
