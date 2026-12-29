import SwiftUI
import UIKit
import Combine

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
 * 不改这里的话，plist 放开横屏会让整个 App 都能横过来 —— 那不是要的效果。
 *
 * iPad 适配（2026-12-19）：iPad 上四个方向都放开 —— 横屏是多列海报墙 / 双栏详情的
 * 前提，锁竖屏等于把宽屏版式永远藏起来。iPhone 的闸门逻辑一行没改。 */
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        return PlayerOrientation.allowLandscape ? .allButUpsideDown : .portrait
    }
}

@main
struct MarvelChecklistApp: App {
    @AppStorage("appearance_mode") private var appearanceMode = "auto"
    @State private var appearanceNow = Date()
    @Environment(\.scenePhase) private var scenePhase

    private var appearance: ColorScheme {
        if appearanceMode == "light" { return .light }
        if appearanceMode == "dark" { return .dark }
        let hour = Calendar.current.component(.hour, from: appearanceNow)
        return (7..<19).contains(hour) ? .light : .dark
    }

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /* B 档验收基建（2026-12-09）：UI 截图测试的数据 seed 门控。
     * 只有启动参数带 `-uitest-seed` 才写一批 fixture（见文件末尾 UITestSeed）；
     * 正常启动（没有这个参数）走的是零变化路径 —— 门控外一行 seed 代码都不执行。
     *
     * 时序：App.init 先于 body → 先于 RootView 里各 `@ObservedObject = XxxStore.shared`
     * 的属性初始化；各 store 的 private init() { load() } 读 UserDefaults 时 seed 已经写完。 */
    init() {
        _appDelegate = UIApplicationDelegateAdaptor(AppDelegate.self)
        if CommandLine.arguments.contains("-uitest-seed") {
            UITestSeed.apply()
        }
        /* tab 栏未选中提亮（2026-12-10 配色优化）：系统默认灰在本主题深色栏上偏暗，
         * 细线图标尤其像融进背景。未选中统一提到 white 0.72；选中仍走 .tint(Theme.red)。
         * 只动颜色，不动字号/布局/lineLimit。 */
        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithOpaqueBackground()
        tabAppearance.backgroundColor = UIColor(Theme.card)
        tabAppearance.shadowColor = UIColor(Theme.line)
        for layout in [tabAppearance.stackedLayoutAppearance, tabAppearance.inlineLayoutAppearance,
                       tabAppearance.compactInlineLayoutAppearance] {
            layout.normal.iconColor = UIColor(Theme.dimText)
            layout.normal.titleTextAttributes = [.foregroundColor: UIColor(Theme.dimText)]
            layout.selected.iconColor = UIColor(Theme.redText)
            layout.selected.titleTextAttributes = [.foregroundColor: UIColor(Theme.redText)]
        }
        UITabBar.appearance().standardAppearance = tabAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabAppearance
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(appearance)
                .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { appearanceNow = $0 }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in appearanceNow = Date() }
                .onChange(of: scenePhase) { _, phase in if phase == .active { appearanceNow = Date() } }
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
    /* iPad 截图（2026-12-19）：只在启动参数带 `-uitest-player` 时启动即弹出播放页，
     * 给 UI 测试拍「播放器控制条」用（iPad 上没有可播的真实源，正常路径进不去）。
     * 正常启动不执行；地址是 example.test 假域名，画面本来就不出图，不做任何 mock、
     * 也不写任何存储 —— 拍到的就是控制层本身。 */
    @State private var uiTestPlayer = CommandLine.arguments.contains("-uitest-player")

    var body: some View {
        ZStack {
            TabView {
            HotView()
                .toolbarBackground(Theme.card, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
                .tabItem { Label("推荐", systemImage: "sparkles") }

            WatchlistView()
                .toolbarBackground(Theme.card, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
                .tabItem { Label("我的片单", systemImage: "bookmark.fill") }

            TopicsView()
                .toolbarBackground(Theme.card, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
                .tabItem { Label("专题", systemImage: "square.grid.2x2") }

            VodTabView()
                .toolbarBackground(Theme.card, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
                .tabItem { Label("点播", systemImage: "play.rectangle.fill") }

            MineView()
                .toolbarBackground(Theme.card, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
                .tabItem { Label("我的", systemImage: "person") }
            }
            .tint(Theme.redText)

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
        .fullScreenCover(isPresented: $uiTestPlayer) {
            if let url = URL(string: "https://media.example.test/ipad-sample.m3u8") {
                VodPlayerSheet(target: PlayTarget(url: url,
                                                  episodeIndex: nil,
                                                  episodeName: "",
                                                  lineName: "示例线路",
                                                  lineCount: 1,
                                                  promptOn: .ended),
                               promptText: { nil },
                               onConfirm: { _ in },
                               onProgress: { _, _ in })
            }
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
                    .scaledFont(22, weight: .bold)
                    .foregroundColor(Theme.text)
                Text("原生移植进行中")
                    .scaledFont(13)
                    .foregroundColor(Theme.redText)
                Text(note)
                    .scaledFont(12)
                    .foregroundColor(Theme.dimText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
                    .padding(.top, 2)
            }
        }
    }
}

/* B 档验收基建（2026-12-09）：UI 截图测试的数据 seed。
 *
 * 只在启动参数含 `-uitest-seed` 时由 `MarvelChecklistApp.init()` 调一次 ——
 * `XCUIApplication.launchArguments` → App 读 `CommandLine.arguments` 是 Apple 原生的
 * UI 测试置态做法，不引第三方库、不改任何业务数据路径。正常启动不执行这里一行。
 *
 * 四条红线（违反即返工）：
 *   · 只写 UserDefaults 的 `native_*` 键。`mcu_*` 只作为 progress 快照内部的 storageKey
 *     出现（那是存档形状本身，不是这里新建 mcu 键）。
 *   · 不调 ProgressStore.toggle / FireworksCenter / UIImpactFeedbackGenerator ——
 *     seed 不许放烟花、不许有触觉。
 *   · 不发网络请求、不 mock 网络：seed 之后真实刷新照旧跑，成功就覆盖、失败就标 stale。
 *   · 只写本机存储，不碰存档文件、不碰 pbxproj。
 *
 * 时序（本机证明不了，靠云端截图「片单非空」来证明）：App.init 先于 body → 先于各视图
 * `@ObservedObject ... = XxxStore.shared` 的属性初始化，所以各 store 的 private init() { load() }
 * 读 UserDefaults 时，这里的 fixture 已经写完。
 */
enum UITestSeed {
    /// added 的固定基准（2026 年中的量级）。不用 Date() —— 让「未看在前 + 最近加的在上」
    /// 的排布每次都一样，截图才可重复比对。
    private static let addedBase = 1_780_000_000_000

    static func apply() {
        seedWatchlist()
        seedProgress()
        seedHotCache()
        seedUpdateAlert()
        seedVodSources()
        /* 修 P0-2：清单卡被专题去重掉之后既有锚点不可达（详见 uiTestInjectFixtureList 的注释）。
         * 只改 DataStore 内存里的 lists，不写任何存储键。 */
        DataStore.shared.uiTestInjectFixtureList()
    }

    // MARK: - ① 我的片单（3 条：1 部剧集 + 2 部电影，其中 1 部已看）

    private static func seedWatchlist() {
        /* 不用 WatchlistStore.add()：它生成随机 id，而且 note 写不进去（add 口没有 note 参数）。
         * 直接构造 Entry（internal 的 memberwise init）再编码，id 固定、字段全可控。 */
        let entries: [WatchlistStore.Entry] = [
            WatchlistStore.Entry(
                id: "seed-series-1",
                title: "旺达·幻视",
                type: "剧集",
                year: "2021",
                en: "WandaVision",
                min: 363,
                d: "9.0",
                intro: "",
                note: "追到第 8 集",
                cover: "img/p2628036511.jpg",   // endgame 条目的本地封面，离线可渲染
                coverRemote: "",
                added: addedBase + 300,
                doubanId: "",
                seasons: [["n": 1, "eps": 8]]),
            WatchlistStore.Entry(
                id: "seed-movie-1",
                title: "钢铁侠",
                type: "电影",
                year: "2008",
                en: "Iron Man",
                min: 126,
                d: "7.9",
                intro: "",
                note: "周末补",
                cover: "img/p2196695849.jpg",   // beginner 条目的本地封面
                coverRemote: "",
                added: addedBase + 200,
                doubanId: "",
                seasons: nil),
            WatchlistStore.Entry(
                id: "seed-movie-2",
                title: "无敌浩克",
                type: "电影",
                year: "2008",
                en: "The Incredible Hulk",
                min: 112,
                d: "6.8",
                intro: "",
                note: "已看完",
                cover: "img/p916263375.jpg",    // beginner 条目的本地封面
                coverRemote: "",
                added: addedBase + 100,
                doubanId: "",
                seasons: nil),
        ]
        guard let raw = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(raw, forKey: "native_watchlist_v1")
    }

    // MARK: - ② 打卡状态（v2 快照形状：只写 done）

    private static func seedProgress() {
        /* 时间戳取「当前 − 1 天」：让「我的」页的本月小结 / 连续打卡非零；
         * 又不会因为刚好卡在零点而时有时无。 */
        let ts = (Int(Date().timeIntervalSince1970) - 86_400) * 1000
        /* 键名是清单的 storageKey（mcu_*）—— 这是 done 的键形状，不是直接写 mcu_* 存储键。
         * mcu_endgame_v1 那两条给 HotCard 的 ✓ 角标用：HotView.land 按片名匹配到 endgame 条目，
         * 再由 progress.isDone 判角标。mcu_uitest_v1 给注入的 fixture 清单（已看 1 / M）。
         * ProgressStore.Snapshot 是 private，所以用 JSONSerialization 写字典，不去碰它。 */
        let done: [String: [String: Int]] = [
            "mcu_movies_v1": ["seed-movie-2": ts],
            "mcu_endgame_v1": ["endgame-encore": ts, "wandavision": ts],   // endgame items[0] / items[1]
            "mcu_uitest_v1": ["endgame-encore": ts],
        ]
        guard let raw = try? JSONSerialization.data(withJSONObject: ["done": done]) else { return }
        UserDefaults.standard.set(raw, forKey: "native_progress_v1")
    }

    // MARK: - ③ 热门池本地暂存（两个池子各 8 条 → 出「展开更多」）

    private static func seedHotCache() {
        /* 片名 / 评分从真实清单条目抄：前 2 条 = endgame items[0..1]，
         * 这样 HotView.land 的片名匹配能命中，✓ 角标确定性出现。
         * cover / coverSmall 用空串 → HotCard.load 走 url.isEmpty → 首字占位块：
         * 离线、确定性，且恰好验证占位首字那个字号。真实海报依赖网络，截图不保证。 */
        let movie: [DoubanClient.HotItem] = [
            DoubanClient.HotItem(id: "seed-hot-m1", title: "复仇者联盟4：终局之战（加码臻享版）",
                                 rate: "8.5", cover: "", coverSmall: "", kind: "电影", type: "电影"),
            DoubanClient.HotItem(id: "seed-hot-m2", title: "旺达·幻视",
                                 rate: "9.0", cover: "", coverSmall: "", kind: "电影", type: "电影"),
            DoubanClient.HotItem(id: "seed-hot-m3", title: "南京照相馆",
                                 rate: "8.7", cover: "", coverSmall: "", kind: "电影", type: "电影"),
            DoubanClient.HotItem(id: "seed-hot-m4", title: "哪吒之魔童闹海",
                                 rate: "8.4", cover: "", coverSmall: "", kind: "电影", type: "电影"),
            DoubanClient.HotItem(id: "seed-hot-m5", title: "罗小黑战记2",
                                 rate: "8.7", cover: "", coverSmall: "", kind: "电影", type: "电影"),
            DoubanClient.HotItem(id: "seed-hot-m6", title: "浪浪山小妖怪",
                                 rate: "8.5", cover: "", coverSmall: "", kind: "电影", type: "电影"),
            DoubanClient.HotItem(id: "seed-hot-m7", title: "捕风追影",
                                 rate: "8.0", cover: "", coverSmall: "", kind: "电影", type: "电影"),
            DoubanClient.HotItem(id: "seed-hot-m8", title: "F1：狂飙飞车",
                                 rate: "8.7", cover: "", coverSmall: "", kind: "电影", type: "电影"),
        ]
        let tv: [DoubanClient.HotItem] = [
            DoubanClient.HotItem(id: "seed-hot-t1", title: "洛基 第一季",
                                 rate: "8.5", cover: "", coverSmall: "", kind: "剧集", type: "剧集"),
            DoubanClient.HotItem(id: "seed-hot-t2", title: "洛基 第二季",
                                 rate: "9.0", cover: "", coverSmall: "", kind: "剧集", type: "剧集"),
            DoubanClient.HotItem(id: "seed-hot-t3", title: "月光骑士",
                                 rate: "7.9", cover: "", coverSmall: "", kind: "剧集", type: "剧集"),
            DoubanClient.HotItem(id: "seed-hot-t4", title: "X战警97 第一、二季",
                                 rate: "9.0", cover: "", coverSmall: "", kind: "剧集", type: "剧集"),
            DoubanClient.HotItem(id: "seed-hot-t5", title: "你的友好邻居蜘蛛侠 第一季",
                                 rate: "8.4", cover: "", coverSmall: "", kind: "剧集", type: "剧集"),
            DoubanClient.HotItem(id: "seed-hot-t6", title: "无尽的尽头",
                                 rate: "8.6", cover: "", coverSmall: "", kind: "剧集", type: "剧集"),
            DoubanClient.HotItem(id: "seed-hot-t7", title: "异人之下之决战！碧游村",
                                 rate: "8.4", cover: "", coverSmall: "", kind: "剧集", type: "剧集"),
            DoubanClient.HotItem(id: "seed-hot-t8", title: "假如…？ 第一至三季",
                                 rate: "8.6", cover: "", coverSmall: "", kind: "剧集", type: "剧集"),
        ]
        /* 键名与 HotCache 里的私有常量一致（"native_hot_cache_v1"）：
         * 那个常量是 private，取不到，这里写字面量，注释里标明来源。 */
        let payload = HotCache.Payload(at: Date(), pools: ["movie:hot": movie, "tv:hot": tv])
        guard let raw = try? JSONEncoder().encode(payload) else { return }
        UserDefaults.standard.set(raw, forKey: "native_hot_cache_v1")
    }

    // MARK: - ④ 片单更新提示三键（pending / seen / check）

    private static func seedUpdateAlert() {
        /* 键常量用 UpdateAlertStore 的公开常量，不抄字面量。
         * seen 记 7、pending 记最新 8 → 「更新到第 8 集」+「点掉」确定性出现；
         * check 记 Date() → 启动检查落在 6 小时 cooldown 内直接跳过（无源时本来也静默跳过）。 */
        let pending = ["seed-series-1": UpdateHit(entryId: "seed-series-1",
                                                 latest: 8,
                                                 remarks: "更新至第8集",
                                                 at: Date())]
        if let raw = try? JSONEncoder().encode(pending) {
            UserDefaults.standard.set(raw, forKey: UpdateAlertStore.pendingKey)
        }
        UserDefaults.standard.set(["seed-series-1": 7], forKey: UpdateAlertStore.seenKey)
        UserDefaults.standard.set(Date(), forKey: UpdateAlertStore.checkKey)
    }

    // MARK: - ⑤ 点播源（常规 / TVBox 各 2 个，全是 example.test 假域名）

    /* 双渠道截图用：只为了让「点播源管理」两个列表与点播页两个渠道有内容可拍。
     * 地址一律 example.test（DNS 解析失败是预期），不发任何真实请求、不内置真实源。
     * 键用 VodSourceStore.storageKey（公开常量），不直接写 mcu_*。 */
    private static func seedVodSources() {
        let list: [VodSource] = [
            VodSource(id: "seed-vod-regular-1", name: "常规示例源 A",
                      base: "https://vod-a.example.test/api.php/provide/vod/",
                      status: .unknown, checkedAt: nil, origin: .manual,
                      channel: .regular, isEnabled: true, disabledReason: nil,
                      kind: .maccms, jsRule: nil, jsEngine: nil),
            VodSource(id: "seed-vod-regular-2", name: "常规示例源 B",
                      base: "https://vod-b.example.test/apijson.php",
                      status: .unknown, checkedAt: nil, origin: .manual,
                      channel: .regular, isEnabled: true, disabledReason: nil,
                      kind: .maccms, jsRule: nil, jsEngine: nil),
            VodSource(id: "seed-vod-tvbox-1", name: "TVBox 示例源 A",
                      base: "https://tvbox-a.example.test/api.php/provide/vod/",
                      status: .unknown, checkedAt: nil, origin: .manual,
                      channel: .tvbox, isEnabled: true, disabledReason: nil,
                      kind: .maccms, jsRule: nil, jsEngine: nil),
            VodSource(id: "seed-vod-tvbox-2", name: "TVBox 示例规则源",
                      base: "https://tvbox-b.example.test/rules/site.js",
                      status: .unknown, checkedAt: nil, origin: .manual,
                      channel: .tvbox, isEnabled: true, disabledReason: nil,
                      kind: .js, jsRule: "https://tvbox-b.example.test/rules/site.js", jsEngine: nil),
        ]
        guard let raw = try? JSONEncoder().encode(list) else { return }
        UserDefaults.standard.set(raw, forKey: VodSourceStore.storageKey)
    }
}