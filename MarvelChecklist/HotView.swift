import SwiftUI
import UIKit

/* 「推荐」tab：豆瓣热门（两个板块各带小标题）+ 热评。
 * 对应小程序 pages/hot（= 原「最近热门」+ 原「热评」tab 的短评块）。
 *
 * 失败兜底是硬要求，这里逐条对着小程序实现：
 *   · 首次进页面：先读本地暂存（3 天）→ 有就立刻显示，同时后台刷新；
 *   · 刷新失败但手上有内容 → **不清空**，只标「没拉到最新的」并给重试；
 *   · 什么都没拉到 → 「没连上 · 点击重试」；
 *   · 拉到了但一条都不过 7.5 → 「这个小标题下暂时没有 7.5 分以上的」（这才是真的空）。
 * 三种状态必须能区分开 —— 把小程序的「静默失效」教训照搬过来。
 *
 * 与小程序的差别（PR 里写明）：
 *   · 小程序把热门池挂在「我的追片清单」这个列表页里，原生端没有「添加影片」功能，
 *     所以这里是独立 tab，卡片上的「加入片单」按钮不做（不摆假按钮）。
 *   · 条目与本地清单**按片名对应**显示打卡状态、点了进影片详情（第 0 步的 id 口径：
 *     热门条目没有稳定的本地 id，只能按片名匹配，与小程序的 normKey 同一思路）。
 *   · 首页搜索栏（第二批）与「我的片单」页同一套 suggest 口径，搜到直接进详情加入片单。
 */
struct HotView: View {
    @ObservedObject private var store = DataStore.shared
    @ObservedObject private var progress = ProgressStore.shared
    @ObservedObject private var watchlist = WatchlistStore.shared

    @State private var sections: [Section] = []
    @State private var viewState: ViewState = .idle
    @State private var atText = ""
    @State private var reviews: [ReviewRow] = []
    @State private var reviewSeq = 0
    @State private var didBootstrap = false
    @State private var lastPull = Date.distantPast
    /// 首页 hero 的一次性入场（淡入 + 8pt 上移），播一次就不再动，避免常驻动画拖慢滚动
    @State private var heroIn = false
    /// 本周焦点片（HotFocus 缓存，周内固定；跨周第一次进首页才换）
    @State private var focusPick: HotFocusPick?

    // 首页搜索（第二批：搜索栏回到首页）。首页 = 第一个 tab「推荐」，
    // 与网页版 index.html 的首屏一致：搜索栏在热门海报之前。
    // 口径与「我的片单」页那份完全相同：2–30 字、非链接、不含《》，停顿 380ms 才查。
    @State private var query = ""
    @State private var suggestions: [DoubanClient.Suggestion] = []
    @State private var sugLoading = false
    @State private var sugFailed = false
    @State private var sugSeq = 0
    @State private var debounce: Task<Void, Never>?

    /* 第六批第 3 步：搜索接力。豆瓣无结果或请求失败时，接着查已配置的点播源，
     * 结果接进同一块结果区并标明「来自点播源」。豆瓣有结果时不追加。 */
    @ObservedObject private var vodSources = VodSourceStore.shared
    @State private var vodSuggestions: [VodMergedItem] = []
    @State private var vodSearching = false
    @FocusState private var searchFocused: Bool

    enum ViewState: Equatable {
        case idle, loading, ok, failed
    }

    /// 一个板块（电影 / 电视剧）的当前状态：选中的小标题 + 条目 + 三连兜底标记
    struct Section: Identifiable {
        let key: String
        let title: String
        let tabs: [DoubanClient.Tab]
        var tab: String
        var items: [DoubanClient.HotItem]
        var pool: [DoubanClient.HotItem]   // 洗过顺序的完整过线池子，「展开更多」切它
        var more: Bool
        var loading: Bool
        var failed: Bool
        var stale: Bool
        var id: String { key }

        var canMore: Bool { pool.count > HotView.shown }
    }

    struct ReviewRow: Identifiable {
        let id: String
        let title: String
        let rate: String
        let kind: String
        var open: Bool
        var state: LoadState
        var comments: [DoubanClient.Comment]

        enum LoadState { case idle, loading, ok, fail, none }

        var preview: String { comments.first?.text ?? "" }
    }

    /// 收起状态露几条（3 列 × 2 行）—— 与小程序 HOT_SHOWN 一致
    static let shown = 6

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                ScrollView {
                    LazyVStack(spacing: 12) {
                        searchBar

                        /* 有搜索候选时只显示候选：与「我的片单」页同一行为，
                         * 避免热搜结果和热门海报同时占屏、用户不知道该点哪个。 */
                        if !suggestions.isEmpty {
                            suggestionList
                        } else if !vodSuggestions.isEmpty {
                            vodRelayList
                        } else if vodSearching && searchActive {
                            vodRelayLoading
                        } else if sugFailed && searchActive {
                            searchFailed
                        } else {
                            homeHero
                            if viewState == .failed {
                                failedBanner
                            }
                            ForEach($sections) { $sec in
                                sectionCard($sec)
                            }
                            if !reviews.isEmpty {
                                reviewsCard
                            }
                            footerNote
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                }
                .refreshable { await refresh(force: true) }
            }
            .navigationTitle("推荐")
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .task {
                guard !didBootstrap else { return }
                didBootstrap = true
                bootstrap()
            }
        }
    }

    // MARK: - 首页 hero：倒计时 + 近期热点（第六批第 4 步）

    /* 特效方案（本 PR 先给方案 + 截图，等 wan 拍板再定稿）：
     *   1. hero 卡背景 = 虚化的海报墙（只取热门池前 4 张）+ 黑红渐变压暗，静态，不循环动画；
     *   2. 入场只用一次 0.45s 淡入 + 8pt 上移，之后这块不再动；
     *   3. 倒计时数字用 contentTransition(.numericText()) 随秒换数字，不做扫光 / 流光。
     * 三条都为了守住红线：不拖慢首页加载、不遮挡内容、不影响搜索与网格操作。
     * 秒级刷新只包在 TimelineView 里 —— 重绘范围就是倒计时这几个字，不惊动整页。 */

    /// 热点取「最近热门电影」这一板块**已经拉到**的池子前 8 条：不新引接口、不另写榜单。
    /// bootstrap 会先用缓存把池子铺上，所以冷启动也有内容，不会空一块。
    private var heroHot: [DoubanClient.HotItem] {
        guard let movie = sections.first(where: { $0.key == "movie" }) else { return [] }
        return Array(movie.pool.prefix(8))
    }

    /// hero 整体：倒计时卡 + 近期热点条。倒计时到点隐藏；热点没数据时整块不占位。
    @ViewBuilder
    private var homeHero: some View {
        if MarvelCountdown.remaining() != nil || focusPick != nil {
            VStack(spacing: 10) {
                countdownCard
                if let pick = focusPick { hotFocusCard(pick) }
            }
            .opacity(heroIn ? 1 : 0)
            .offset(y: heroIn ? 0 : 8)
            .onAppear {
                syncFocusPick()          // 跨周后第一次进首页顺手换一部
                guard !heroIn else { return }
                withAnimation(.easeOut(duration: 0.45)) { heroIn = true }
            }
        }
    }

    /// 倒计时卡。到点后 MarvelCountdown.remaining 返回 nil，整块不渲染（规则见 MarvelCountdown 注释）。
    private var countdownCard: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            if let left = MarvelCountdown.remaining(now: ctx.date) {
                ZStack(alignment: .bottomLeading) {
                    heroBackdrop
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 6) {
                            Text("漫威主线")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.red)
                                .clipShape(Capsule())
                            Text(MarvelCountdown.releaseText)
                                .font(.system(size: 10))
                                .foregroundColor(.white.opacity(0.75))
                            Spacer(minLength: 0)
                        }

                        Text(MarvelCountdown.title)
                            .font(.system(size: 21, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)

                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("距上映")
                                .font(.system(size: 10))
                                .foregroundColor(.white.opacity(0.7))
                            Text("\(left.days)")
                                .font(.system(size: 27, weight: .heavy, design: .rounded))
                                .foregroundColor(.white)
                                .monospacedDigit()
                                .contentTransition(.numericText())
                            Text("天")
                                .font(.system(size: 10))
                                .foregroundColor(.white.opacity(0.7))
                            Text(String(format: "%02d:%02d:%02d", left.hours, left.minutes, left.seconds))
                                .font(.system(size: 19, weight: .semibold, design: .rounded))
                                .foregroundColor(.white)
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .padding(.leading, 2)
                            Spacer(minLength: 0)
                        }
                    }
                    .padding(14)
                }
                .frame(height: 172)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("home-countdown")
            }
        }
    }

    /// 虚化海报墙 + 渐变压暗。图只加载小档、只管背景，失败就留渐变色，不重试不占位。
    private var heroBackdrop: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.17, green: 0.05, blue: 0.07),
                                    Color(red: 0.07, green: 0.08, blue: 0.11)],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
            if !heroHot.isEmpty {
                HStack(spacing: 5) {
                    ForEach(heroHot.prefix(4)) { it in
                        HeroWallTile(url: it.coverSmall.isEmpty ? it.cover : it.coverSmall)
                            .frame(width: 60)
                            .frame(maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, -16)
                .blur(radius: 6)
                .opacity(0.55)
                .clipped()
            }
            // 压暗左侧，保证片名和倒计时数字在任何海报上都读得清
            LinearGradient(colors: [Color.black.opacity(0.88),
                                    Color.black.opacity(0.56),
                                    Color.black.opacity(0.28)],
                           startPoint: .leading, endPoint: .trailing)
        }
    }

    /// 本周焦点：只放一部片（wan 2026-12-03 拍板），取 HotFocus 钉住的周内那一部。
    /// 整卡可点，与网格同一条详情路径；下方热门网格照旧，不重复展示。
    private func hotFocusCard(_ pick: HotFocusPick) -> some View {
        let item = DoubanClient.HotItem(id: pick.id, title: pick.title, rate: pick.rate,
                                        cover: pick.cover, coverSmall: pick.coverSmall,
                                        kind: pick.kind, type: pick.type)
        let l = land(for: item)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("近期热点")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.text)
                Text("每周一换 · 豆瓣热门")
                    .font(.system(size: 10))
                    .foregroundColor(Theme.dim)
                Spacer(minLength: 0)
            }
            NavigationLink {
                detail(for: item, landed: l)
            } label: {
                HStack(spacing: 12) {
                    HeroWallTile(url: pick.coverSmall.isEmpty ? pick.cover : pick.coverSmall)
                        .frame(width: 84, height: 126)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(pick.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(Theme.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 6) {
                            Text("豆瓣")
                                .font(.system(size: 10))
                                .foregroundColor(Theme.dim)
                            Text(pick.rate.isEmpty ? "—" : RateText.one(pick.rate))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(Theme.orange)
                                .monospacedDigit()
                            Text(pick.kind)
                                .font(.system(size: 10))
                                .foregroundColor(Theme.dim)
                        }
                        Text("本周焦点 · 点开看详情")
                            .font(.system(size: 10))
                            .foregroundColor(Theme.dim)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.dim)
                }
                .padding(10)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityIdentifier("home-hot-focus")
    }

    /// 把「本周焦点」与当前热门池对齐：周内读缓存不换；跨周才挑新的。
    /// bootstrap 与每次刷新后各调一次，池子空时什么都不做。
    private func syncFocusPick() {
        guard let movie = sections.first(where: { $0.key == "movie" }) else { return }
        focusPick = HotFocus.pick(from: movie.pool)
    }
    // MARK: - 首页搜索

    /// 与「我的片单」页同款搜索框：点推荐进详情，详情里可加入我的片单。
    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundColor(Theme.dim)
            TextField("搜片名，加入我的片单", text: $query)
                .font(.system(size: 14))
                .foregroundColor(Theme.text)
                .focused($searchFocused)
                // UI 截图测试定位用；不改任何行为
                .accessibilityIdentifier("home-search-field")
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onChange(of: query) { _, v in scheduleSuggest(v) }
                .onSubmit { scheduleSuggest(query, immediate: true) }
            if sugLoading || vodSearching {
                ProgressView().scaleEffect(0.6).tint(Theme.dim)
            } else if !query.isEmpty {
                Button {
                    query = ""
                    suggestions = []
                    vodSuggestions = []
                    vodSearching = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundColor(Theme.dim)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.card)
        .clipShape(Capsule())
    }

    /// 与「我的片单」页同一套搜索红线：2–30 字、不是链接、不含「《」。
    private var searchActive: Bool {
        let t = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count >= 2 && t.count <= 30
            && !t.lowercased().hasPrefix("http") && !t.contains("《")
    }

    /* 触发条件不变，只把停顿从 380ms 压到 300ms（「边输入边出结果」的手感）；
     * 真正的请求节流在 DoubanClient（全局 400ms 串行间隔）。 */
    private func scheduleSuggest(_ raw: String, immediate: Bool = false) {
        debounce?.cancel()
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2, t.count <= 30, !t.lowercased().hasPrefix("http"),
              !t.contains("《") else {
            suggestions = []
            vodSuggestions = []
            vodSearching = false
            sugFailed = false
            sugLoading = false
            return
        }
        debounce = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 300_000_000)
                if Task.isCancelled { return }
            }
            await fetchSuggest(t)
        }
    }

    private func fetchSuggest(_ q: String) async {
        sugSeq += 1
        let seq = sugSeq
        await MainActor.run { sugLoading = true }
        do {
            let list = try await DoubanClient.shared.suggest(q)
            guard seq == sugSeq else { return }   // 旧请求的结果不得覆盖新关键词
            await MainActor.run {
                suggestions = list; sugLoading = false; sugFailed = false
                // 豆瓣有结果 → 不追加点播结果（第六批第 3 步口径）
                if !list.isEmpty { vodSuggestions = [] }
            }
            if list.isEmpty { await relayVod(q, seq: seq) }
        } catch {
            guard seq == sugSeq else { return }
            // 失败不再静默收起：给出重试入口，也不演成「这部片不存在」
            await MainActor.run { suggestions = []; sugLoading = false; sugFailed = true }
            // 豆瓣请求失败/超时 → 接着查点播源，结果接进同一个结果区
            await relayVod(q, seq: seq)
        }
    }

    /// 搜索接力：豆瓣无结果或失败时，用同一关键词逐源查已配置的点播源，
    /// 跨源合并（VodMerge）后接进首页结果区。没配源就什么都不做，不弹空卡片。
    private func relayVod(_ q: String, seq: Int) async {
        let sources = VodSourceStore.shared.sources
        guard !sources.isEmpty else { return }
        await MainActor.run {
            guard seq == sugSeq else { return }
            vodSearching = true
            vodSuggestions = []
        }
        var raw: [VodItem] = []
        for s in sources {
            if Task.isCancelled { break }
            if let items = try? await VodClient.shared.search(source: s, title: q) {
                raw.append(contentsOf: items)
            }
            let merged = VodMerge.merge(raw)
            await MainActor.run {
                guard seq == sugSeq else { return }
                vodSuggestions = merged
            }
        }
        await MainActor.run {
            guard seq == sugSeq else { return }
            vodSearching = false
        }
    }

    /// 搜索失败的重试入口（不白屏、不假装没结果）。
    private var searchFailed: some View {
        Button {
            scheduleSuggest(query, immediate: true)
        } label: {
            VStack(spacing: 5) {
                Text("搜索没连上")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.text)
                Text("点此重试。豆瓣搜索接口可能限流，隔几秒再试也行。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("search-failed")
    }

    private var suggestionList: some View {
        VStack(spacing: 0) {
            ForEach(suggestions) { s in
                NavigationLink {
                    HomeDetailView(suggestion: s)
                } label: {
                    HStack(spacing: 10) {
                        PosterView(path: s.cover, height: 54, corner: 5)
                            .frame(width: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(Theme.text)
                                .lineLimit(1)
                            Text([s.year, s.isSeries ? "剧集" : "电影"].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.system(size: 10))
                                .foregroundColor(Theme.dim)
                        }
                        Spacer()
                        if watchlist.contains(doubanId: s.id) || watchlist.contains(title: s.title) {
                            Text("已在片单").font(.system(size: 10)).foregroundColor(Theme.dim)
                        } else {
                            Text("＋ 加入").font(.system(size: 10, weight: .medium)).foregroundColor(Theme.red)
                        }
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if s.id != suggestions.last?.id { Divider().background(Theme.line) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        // 截图测试定位用；不改任何行为
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search-suggestions")
    }

    /// 搜索接力的结果：与豆瓣候选同一块区域，但明确标「来自点播源」；
    /// 点开是点播条目详情（可播放、可加入我的片单）。
    private var vodRelayList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text("来自点播源")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.red)
                Text(sugFailed ? "豆瓣搜索没连上，下面是点播源的直查结果"
                               : "豆瓣没有结果，下面是点播源的直查结果")
                    .font(.system(size: 10))
                    .foregroundColor(Theme.dim)
                Spacer()
            }
            .padding(.bottom, 6)

            ForEach(vodSuggestions) { m in
                NavigationLink {
                    VodItemDetailView(merged: m)
                } label: {
                    HStack(spacing: 10) {
                        PosterView(path: m.pic, height: 54, corner: 5)
                            .frame(width: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.name)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(Theme.text)
                                .lineLimit(1)
                            Text([m.year, "\(m.items.count) 个源"].filter { !$0.isEmpty }
                                    .joined(separator: " · "))
                                .font(.system(size: 10))
                                .foregroundColor(Theme.dim)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text("播放")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(Theme.red)
                    }
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if m.id != vodSuggestions.last?.id { Divider().background(Theme.line) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        // 截图测试定位用；不改任何行为
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vod-search-results")
    }

    private var vodRelayLoading: some View {
        HStack(spacing: 8) {
            ProgressView().scaleEffect(0.7).tint(Theme.dim)
            Text("豆瓣没有结果，正在查 \(vodSources.sources.count) 个点播源…")
                .font(.system(size: 11))
                .foregroundColor(Theme.dim)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 首次进入

    /// 先读缓存立刻显示，再拉网络。缓存里的池子直接铺满（不闪加载）。
    private func bootstrap() {
        sections = DoubanClient.rows.map { r in
            Section(key: r.key, title: r.title, tabs: r.tabs,
                    tab: r.tabs.first?.key ?? "hot", items: [], pool: [],
                    more: false, loading: true, failed: false, stale: false)
        }
        if let cache = HotCache.load() {
            for i in sections.indices {
                let k = sections[i].key + ":" + sections[i].tab
                if let pool = cache.pools[k], !pool.isEmpty {
                    sections[i].pool = pool
                    sections[i].items = Array(pool.prefix(Self.shown))
                    sections[i].loading = false
                }
            }
            viewState = .ok
            atText = "上次 " + HotCache.hhmm(cache.at)
        } else {
            viewState = .loading
        }
        syncFocusPick()
        Task { await refresh(force: true) }
    }

    // MARK: - 拉取

    private func refresh(force: Bool) async {
        if viewState == .loading || sections.isEmpty {
            viewState = sections.isEmpty ? .loading : viewState
        }
        lastPull = Date()
        var anyOK = false
        var anyItems = sections.contains { !$0.items.isEmpty }

        await withTaskGroup(of: (String, Result<[DoubanClient.HotItem], Error>).self) { group in
            for sec in sections {
                let key = sec.key
                let tab = sec.tab
                group.addTask {
                    do {
                        let items = try await DoubanClient.shared.hotExplore(rowKey: key, tabKey: tab)
                        return (key, .success(items))
                    } catch {
                        return (key, .failure(error))
                    }
                }
            }
            for await (key, result) in group {
                guard let i = sections.firstIndex(where: { $0.key == key }) else { continue }
                switch result {
                case .success(let items):
                    anyOK = true
                    apply(items, to: i)
                case .failure:
                    if sections[i].items.isEmpty {
                        sections[i].failed = true
                        sections[i].stale = false
                    } else {
                        // 有旧内容就留着，只标 stale —— 一次网络抖动不该抹掉用户能看的东西
                        sections[i].failed = false
                        sections[i].stale = true
                        anyItems = true
                    }
                }
                sections[i].loading = false
            }
        }

        // 成功的池子写缓存；失败的板块不进缓存（否则下次冷启动会把「没拉到」当「上次就是这些」）
        var pools: [String: [DoubanClient.HotItem]] = [:]
        for s in sections where !s.items.isEmpty {
            pools[s.key + ":" + s.tab] = s.pool
        }
        if anyOK { HotCache.save(pools) }
        syncFocusPick()

        viewState = (anyOK || anyItems) ? .ok : .failed
        // 「更新于 HH:MM」只在**真拉到新数据**时写；否则会把「没拉到」演成「刚更新过」
        if anyOK {
            atText = "更新于 " + HotCache.hhmm(Date())
        }
        prefetchReviews()
    }

    /// 一个板块拿到新池子：过 7.5 → 洗牌 → 存展示顺序 → 露前 6 条
    private func apply(_ raw: [DoubanClient.HotItem], to index: Int) {
        let eligible = raw.filter { (Double($0.rate) ?? 0) >= 7.5 }
        let shuffled = eligible.shuffled()
        sections[index].pool = shuffled
        sections[index].items = Array(shuffled.prefix(Self.shown))
        sections[index].more = false
        sections[index].failed = false
        sections[index].stale = false
        sections[index].loading = false
    }

    // MARK: - 板块卡

    @ViewBuilder
    private func sectionCard(_ sec: Binding<Section>) -> some View {
        let s = sec.wrappedValue
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(s.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.text)
                Spacer()
                if !atText.isEmpty {
                    Button { Task { await refresh(force: true) } } label: {
                        Text(atText)
                            .font(.system(size: 10))
                            .foregroundColor(Theme.dim)
                    }
                    .buttonStyle(.plain)
                    .disabled(s.loading)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(s.tabs, id: \.key) { t in
                        Button {
                            switchTab(section: s.key, tab: t.key)
                        } label: {
                            Text(t.label)
                                .font(.system(size: 11, weight: t.key == s.tab ? .semibold : .regular))
                                .foregroundColor(t.key == s.tab ? Color.white : Theme.sub)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(t.key == s.tab ? Theme.red : Theme.cardHi)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(s.loading)
                    }
                }
            }

            // 三连判断的顺序不能换：loading → failed → 真空
            if s.loading && s.items.isEmpty {
                hint("正在加载…", color: Theme.dim) {}
            } else if s.failed {
                hint("这个板块没拉到内容 · 点此重试", color: Theme.red) {
                    Task { await retrySection(s.key) }
                }
            } else if s.items.isEmpty {
                hint("这个小标题下暂时没有 7.5 分以上的", color: Theme.dim) {}
            } else {
                if s.stale {
                    hint("没拉到最新的 · 显示上次结果（点此重试）", color: Theme.orange) {
                        Task { await retrySection(s.key) }
                    }
                }
                grid(s)
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func hint(_ text: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 11))
                .foregroundColor(color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func grid(_ s: Section) -> some View {
        VStack(spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 10) {
                ForEach(s.items) { it in
                    let l = land(for: it)
                    /* 每一张热片卡都必须可点：原来只有匹配到本地清单的条目才包
                     * NavigationLink，其余直接渲染 HotCard —— 点剧照毫无反应，
                     * 这正是 p2 真机反馈的那个 bug（详见 PR 正文的根因）。 */
                    NavigationLink {
                        detail(for: it, landed: l)
                    } label: {
                        HotCard(item: it, land: l)
                    }
                    .buttonStyle(.plain)
                }
            }
            if s.canMore {
                Button {
                    toggleMore(s.key)
                } label: {
                    Text(s.more ? "收起" : "展开更多（\(s.pool.count) 部）")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.sub)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var failedBanner: some View {
        Button {
            Task { await refresh(force: true) }
        } label: {
            VStack(spacing: 5) {
                Text("热门没连上")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.text)
                Text("检查网络后点此重试。豆瓣接口可能限流，隔一两分钟再试也行。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var footerNote: some View {
        Text("热门与短评来自豆瓣公开接口，与豆瓣无官方关联；评分仅供参考。拉不到时会显示上次结果或重试入口。")
            .font(.system(size: 10))
            .foregroundColor(Theme.dim)
            .padding(.top, 4)
    }

    // MARK: - 交互

    private func switchTab(section key: String, tab: String) {
        guard let i = sections.firstIndex(where: { $0.key == key }) else { return }
        guard sections[i].tab != tab, !sections[i].loading else { return }
        sections[i].tab = tab
        sections[i].items = []
        sections[i].pool = []
        sections[i].failed = false
        sections[i].stale = false
        sections[i].more = false
        sections[i].loading = true
        Task { await retrySection(key) }
    }

    /// 单板块重拉（切小标题 / 点重试共用）
    private func retrySection(_ key: String) async {
        guard let i = sections.firstIndex(where: { $0.key == key }) else { return }
        let tab = sections[i].tab
        do {
            let items = try await DoubanClient.shared.hotExplore(rowKey: key, tabKey: tab)
            guard sections[i].tab == tab else { return }
            apply(items, to: i)
            var pools: [String: [DoubanClient.HotItem]] = [:]
            for s in sections where !s.items.isEmpty { pools[s.key + ":" + s.tab] = s.pool }
            HotCache.save(pools)
            if viewState == .failed { viewState = .ok }
        } catch {
            guard sections[i].tab == tab else { return }
            sections[i].loading = false
            if sections[i].items.isEmpty {
                sections[i].failed = true
            } else {
                sections[i].stale = true
            }
        }
        prefetchReviews()
    }

    private func toggleMore(_ key: String) {
        guard let i = sections.firstIndex(where: { $0.key == key }) else { return }
        sections[i].more.toggle()
        let n = sections[i].more ? sections[i].pool.count : Self.shown
        sections[i].items = Array(sections[i].pool.prefix(n))
    }

    // MARK: - 与本地清单的对应

    struct Landed {
        let listKey: String?
        let itemId: String?
        let done: Bool
    }

    /// 热门条目 → 本地条目：按**片名**匹配（热门池没有本地 id）。
    /// 匹配口径与小程序 Resolve.normKey 同一思路：去标点空格、去年份、小写。
    func land(for hot: DoubanClient.HotItem) -> Landed {
        let k = MatchKey.norm(hot.title)
        for list in store.lists {
            for item in list.items where item.matchKey == k {
                return Landed(listKey: list.key, itemId: item.id, done: progress.isDone(list.key, item.id))
            }
        }
        return Landed(listKey: nil, itemId: nil, done: false)
    }

    /// 热片卡的目的地：匹配到本地清单的走本地条目（可打卡、可加入我的片单），
    /// 没匹配到的把 HotItem 包成 Suggestion 走豆瓣详情（同样可加入我的片单）。
    /// 两条路都是 HomeDetailView，不再出现「点了没反应」的卡片。
    @ViewBuilder
    private func detail(for hot: DoubanClient.HotItem, landed: Landed) -> some View {
        if let key = landed.listKey, let id = landed.itemId, let item = store.item(id) {
            HomeDetailView(item: item, listKey: key)
        } else {
            HomeDetailView(suggestion: Self.suggestion(for: hot))
        }
    }

    /// 热门池只给了 id / 片名 / 封面 / 形态；详情页需要的那几项按同一口径补空，
    /// 真正的年份、简介、片长由详情页再向豆瓣取（取不到就不显示，不编）。
    private static func suggestion(for hot: DoubanClient.HotItem) -> DoubanClient.Suggestion {
        DoubanClient.Suggestion(
            id: hot.id,
            title: hot.title,
            subTitle: "",
            year: "",
            type: hot.kind == "电影" ? "movie" : "tv",
            cover: hot.cover,
            episode: 0)
    }

    static func normKey(_ raw: String) -> String { MatchKey.norm(raw) }


    // MARK: - 热评

    private var reviewsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("热评")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Theme.text)
            ForEach($reviews) { $r in
                reviewRow($r)
            }
            Text("短评来自豆瓣公开接口；取不到的行会写明「短评没取到」，不会演成「这部片没有短评」。")
                .font(.system(size: 10))
                .foregroundColor(Theme.dim)
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func reviewRow(_ r: Binding<ReviewRow>) -> some View {
        let row = r.wrappedValue
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(row.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                Text("豆瓣 \(row.rate.isEmpty ? "—" : RateText.one(row.rate))")
                    .font(.system(size: 10))
                    .foregroundColor(Theme.sub)
                    .monospacedDigit()
                Spacer()
                if row.state != .loading {
                    Button {
                        r.wrappedValue.open.toggle()
                    } label: {
                        Text(row.open ? "收起" : "展开")
                            .font(.system(size: 10))
                            .foregroundColor(Theme.red)
                    }
                    .buttonStyle(.plain)
                }
            }
            switch row.state {
            case .loading, .idle:
                Text("短评加载中…").font(.system(size: 10)).foregroundColor(Theme.dim)
            case .fail:
                Text("短评没取到").font(.system(size: 10)).foregroundColor(Theme.orange)
            case .none:
                Text("这部还没有短评").font(.system(size: 10)).foregroundColor(Theme.dim)
            case .ok:
                if row.open {
                    ForEach(row.comments.prefix(10)) { c in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.text)
                                .font(.system(size: 11))
                                .foregroundColor(Theme.sub)
                                .fixedSize(horizontal: false, vertical: true)
                            if !c.author.isEmpty {
                                Text("— " + c.author)
                                    .font(.system(size: 9))
                                    .foregroundColor(Theme.dim)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } else {
                    Text(row.preview)
                        .font(.system(size: 11))
                        .foregroundColor(Theme.sub)
                        .lineLimit(2)
                }
            }
        }
        .padding(.vertical, 5)
        Divider().background(Theme.line)
    }

    /// 热评的影片列表取「电影板块当前池子」的前 6 条（同一批数据，0 额外请求）——
    /// 与小程序 rebuildReviews 同一做法。
    private func prefetchReviews() {
        guard let movie = sections.first(where: { $0.key == "movie" }), !movie.pool.isEmpty else {
            reviews = []
            return
        }
        reviewSeq += 1
        let seq = reviewSeq
        let prev = Dictionary(uniqueKeysWithValues: reviews.map { ($0.id, $0) })
        var rows: [ReviewRow] = movie.pool.prefix(6).map { it in
            let keep = prev[it.id]
            return ReviewRow(id: it.id, title: it.title, rate: it.rate, kind: it.kind,
                             open: keep?.open ?? false,
                             state: keep?.state ?? .idle,
                             comments: keep?.comments ?? [])
        }
        reviews = rows

        // 逐条顺序取（不是并发）：并发最容易撞限流，而第一行是用户最先看的
        Task {
            for idx in rows.indices where rows[idx].state == .idle {
                if seq != reviewSeq { return }
                rows[idx].state = .loading
                reviews = rows
                do {
                    let list = try await DoubanClient.shared.comments(movieId: rows[idx].id, count: 20)
                    guard seq == reviewSeq else { return }
                    if let j = reviews.firstIndex(where: { $0.id == rows[idx].id }) {
                        reviews[j].comments = list
                        reviews[j].state = list.isEmpty ? .none : .ok
                    }
                    rows[idx].comments = list
                    rows[idx].state = list.isEmpty ? .none : .ok
                } catch {
                    guard seq == reviewSeq else { return }
                    if let j = reviews.firstIndex(where: { $0.id == rows[idx].id }) {
                        reviews[j].state = .fail
                    }
                    rows[idx].state = .fail
                }
            }
        }
    }
}

/* 热门卡片：海报 + 片名 + 豆瓣分。
 *
 * 封面两级兜底（与小程序 onHotImgErr 同一策略）：主档 m_ratio_poster 失败 → 换
 * s_ratio_poster 一次 → 再失败换首字块。豆瓣图片 CDN 在高频请求下会整站 418，
 * 换个小档重试远比直接破图划算；只降一档，避免来回换 src 空转。
 * 能对应到本地清单条目时右上角打勾；整张卡都可点进影片详情（本地条目 / 豆瓣详情两条路）。
 */
private struct HotCard: View {
    let item: DoubanClient.HotItem
    let land: HotView.Landed

    @State private var phase: Int = 0        // 0 = 主档，1 = 小档，2 = 首字块
    @State private var image: UIImage?

    private var url: String { phase == 0 ? item.cover : item.coverSmall }

    /* 网格卡片槽的比例：竖版海报 2:3（宽:高）。
     *
     * 第三批把网格改成 aspect fill 后，槽还是近方形（约 123×112），竖海报按 fill 要放大到
     * 宽度对齐，上下各被切掉一条 —— wan 真机截图里海报底部的片名就是这样被切掉的。
     * 这里把**槽本身**改成 2:3，海报按 fill 正好铺满：不留暗边，也不再切关键画面。
     * 数据里的封面是 270×399（≈0.677），2:3 = 0.667，只差约 1.5% 高度，肉眼不可见。
     * 只改推荐页网格（HotCard）；详情 / 清单 / 专题的剧照仍走 PosterView 的 fit。 */
    static let posterRatio: CGFloat = 2.0 / 3.0

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.cardHi)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else if phase >= 2 || url.isEmpty {
                    Text(String(item.title.prefix(1)))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(Theme.dim)
                }
            }
            .aspectRatio(Self.posterRatio, contentMode: .fit)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if land.done {
                    Text("✓")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white)
                        .padding(3)
                        .background(Theme.red)
                        .clipShape(Circle())
                        .padding(4)
                }
            }
            .task(id: url) { await load() }

            Text(item.title)
                .font(.system(size: 10))
                .foregroundColor(land.done ? Theme.dim : Theme.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            Text(item.rate.isEmpty ? "—" : RateText.one(item.rate))
                .font(.system(size: 9))
                .foregroundColor(Theme.sub)
                .monospacedDigit()
        }
        .contentShape(Rectangle())
    }

    private func load() async {
        guard !url.isEmpty else { phase = 2; return }
        guard let u = URL(string: url) else { phase = 2; return }
        var req = URLRequest(url: u)
        // 豆瓣图床对空 Referer 会 418，带上来源站
        req.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                     forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let img = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
            image = img
        } catch {
            // 主档失败 → 小档重试一次；小档也失败 → 首字块（不再空转）
            if phase == 0 { phase = 1 } else { phase = 2; image = nil }
        }
    }
}

/* hero 背景墙的一小块：只当背景，不参与点击。
 * 先看 PosterCache 里有没有（搜索 / 片单用过的同一张图），没有再拉小档一次；
 * 失败就保持底色 —— 背景图丢了不影响任何功能，也不该重试。 */
private struct HeroWallTile: View {
    let url: String
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Theme.cardHi)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
        }
        .clipped()
        .task(id: url) {
            guard !url.isEmpty else { return }
            if let hit = PosterCache.shared.remoteImage(url) { image = hit; return }
            guard let u = URL(string: url) else { return }
            var req = URLRequest(url: u)
            // 豆瓣图床对空 Referer 会 418，与 HotCard 同一套头
            req.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                         forHTTPHeaderField: "User-Agent")
            req.cachePolicy = .returnCacheDataElseLoad
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let img = UIImage(data: data) else { return }
            PosterCache.shared.setRemoteImage(url, img)
            image = img
        }
    }
}