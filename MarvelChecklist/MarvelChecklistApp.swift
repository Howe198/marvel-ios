import SwiftUI
import UIKit

/* 原生入口。
 *
 * 与上一版（WKWebView 壳）的区别：不再加载 www/index.html，界面由 SwiftUI 绘制，
 * 数据来自 AppData/native-data.json（由 tools/export-data.mjs 从小程序源码导出）。
 *
 * 2026-12-02 第六批第 2 步起是五个 tab（在「专题」与「我的」之间插入「点播」，
 * 原有四个 tab 的相对顺序不变、「我的」仍在最后）：
 *   推荐   豆瓣热门 + 热评
 *   我的片单 用户自己加入的待看（来自「片单」tab 的搜索 → 详情 → 加入）
 *   专题   5 个专题 + 8 个清单（清单从首页移到这里，与专题并列）
 *   点播   已配置点播源的发现入口：源内搜索 / 分类浏览 / 最近更新
 *   我的   统计 / 徽章 / 点播源管理 / 存档互通
 * 首页（ShelfView）作为「片单」的入口不占 tab：从「专题」页的清单进入，
 * 或从我的片单的空态提示走搜索。
 */
/* 方向闸门（第七批第 2 步）：App 平时只允许竖屏，只有播放页在屏上时才放开横屏。
 * 开关本身在 PlayerOrientation；这里只把「当前允许哪些方向」交给系统。
 * 不改这里的话，plist 放开横屏会让整个 App 都能横过来 —— 那不是要的效果。 */
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        PlayerOrientation.allowLandscape ? .allButUpsideDown : .portrait
    }
}

@main
struct MarvelChecklistApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                /* Dynamic Type 上限卡在 AX3：Apple「更大字体」标准要求正文可放大到 200% 以上，
                 * AX3 正文 40pt ÷ 默认 17pt ≈ 235%，已达标。AX4/AX5 会让卡片式布局（海报 +
                 * 多行文字 + 打卡圆圈同行）彻底无法排布 —— 那是重做整套布局，不在本轮范围。
                 * 卡上限比「放开后界面破掉」对用户更负责。
                 * 注意是闭区间 `...`（含 AX3），不是 `..<`（会把 AX3 排除、达不到 200%）。 */
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        }
    }
}

struct RootView: View {
    var body: some View {
        ZStack {
            TabView {
            HotView()
                .tabItem { Label("推荐", systemImage: "sparkles") }

            WatchlistView()
                .tabItem { Label("我的片单", systemImage: "bookmark") }

            TopicsView()
                .tabItem { Label("专题", systemImage: "square.grid.2x2") }

            VodTabView()
                .tabItem { Label("点播", systemImage: "play.rectangle") }

            MineView()
                .tabItem { Label("我的", systemImage: "person") }
            }
            .tint(Theme.red)

            /* 烟花层：盖住整个屏幕（小程序是 fixed 定位），不接手势。
             * 挂在根视图而不是各列表里 —— 挂在 ScrollView 里会被裁掉，
             * 而且切页面时应该继续放完。 */
            FireworksHost()
                .zIndex(999)
        }
        /* 第七批第 7 步：打开 App 时检查一次片单剧集有没有新集（每次启动最多一次，
         * 6 小时内不重复打源站；没有源 / 查不到就静默跳过，不挂错提醒）。 */
        .task {
            await UpdateAlertStore.shared.check(entries: WatchlistStore.shared.entries,
                                                sources: VodSourceStore.shared.activeSources)
        }
    }
}

struct PlaceholderView: View {
    let title: String
    let note: String

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(Theme.text)
                Text("原生移植进行中")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.redText)
                Text(note)
                    .font(.system(size: 12))
                    .foregroundColor(Theme.dimText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
                    .padding(.top, 2)
            }
        }
    }
}
