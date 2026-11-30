import SwiftUI

/* 原生入口。
 *
 * 与上一版（WKWebView 壳）的区别：不再加载 www/index.html，界面由 SwiftUI 绘制，
 * 数据来自 AppData/native-data.json（由 tools/export-data.mjs 从小程序源码导出）。
 *
 * 当前进度：片单链路（8 个清单 → 清单详情 → 打卡）已完成；
 * 推荐 / 专题 / 我的 三个 tab 仍是占位，明确标注「未移植」，不假装能用。
 */
@main
struct MarvelChecklistApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            PlaceholderView(
                title: "推荐",
                note: "热门 / 热评依赖线上接口，排在片单之后移植。"
            )
            .tabItem { Label("推荐", systemImage: "sparkles") }

            ShelfView()
                .tabItem { Label("片单", systemImage: "list.bullet") }

            PlaceholderView(
                title: "专题",
                note: "漫威 / 星战 / 年度榜单 / 艾美 / Apple TV 五个专题页待移植。"
            )
            .tabItem { Label("专题", systemImage: "square.grid.2x2") }

            PlaceholderView(
                title: "我的",
                note: "徽章、统计、存档导入导出待移植。"
            )
            .tabItem { Label("我的", systemImage: "person") }
        }
        .tint(Theme.red)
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
                    .foregroundColor(Theme.red)
                Text(note)
                    .font(.system(size: 12))
                    .foregroundColor(Theme.dim)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
                    .padding(.top, 2)
            }
        }
    }
}
