import Foundation
import SwiftUI
import AVKit

/* 影片详情页 —— 对应网页版点开一部片的那张卡 + 「加入我的片单」动作。
 *
 * 两种来源：
 *   · 本地清单里的条目（首页卡片点进来）：片名/年份/评分/片长/必看选看/为什么值得看，
 *     顶部有打卡按钮；
 *   · 搜索候选（豆瓣 suggest 点进来）：片名/年份/类型 + 「加入我的片单」按钮，
 *     加入后可再点一次取消。
 *
 * 网页版的详情口径（updatePreview 那段）：片名、年份、豆瓣分、片长、彩蛋，加上「为什么值得看」
 * （小程序 why）。没有简介的条目不编一段 —— 源数据 337 条里 intro 全为空，界面上就不出这一段。
 */
struct HomeDetailView: View {
    /// 本地条目（二选一，另一路是 suggestion）
    var item: Item?
    var listKey: String?
    var suggestion: DoubanClient.Suggestion?

    @ObservedObject private var progress = ProgressStore.shared
    @ObservedObject private var watchlist = WatchlistStore.shared
    @ObservedObject private var vodSources = VodSourceStore.shared
    /// 第七批第 6 步：只看「看到哪儿」（本地键 native_play_marks_v1，不进存档）。
    @ObservedObject private var playMarks = PlayProgressStore.shared

    /// 详情（封面/简介/片长/类型）—— 搜索候选那条路要联网取；本地条目已有全部字段。
    /// 取不到就保持 nil，界面不留空白段、也不假装「暂无简介」是数据结论。
    @State private var detail: DoubanClient.Detail?
    @State private var detailLoading = false

    /// 逐集面板：当前选的季（nil = 自动落在第一个没看完的季）与一次性提示。
    @State private var pickedSeason: Int?
    @State private var epNotice = ""

    /// 点播：逐源查询结果、当前源/条目/线路、播放目标与错误提示。
    @State private var playback: [SourcePlayback] = []
    @State private var playbackLoading = false
    @State private var playbackQueried = false
    /// 修复四：失败源默认折叠，只显示一行汇总；用户点「明细」才展开。
    @State private var showFailureDetail = false
    /// M7：加载中又点了强制刷新，不能丢；当前这轮结束后补跑一次。
    @State private var pendingForceReload = false
    @State private var selectedSourceId: String?
    @State private var selectedVodId: String?
    @State private var selectedLine = 0
    @State private var playTarget: PlayTarget?
    @State private var playError = ""
    /// 双渠道：本次播放来自哪个渠道（续播时按记录优先回原渠道）。
    @State private var playingChannel: VodChannel = .regular
    /// B2：选区集前按源 + vodId 调 detail；详情成功前不直接拿列表 lines 当最终结果。
    /// 注意：上面 `detailLoading` 是豆瓣详情（DoubanClient.Detail）的加载态，这里是点播详情，
    /// 语义不同，必须分开命名，否则 Swift 会报 invalid redeclaration。
    @State private var detailItem: VodItem?
    @State private var vodDetailLoading = false
    @State private var detailError = ""
    @State private var resolvingEpisode = false
    /* iPad 适配（2026-12-19）：宽屏走双栏（左信息右选集），手机仍是原来的单栏顺序。 */
    @State private var pageWidth: CGFloat = 0

    private struct SourcePlayback: Identifiable {
        let source: VodSource
        let candidates: [VodItem]
        let error: String?
        var id: String { source.id }
    }

    /// 双渠道分组：同一部片在两个渠道的结果分开列，不合并。
    private struct ChannelGroup: Identifiable {
        let channel: VodChannel
        let list: [SourcePlayback]
        var id: String { channel.rawValue }
    }

    /* 播放会话 `PlayTarget`、进度节点 `VodMilestone`、播放页都在 VodPlayback.swift（第六批第 2 步搬出）：
     * 播放页只报「到 90% / 播完」，映射到哪一集、要不要写打卡都在详情页决定。 */

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                Group {
                    if Layout.isWide(pageWidth) { wideBody } else { narrowBody }
                }
                .padding(.horizontal, Layout.hPadding(pageWidth))
                .padding(.top, 8)
                .padding(.bottom, 30)
                .contentColumn()
            }
        }
        .readPageWidth(into: $pageWidth)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard detail == nil, !detailLoading else { return }
            detailLoading = true
            if let s = suggestion {
                detail = await DoubanClient.shared.detail(movieId: s.id)
            } else if let i = item {
                /* 本地条目没有豆瓣 subject id：按片名 + 年份精确匹配再取详情，
                 * 补演员表与类型。匹配不到就保持 nil —— 标题区宁可空着，不贴相似片的数据。 */
                detail = await DoubanClient.shared.detail(title: i.title, year: i.year)
            }
            // 已在片单里的老条目没有季集：拿到详情集数后回填，逐集面板才能用。
            if let e = watchlistEntry, (e.seasons?.isEmpty ?? true), !seasons.isEmpty {
                watchlist.setSeasons(id: e.id, seasons: seasons)
            }
            detailLoading = false
        }
        .task { await queryPlayback(force: false) }
        .task(id: activeCandidateKey) { await loadDetailForActive() }
        .onChange(of: vodSources.sources) { _, _ in
            // 增删改源后回到详情页：重新查一遍，状态不留在旧源上
            Task { await queryPlayback(force: true) }
        }
        .toolbarBackground(Theme.bg, for: .navigationBar)
    }

    /* iPad 适配（2026-12-19）：宽屏双栏，照网页版详情「左海报信息、右选集」的顺序平移。
     * 左侧放信息与动作，右侧放逐集面板与在线播放；手机（<700）仍是改造前的单栏顺序。 */
    private var narrowBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            episodeCard
            playbackCard
            whyBlock
            introBlock
            actionArea
        }
    }

    private var wideBody: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 14) {
                header
                whyBlock
                introBlock
                actionArea
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 14) {
                episodeCard
                playbackCard
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var title: String {
        item?.title ?? suggestion?.title ?? "影片"
    }

    private var coverPath: String {
        if let i = item {
            return i.cover.isEmpty ? (i.coverRemote ?? "") : i.cover
        }
        if let d = detail, !d.cover.isEmpty { return d.cover }
        return suggestion?.cover ?? ""
    }

    private var year: String {
        if let i = item { return i.year }
        if let d = detail, !d.year.isEmpty { return d.year }
        return suggestion?.year ?? ""
    }

    private var typeText: String {
        if let i = item { return i.type }
        guard let s = suggestion else { return "" }
        return s.isSeries ? "剧集" : "电影"
    }

    /// 类型（豆瓣 genres）。本地条目靠精确片名匹配补全；取不到就空着，
    /// 不拿「电影 / 剧集」冒充类型 —— 那是形态，不是类型。
    private var genres: [String] { detail?.genres ?? [] }

    /// 主演（rexxar actors[].name）。本地数据源没有演员表，补全失败就不显示。
    private var actors: [String] { detail?.actors ?? [] }

    /// 季集结构：本地条目用数据里的 seasonList；搜索候选优先用已入片单的结构，
    /// 否则按豆瓣总集数折成一季。
    private var seasons: [[String: Int]] {
        if let i = item {
            // 高优先级：存档里的季集覆盖（小程序在线补全/改过的），与 _seasonsOf 同口径；
            // 其次才是内置数据。
            if let key = listKey, let ov = progress.seasons[key]?[i.id], !ov.isEmpty {
                return ov
            }
            return i.seasonList
        }
        if let e = watchlistEntry, let ss = e.seasons, !ss.isEmpty { return ss }
        let total = max(detail?.episodes ?? 0, suggestion?.episode ?? 0)
        return total > 0 ? [["n": 1, "eps": total]] : []
    }

    private var episodesTotal: Int { SeasonMath.total(seasons) }

    /// 逐集状态的存储位置：本地条目用 (listKey, itemId)；搜索候选必须已在「我的片单」里，
    /// 用那条记录的 id（同一个 mcu_movies_v1）。两样都没有 = 还不能逐集打卡。
    private var episodeContext: (key: String, id: String)? {
        if let i = item, let key = listKey { return (key, i.id) }
        if let e = watchlistEntry { return (WatchlistStore.storageKey, e.id) }
        return nil
    }

    private var episodesWatched: Int {
        guard episodesTotal > 0, let ctx = episodeContext else { return 0 }
        /* 修复 1：整部已看时按总集数显示（派生，不写逐集记录）。 */
        return progress.effectiveEpisodeStats(ctx.key, ctx.id, seasons: seasons).done
    }

    private var seasonList: [(n: Int, eps: Int)] { SeasonMath.norm(seasons) }

    private var currentSeason: Int {
        let ss = seasonList
        guard !ss.isEmpty else { return 0 }
        if let p = pickedSeason, ss.contains(where: { $0.n == p }) { return p }
        guard let ctx = episodeContext else { return ss[0].n }
        let st = progress.effectiveEpisodeStats(ctx.key, ctx.id, seasons: seasons)
        return ss.first { (st.bySeason[$0.n] ?? 0) < $0.eps }?.n ?? ss[0].n
    }

    private var currentSeasonEps: Int { SeasonMath.seasonEps(seasons, currentSeason) }

    private var currentSeasonDone: Int {
        guard let ctx = episodeContext else { return 0 }
        let st = progress.effectiveEpisodeStats(ctx.key, ctx.id, seasons: seasons)
        return st.bySeason[currentSeason] ?? 0
    }

    private var watchlistEntry: WatchlistStore.Entry? {
        guard let s = suggestion else { return nil }
        return watchlist.entries.first {
            (!s.id.isEmpty && $0.doubanId == s.id)
                || MatchKey.norm($0.title) == MatchKey.norm(s.title)
        }
    }

    private var isSeries: Bool {
        if let i = item { return i.isSeries }
        if let s = suggestion { return s.isSeries }
        return false
    }

    private var seasonLine: String {
        // 本地数据里的季节文本（「3 季 · 26 集」）比裸集数信息量大，优先用；
        // 我的片单的占位文本只有「剧集」两个字，没有「集」数，退回「共 N 集」。
        if let i = item, i.seasonsText.contains("集") { return i.seasonsText }
        return episodesTotal > 0 ? "共 \(episodesTotal) 集" : ""
    }

    private var episodePct: Double {
        episodesTotal == 0 ? 0 : min(1, Double(episodesWatched) / Double(episodesTotal))
    }

    private var episodePctInt: Int {
        Int((episodePct * 100).rounded())
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            // 详情页用完整比例显示（与首页要求一致：不裁关键画面）
            PosterView(path: coverPath, height: 168, corner: 10, fit: true)
                .frame(width: 116)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 7) {
                Text(title)
                    .scaledFont(18, weight: .bold)
                    .foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)

                let parts = [year, typeText].filter { !$0.isEmpty }
                if !parts.isEmpty {
                    Text(parts.joined(separator: " · "))
                        .scaledFont(12)
                        .foregroundColor(Theme.sub)
                }

                // 片名下方原来这片空白：填类型与主演（豆瓣详情有才显示，没有不编）。
                if !genres.isEmpty {
                    infoLine("类型", genres.prefix(3).joined(separator: " / "))
                }
                if !actors.isEmpty {
                    infoLine("主演", actors.prefix(4).joined(separator: " / "))
                }
                /* 第五批第 2 步：片长 / 地区 / 彩蛋也从下方信息卡挪到这儿，
                 * 与类型、主演同一列；没有值就不出这一行（不摆「—」占位）。 */
                if !runtimeText.isEmpty {
                    infoLine("片长", runtimeText)
                }
                if !countryText.isEmpty {
                    infoLine("地区", countryText)
                }
                if !stingerText.isEmpty {
                    infoLine("彩蛋", stingerText)
                }
                if !ratingPairs.isEmpty {
                    ratingChips
                }

                if let i = item, !i.en.isEmpty {
                    Text(i.en)
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                        .lineLimit(2)
                }

                if let i = item, !i.tierLabel.isEmpty {
                    Text(i.tierLabel)
                        .scaledFont(11, weight: .medium)
                        .foregroundColor(Theme.redText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.red.opacity(0.14))
                        .clipShape(Capsule())
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// 标题区的一行「标签 + 内容」：类型 / 主演共用，内容最多两行。
    private func infoLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Text(label)
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
                .fixedSize()
            Text(value)
                .scaledFont(11)
                .foregroundColor(Theme.sub)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 元信息（第五批第 2 步：全部并进标题区）

    /// 片长：本地字段优先，其次豆瓣详情。都没有就不出这一行。
    private var runtimeText: String {
        if let m = item?.min { return "\(m) 分钟" }
        if let m = detail?.minutes { return "\(m) 分钟" }
        return ""
    }

    /// 地区：豆瓣详情只给第一产地，与第三批口径一致。
    private var countryText: String {
        guard let c = detail?.countries.first, !c.isEmpty else { return "" }
        return c
    }

    /// 彩蛋数（item.stinger）：0 = 明确无彩蛋，nil = 不知道（不显示）。
    /// 下方信息卡取消后这一项没有丢，仍原样显示，只是换到标题区。
    private var stingerText: String {
        guard let s = item?.stinger else { return "" }
        return s == 0 ? "无片尾彩蛋" : "×\(s)"
    }

    /// 豆瓣 / 烂番茄 / IMDb 三枚分数 chip：只保留有值的项，不摆「—」占位。
    private var ratingPairs: [(String, String)] {
        ["豆瓣", "烂番茄", "IMDb"].enumerated().compactMap { idx, name -> (String, String)? in
            let v: String
            switch idx {
            case 0: v = item?.d ?? (detail?.rating ?? "")
            case 1: v = item?.r ?? ""
            default: v = item?.i ?? ""
            }
            guard !v.isEmpty else { return nil }
            /* 烂番茄是百分比（92 = 92%），补成 92.0 反而像另一个数，保持原样；
             * 豆瓣 / IMDb 是 10 分制，统一一位小数。 */
            return (name, idx == 1 ? v : RateText.one(v))
        }
    }

    private var ratingChips: some View {
        HStack(spacing: 6) {
            ForEach(ratingPairs, id: \.0) { kv in
                Text("\(kv.0) \(kv.1)")
                    .scaledFont(11, weight: .medium)
                    .foregroundColor(Theme.text)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Theme.cardHi)
                    .clipShape(Capsule())
            }
        }
    }

    // MARK: - 剧集进度 / 逐集打卡

    /// 剧集：总集数 + 已看/总集数 + 逐集面板。
    /// 语义对齐小程序 pages/list 的 onToggleEp（实现见 ProgressStore.toggleEpisode）：
    /// 点第 N 集 → 补齐本季 1..N-1 与更早的整季；取消只退被点的那一集。
    ///
    /// 第五批第 3 步：原来整张卡用 `episodesTotal > 0` 当渲染条件，凡是集数没取到
    /// （豆瓣详情失败、未加入片单的搜索条目）整块消失 —— 真机看到的就是「剧集没有集数」。
    /// 现在只要 isSeries 就出卡：「总集数未取到」如实说；有集数时「逐集打卡」单独成标题，
    /// 不再藏在进度条下面让人以为没有面板。
    @ViewBuilder
    private var episodeCard: some View {
        if isSeries {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline) {
                    Text("剧集进度")
                        .scaledFont(12, weight: .semibold)
                        .foregroundColor(Theme.text)
                    Spacer()
                    if episodesTotal > 0 {
                        Text("已看 \(episodesWatched) / \(episodesTotal) 集")
                            .scaledFont(12, weight: .medium)
                            .foregroundColor(Theme.sub)
                            .monospacedDigit()
                    } else {
                        Text("总集数未取到")
                            .scaledFont(12, weight: .medium)
                            .foregroundColor(Theme.orange)
                    }
                }

                if episodesTotal > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.line)
                            Capsule().fill(Theme.red)
                                .frame(width: max(0, geo.size.width * episodePct))
                        }
                    }
                    .frame(height: 4)
                    HStack {
                        Text(seasonLine)
                            .scaledFont(11)
                            .foregroundColor(Theme.dimText)
                        Spacer()
                        Text("\(episodePctInt)%")
                            .scaledFont(11)
                            .foregroundColor(Theme.dimText)
                            .monospacedDigit()
                    }

                    if let ctx = episodeContext {
                        Divider().background(Theme.line)
                        HStack(alignment: .firstTextBaseline) {
                            Text("逐集打卡")
                                .scaledFont(12, weight: .semibold)
                                .foregroundColor(Theme.text)
                            Spacer()
                            Text("点第 N 集自动补齐前面")
                                .scaledFont(11)
                                .foregroundColor(Theme.dimText)
                        }
                        seasonTabs
                        seasonHeader(ctx)
                        if currentSeasonEps > 0 {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6),
                                      spacing: 6) {
                                ForEach(1...currentSeasonEps, id: \.self) { e in
                                    episodeButton(e, ctx: ctx)
                                }
                            }
                        }
                        if !epNotice.isEmpty {
                            Text(epNotice)
                                .scaledFont(11)
                                .foregroundColor(Theme.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Divider().background(Theme.line)
                        // 搜索候选还没加入片单：逐集状态没有落点，先说清入口，不摆假按钮。
                        Text("加入我的片单后可逐集打卡。")
                            .scaledFont(11)
                            .foregroundColor(Theme.dimText)
                    }
                } else {
                    Text("这条没有季集数据，豆瓣详情也没返回集数，暂时算不出已看进度。")
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    /// 多季时才出季切换；单季不占一行。
    @ViewBuilder
    private var seasonTabs: some View {
        if seasonList.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(seasonList, id: \.n) { s in
                        Button {
                            pickedSeason = s.n
                            epNotice = ""
                        } label: {
                            Text("第 \(s.n) 季")
                                .scaledFont(11, weight: currentSeason == s.n ? .semibold : .regular)
                                .foregroundColor(currentSeason == s.n ? .white : Theme.sub)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(currentSeason == s.n ? Theme.red : Theme.cardHi)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// 本季进度 + 本季全看 / 全部取消（与小程序同名操作）。
    private func seasonHeader(_ ctx: (key: String, id: String)) -> some View {
        HStack(spacing: 10) {
            Text((seasonList.count > 1 ? "第 \(currentSeason) 季 " : "")
                 + "\(currentSeasonDone)/\(currentSeasonEps)")
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
                .monospacedDigit()
            Spacer()
            Button {
                progress.setSeason(ctx.key, ctx.id, seasons: seasons,
                                   season: currentSeason, watched: true)
            } label: {
                Text("本季全看")
                    .scaledFont(11, weight: .medium)
                    .foregroundColor(Theme.redText)
            }
            .buttonStyle(.plain)
            Button {
                progress.setSeason(ctx.key, ctx.id, seasons: seasons,
                                   season: currentSeason, watched: false)
            } label: {
                Text("全部取消")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
            }
            .buttonStyle(.plain)
        }
    }

    private func episodeButton(_ e: Int, ctx: (key: String, id: String)) -> some View {
        let done = progress.isEpisodeDone(ctx.key, ctx.id, season: currentSeason, episode: e)
        return Button {
            let hidden = progress.toggleEpisode(ctx.key, ctx.id, seasons: seasons,
                                                season: currentSeason, episode: e)
            if hidden > 0 {
                // 跨季补的勾不在当前面板里，必须说一声 —— 不静默改用户看不见的数据。
                let msg = "已把前面 \(hidden) 集一并算作已看（可单独取消）"
                epNotice = msg
                Task {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    if epNotice == msg { epNotice = "" }
                }
            } else {
                epNotice = ""
            }
        } label: {
            Text("\(e)")
                .scaledFont(12, weight: done ? .semibold : .regular)
                .foregroundColor(done ? .white : Theme.sub)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 30)
                .background(done ? Theme.red : Theme.cardHi)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 在线播放

    /// 点播区：进入详情后逐源查询。未配置源 / 查询中 / 无结果 / 部分源失败都有明确状态。
    /// 第五批第 4 步起播放有**显式确认**的打卡联动（规则见 playEpisode / confirmPlayback）：
    /// 剧集播到 90% 弹一次「标记到第 N 集」，电影播完弹「标记为已看」；
    /// 从不按时长静默写打卡，同一集已标记过就不再弹。
    @ViewBuilder
    private var playbackCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text("在线播放")
                    .scaledFont(12, weight: .semibold)
                    .foregroundColor(Theme.text)
                Spacer()
                if playbackLoading {
                    ProgressView().scaleEffect(0.6).tint(Theme.dim)
                } else if !vodSources.activeSources.isEmpty {
                    Text("\(vodSources.activeSources.count) 个源")
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                }
            }

            /* 第七批第 6 步：本地有「看到第几秒」就出一行「继续第 N 集 · 还剩 X 分钟」。
             * 只用本地记录（native_play_marks_v1），点它按记下的线路/序号重新查源拿地址，
             * 不存任何源站 URL；查不到就明确报错，不悄悄从头播。 */
            if let mark = resumeMark, !vodSources.activeSources.isEmpty {
                Button {
                    resume(mark)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "play.circle.fill")
                            .scaledFont(22)
                            .foregroundColor(Theme.red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mark.episodeText.isEmpty ? "继续观看" : "继续" + mark.episodeText)
                                .scaledFont(13, weight: .semibold)
                                .foregroundColor(Theme.text)
                            Text(mark.remainText + " · 从上次位置接着播")
                                .scaledFont(11)
                                .foregroundColor(Theme.dimText)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .scaledFont(11, weight: .semibold)
                            .foregroundColor(Theme.dim)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Theme.cardHi)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("resume-play")
            }

            if vodSources.activeSources.isEmpty {
                Text("未添加点播源")
                    .scaledFont(12)
                    .foregroundColor(Theme.sub)
                Text("在线播放需要你自己添加点播源；App 不内置任何源地址。")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                    .fixedSize(horizontal: false, vertical: true)
                NavigationLink {
                    VodSourcesView()
                } label: {
                    Text("去添加点播源")
                        .scaledFont(12, weight: .semibold)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Theme.red)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
            } else if playbackLoading && playback.isEmpty {
                Text("正在查询 \(vodSources.activeSources.count) 个源…")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
            } else if let sp = selectedPlayback {
                sourceTabs
                sourceContent(sp)
                failureNotes
            } else {
                Text(failedPlaybacks.isEmpty ? "未找到播放源" : "没有找到可用线路")
                    .scaledFont(12)
                    .foregroundColor(Theme.sub)
                Text(failedPlaybacks.isEmpty
                     ? "已查 \(vodSources.activeSources.count) 个源，没有片名完全一致的结果。"
                     : "已查 \(vodSources.activeSources.count) 个源，全部失败。")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                failureNotes
                Button {
                    Task { await queryPlayback(force: true) }
                } label: {
                    Text("重新查询")
                        .scaledFont(11, weight: .medium)
                        .foregroundColor(Theme.redText)
                }
                .buttonStyle(.plain)
            }

            if !playError.isEmpty {
                Text(playError)
                    .scaledFont(11)
                    .foregroundColor(Theme.redText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .fullScreenCover(item: $playTarget) { target in
            /* 修复六：这里不能再 ignoresSafeArea —— 否则播放页拿不到安全区，
             * 右上功能栏又会压回状态栏。画面全屏由 VodPlayerSheet 内部单独处理。 */
            VodPlayerSheet(target: target,
                           promptText: { promptMessage(for: target) },
                           onConfirm: { confirmPlayback($0) },
                           onProgress: { pos, dur in recordProgress(target, pos, dur) })
        }
    }

    private var selectedPlayback: SourcePlayback? {
        if let id = selectedSourceId,
           let sp = playback.first(where: { $0.id == id && !$0.candidates.isEmpty }) {
            return sp
        }
        return playback.first { !$0.candidates.isEmpty }
    }

    private var activeCandidate: (item: VodItem, source: VodSource)? {
        guard let sp = selectedPlayback, let item = chosenItem(sp) else { return nil }
        return (item, sp.source)
    }

    private var activeCandidateKey: String { activeCandidate?.item.id ?? "" }

    /// 详情返回的选集优先；没有详情 / 详情为空时退回列表线路（界面会标注）。
    private func playableLines(for item: VodItem) -> (lines: [VodLine], dropped: Int, unresolved: Int) {
        let raw: [VodLine]
        if let d = detailItem, d.sourceId == item.sourceId, d.vodId == item.vodId,
           !d.lines.isEmpty {
            raw = d.lines
        } else {
            raw = item.lines
        }
        return VodPlaybackSupport.sanitize(raw)
    }

    private func loadDetailForActive() async {
        guard let active = activeCandidate else {
            detailItem = nil
            detailError = ""
            return
        }
        if detailItem?.sourceId == active.item.sourceId,
           detailItem?.vodId == active.item.vodId,
           !(detailItem?.lines.isEmpty ?? true) {
            return
        }
        detailItem = nil
        detailError = ""
        vodDetailLoading = true
        defer { vodDetailLoading = false }
        do {
            let item = try await VodClient.shared.detail(source: active.source, vodId: active.item.vodId)
            if Task.isCancelled { return }
            if let item {
                detailItem = item
                if item.lines.isEmpty {
                    detailError = "详情没有返回播放线路；下面是列表接口给出的线路（可能不完整）。"
                }
            } else {
                detailError = "详情没有返回条目；下面是列表接口给出的线路（可能不完整）。"
            }
        } catch {
            if Task.isCancelled { return }
            detailError = "详情读取失败：\(error.localizedDescription)\n下面是列表接口给出的线路（可能不完整）。"
        }
    }

    @ViewBuilder
    private var sourceTabs: some View {
        let usable = playback.filter { !$0.candidates.isEmpty }
        if usable.count > 1 {
            /* 我的片单 / 主 App 详情是「两个渠道都搜」的例外：结果按常规 / TVBox 分组标注、
             * 分别列出，不合并；用户点哪条就走哪个渠道。 */
            let groups: [ChannelGroup] = VodChannel.allCases.compactMap { ch in
                let g = usable.filter { $0.source.channel == ch }
                return g.isEmpty ? nil : ChannelGroup(channel: ch, list: g)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 3) {
                        if groups.count > 1 {
                            Text("\(group.channel.title)渠道")
                                .scaledFont(11, weight: .medium)
                                .foregroundColor(Theme.dimText)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(group.list) { sp in
                                    sourceTabButton(sp)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func sourceTabButton(_ sp: SourcePlayback) -> some View {
        Button {
            selectedSourceId = sp.id
            selectedVodId = nil
            selectedLine = 0
            playError = ""
        } label: {
            Text(sp.source.name)
                .scaledFont(11, weight: selectedPlayback?.id == sp.id ? .semibold : .regular)
                .foregroundColor(selectedPlayback?.id == sp.id ? .white : Theme.sub)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(selectedPlayback?.id == sp.id ? Theme.red : Theme.cardHi)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var failedPlaybacks: [SourcePlayback] {
        playback.filter { $0.error != nil }
    }

    /// 修复四（2026-12-18）：失败源默认折叠成一行中文汇总，点开才看逐个源的分类；
    /// 成功线路仍在上面（sourceTabs / sourceContent），不给系统英文原文铺满屏的机会。
    @ViewBuilder
    private var failureNotes: some View {
        let failed = failedPlaybacks
        if !failed.isEmpty {
            let failures: [(id: String, name: String, message: String)] = failed.map {
                (id: $0.source.id, name: $0.source.name, message: $0.error ?? "")
            }
            let summary = VodFailureSummary(failures)
            VStack(alignment: .leading, spacing: 5) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { showFailureDetail.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(summary.headline)
                            .scaledFont(11)
                            .foregroundColor(Theme.orange)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Text(showFailureDetail ? "收起" : "明细")
                            .scaledFont(11, weight: .medium)
                            .foregroundColor(Theme.redText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("playback-failure-summary")

                if showFailureDetail {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(summary.rows) { row in
                            Text("\(row.name) · \(row.kind.text)")
                                .scaledFont(11)
                                .foregroundColor(Theme.dimText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func sourceContent(_ sp: SourcePlayback) -> some View {
        let chosen = chosenItem(sp)
        if sp.candidates.count > 1 && selectedVodId == nil {
            Text("这个源有 \(sp.candidates.count) 条同名结果，先选一条：")
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
            ForEach(sp.candidates) { item in
                Button {
                    selectedVodId = item.vodId
                    selectedLine = 0
                    playError = ""
                } label: {
                    HStack(spacing: 6) {
                        Text(item.name)
                            .scaledFont(12)
                            .foregroundColor(Theme.text)
                            .lineLimit(1)
                        if !item.year.isEmpty {
                            Text(item.year)
                                .scaledFont(11)
                                .foregroundColor(Theme.dimText)
                        }
                        Spacer(minLength: 4)
                        Text("选这条")
                            .scaledFont(11)
                            .foregroundColor(Theme.redText)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } else if let item = chosen {
            if sp.candidates.count > 1 {
                Button("换一条同名结果") {
                    selectedVodId = nil
                    selectedLine = 0
                    playError = ""
                }
                .scaledFont(11)
                .foregroundColor(Theme.sub)
                .buttonStyle(.plain)
            }

            if vodDetailLoading {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.6)
                    Text("正在读取详情与选集…")
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                }
            }
            if !detailError.isEmpty {
                Text(detailError)
                    .scaledFont(11)
                    .foregroundColor(Theme.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if resolvingEpisode {
                Text("正在解析这一集的直链…")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
            }

            let clean = playableLines(for: item)
            let lines = clean.lines
            if clean.dropped > 0 {
                Text("已忽略 \(clean.dropped) 个明确不可播的地址（非 m3u8/mp4 等媒体直链）。")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if clean.unresolved > 0 {
                Text("\(clean.unresolved) 个地址不是明确直链，播放时会尝试 play() 解析；失败会明确提示。")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if lines.isEmpty {
                Text(vodDetailLoading ? "详情返回后才有选集。" : "这个源没有可播放的线路。")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
            } else {
                if lines.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                                Button {
                                    selectedLine = idx
                                    playError = ""
                                } label: {
                                    Text(line.name)
                                        .scaledFont(11, weight: selectedLine == idx ? .semibold : .regular)
                                        .foregroundColor(selectedLine == idx ? .white : Theme.sub)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(selectedLine == idx ? Theme.red : Theme.cardHi)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                let idx = min(max(0, selectedLine), lines.count - 1)
                let eps = lines[idx].episodes
                if eps.isEmpty {
                    Text("这条线路没有可播放的集。")
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5),
                              spacing: 6) {
                        ForEach(Array(eps.enumerated()), id: \.offset) { offset, ep in
                            Button {
                                /* 把「第几集 / 哪条线路 / 这条线路几集」一起带进播放会话，
                                 * 播放完的确认才知道该记到哪一集。 */
                                playEpisode(ep, index: offset + 1,
                                            lineName: lines[idx].name, lineCount: eps.count,
                                            source: sp.source)
                            } label: {
                                Text(ep.name)
                                    .scaledFont(11, weight: .medium)
                                    .foregroundColor(Theme.text)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 32)
                                    .background(Theme.cardHi)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    /// 同源多条同名时：用户选过就用选中的，只有一条才自动用；多条未选 = nil（先让用户选）。
    private func chosenItem(_ sp: SourcePlayback) -> VodItem? {
        if let id = selectedVodId, let hit = sp.candidates.first(where: { $0.vodId == id }) {
            return hit
        }
        return sp.candidates.count == 1 ? sp.candidates[0] : nil
    }

    private func playEpisode(_ ep: VodEpisode, index: Int, lineName: String, lineCount: Int,
                             source: VodSource, startAt: Double = 0) {
        guard let u = URL(string: ep.url), VodPlaybackSupport.canPlay(u) else {
            playError = "该地址不支持播放"
            return
        }
        playingChannel = source.channel
        playError = ""
        if VodPlaybackSupport.isDirectMedia(u) {
            presentPlayback(u, ep: ep, index: index, lineName: lineName,
                            lineCount: lineCount, startAt: startAt)
            return
        }
        guard source.kind == .js else {
            playError = "该地址不是 m3u8/mp4 直链，MacCMS 源无法再解析。"
            return
        }
        resolvingEpisode = true
        Task { @MainActor in
            defer { resolvingEpisode = false }
            do {
                guard let resolved = try await VodClient.shared.play(source: source,
                                                                     flag: lineName,
                                                                     id: ep.url) else {
                    playError = "这一集需要外部解析接口才能拿到直链，App 不内置解析，无法播放。"
                    return
                }
                presentPlayback(resolved, ep: ep, index: index, lineName: lineName,
                                lineCount: lineCount, startAt: startAt)
            } catch {
                playError = "解析直链失败：\(error.localizedDescription)"
            }
        }
    }

    private func presentPlayback(_ url: URL, ep: VodEpisode, index: Int, lineName: String,
                                 lineCount: Int, startAt: Double) {
        playTarget = PlayTarget(url: url,
                                episodeIndex: index,
                                episodeName: ep.name,
                                lineName: lineName,
                                lineCount: lineCount,
                                promptOn: isSeries ? .ninety : .ended,
                                startAt: startAt,
                                danmakuTitle: title,
                                danmakuYear: VodMerge.firstYear(year),
                                danmakuSeason: nil,
                                danmakuEpisode: isSeries ? index : nil)
    }

    /// 当前条目最新的一条「还没看完」记录（没有 = 不出「继续」行）。
    private var resumeMark: PlayMark? {
        guard let ctx = episodeContext else { return nil }
        return playMarks.latest(key: ctx.key, itemId: ctx.id)
    }

    /// 续播：确保有查询结果 → 优先同名线路 → 同序号那一集 → 从记下的位置开始。
    /// 线路换了、集数不一样时按「同序号」降级（并在 PR 里写明这个降级），不静默从头播。
    private func resume(_ mark: PlayMark) {
        Task { @MainActor in
            if playback.isEmpty { await queryPlayback(force: false) }
            /* 记录里带了渠道就优先回原渠道找源，不串到另一个渠道；
             * 旧记录没有渠道（nil）时退回原来的「第一个有结果的源」。 */
            let preferred = mark.channel.flatMap { ch in
                playback.first { !$0.candidates.isEmpty && $0.source.channel == ch }
            }
            guard let sp = preferred ?? selectedPlayback else {
                playError = "这次没查到可播放的源，稍后再试；位置已记在本机"
                return
            }
            selectedSourceId = sp.id
            guard let item = chosenItem(sp) ?? sp.candidates.first else {
                playError = "这个源没有同名结果，先在上面选一条"
                return
            }
            // B2：续播也要先拿详情选集；拿不到才退回列表线路。
            var raw = item.lines
            do {
                if let d = try await VodClient.shared.detail(source: sp.source, vodId: item.vodId),
                   !d.lines.isEmpty {
                    detailItem = d
                    raw = d.lines
                }
            } catch {
                // 详情失败就退回列表线路；播放页仍会按 play() 尝试解析。
            }
            let lines = VodPlaybackSupport.sanitize(raw).lines
            var lineIdx = lines.firstIndex { $0.name == mark.lineName } ?? 0
            if !lines.indices.contains(lineIdx) { lineIdx = 0 }
            guard lines.indices.contains(lineIdx), !lines[lineIdx].episodes.isEmpty else {
                playError = "这条线路没有可播放的集"
                return
            }
            let eps = lines[lineIdx].episodes
            let idx = min(max(1, mark.episodeIndex), eps.count)
            selectedLine = lineIdx
            playEpisode(eps[idx - 1], index: idx,
                        lineName: lines[lineIdx].name, lineCount: eps.count,
                        source: sp.source, startAt: mark.position)
        }
    }

    /// 播放器每 5 秒报一次位置（退出时补报），这里换成本地记录 —— 只记位置，不写打卡。
    private func recordProgress(_ target: PlayTarget, _ position: Double, _ duration: Double) {
        guard let ctx = episodeContext else { return }
        let slot = localSlot(for: target)
        let mark = PlayMark(key: ctx.key,
                            itemId: ctx.id,
                            title: title,
                            cover: coverPath,
                            season: slot?.season ?? 0,
                            episode: slot?.episode ?? 0,
                            episodeIndex: target.episodeIndex ?? 0,
                            episodeName: target.episodeName,
                            lineName: target.lineName,
                            lineCount: target.lineCount,
                            position: position,
                            duration: duration,
                            updated: Date(),
                            finished: false,
                            channel: playingChannel)
        playMarks.record(mark)
    }

    /// 点播分集序号 → 本地「季 / 集」。
    ///
    /// 第 4 步的映射规则（代码与 PR 同一份口径）：
    ///   · 只按**集数完全一致**映射：这条线路返回的集数 == 本地总集数，才把第 i 个播放项
    ///     对应到按季顺序摊平后的第 i 集；单季剧就是 1:1。
    ///   · 合集拆条、缺集、带预告/花絮（集数对不上）一律**不映射** ——
    ///     宁可这次不联动，也不把「第 3 集」错记成另一集。
    ///   · 电影没有季集概念，走「播完 → 整条打卡」。
    private func localSlot(for target: PlayTarget) -> (season: Int, episode: Int)? {
        guard let idx = target.episodeIndex, idx >= 1 else { return nil }
        let ss = SeasonMath.norm(seasons)
        guard !ss.isEmpty, target.lineCount == SeasonMath.total(seasons) else { return nil }
        var n = idx
        for s in ss {
            if n <= s.eps { return (s.n, n) }
            n -= s.eps
        }
        return nil
    }

    /// 播放到节点时要问的那句话；返回 nil = 这条不该弹：
    /// 不在本地清单 / 我的片单里（没有打卡落点）、集数对不上、
    /// 或者这一集已经标记过（已标记到该集及以后，就不重复打扰）。
    private func promptMessage(for target: PlayTarget) -> String? {
        guard let ctx = episodeContext else { return nil }
        if isSeries {
            guard episodesTotal > 0, let slot = localSlot(for: target) else { return nil }
            guard !progress.isEpisodeDone(ctx.key, ctx.id,
                                          season: slot.season, episode: slot.episode) else {
                return nil
            }
            if SeasonMath.norm(seasons).count > 1 {
                return "看到第 \(slot.season) 季第 \(slot.episode) 集，标记到这一集？"
            }
            return "看到第 \(slot.episode) 集，标记到第 \(slot.episode) 集？"
        }
        guard !progress.isDone(ctx.key, ctx.id) else { return nil }
        return "标记为已看？"
    }

    /// 用户点了「标记」才写打卡。
    /// 会话 UUID 必须还是当前这次播放：关掉播放器或换集之后，旧会话的确认一律丢弃，
    /// 不能把「第 3 集看完」记到刚点的第 4 集上。
    private func confirmPlayback(_ target: PlayTarget) {
        guard playTarget?.id == target.id, let ctx = episodeContext else { return }
        if isSeries {
            guard episodesTotal > 0, let slot = localSlot(for: target) else { return }
            guard !progress.isEpisodeDone(ctx.key, ctx.id,
                                          season: slot.season, episode: slot.episode) else {
                return
            }
            // 与逐集面板同一个 toggleEpisode：点第 N 集补齐前面的集，语义不分叉
            _ = progress.toggleEpisode(ctx.key, ctx.id, seasons: seasons,
                                       season: slot.season, episode: slot.episode)
        } else {
            guard !progress.isDone(ctx.key, ctx.id) else { return }
            // 电影：与手动「标记已看」完全同一条路径（含烟花）
            progress.toggle(ctx.key, ctx.id)
        }
    }

    /// 逐源查询 + 片名归一化匹配。年份只用来在**同名多条**里收敛：
    /// 唯一最接近才自动选，并列/没有年份就把候选列出来让用户选。
    private func queryPlayback(force: Bool) async {
        if playbackLoading {
            if force { pendingForceReload = true }
            return
        }
        if !force && playbackQueried { return }
        playbackQueried = true

        let sources = vodSources.activeSources
        guard !sources.isEmpty else {
            await MainActor.run {
                playback = []
                selectedSourceId = nil
                selectedVodId = nil
                playbackLoading = false
            }
            return
        }

        await MainActor.run {
            playbackLoading = true
            playError = ""
        }
        let perf = VodPerf.begin("detail.queryPlayback",
                                 meta: "sources=\(sources.count) force=\(force)")
        let results = await VodClient.shared.searchAll(sources: sources, title: title, force: force)
        let key = MatchKey.norm(title)
        let targetYear = Self.firstYear(year)

        let mapped: [SourcePlayback] = results.compactMap { r in
            let exact = r.items.filter { MatchKey.norm($0.name) == key }
            let ranked = Self.rankByYear(exact, target: targetYear)
            if ranked.isEmpty && r.error == nil { return nil }
            return SourcePlayback(source: r.source, candidates: ranked, error: r.error)
        }
        VodPerf.end(perf, extra: "sourcesWithCandidates=\(mapped.filter { !$0.candidates.isEmpty }.count) "
            + "errors=\(mapped.filter { $0.error != nil }.count)")

        await MainActor.run {
            playback = mapped
            playbackLoading = false
            showFailureDetail = false
            if let cur = selectedSourceId,
               mapped.contains(where: { $0.id == cur && !$0.candidates.isEmpty }) {
                // 当前源还有结果，保留
            } else {
                selectedSourceId = mapped.first(where: { !$0.candidates.isEmpty })?.id
            }
            selectedVodId = nil
            selectedLine = 0
            if pendingForceReload {
                pendingForceReload = false
                Task { await queryPlayback(force: true) }
            }
        }
    }

    private static func firstYear(_ s: String) -> Int? {
        guard let re = try? NSRegularExpression(pattern: "\\d{4}") else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        return Int(ns.substring(with: m.range))
    }

    private static func yearDistance(_ item: VodItem, _ target: Int?) -> Int {
        guard let t = target, let y = firstYear(item.year) else { return 9999 }
        return abs(y - t)
    }

    private static func rankByYear(_ items: [VodItem], target: Int?) -> [VodItem] {
        guard items.count > 1, let t = target else { return items }
        let sorted = items.sorted { yearDistance($0, t) < yearDistance($1, t) }
        let best = yearDistance(sorted[0], t)
        guard best != 9999 else { return sorted }
        return sorted.filter { yearDistance($0, t) == best }
    }

    // MARK: - 文案

    /// 「为什么值得看」= 小程序的 why（漫威/星战那批的主要文案）
    @ViewBuilder
    private var whyBlock: some View {
        if let w = item?.why, !w.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            block("为什么值得看", w)
        }
    }

    /// 简介：源数据里全空，所以正常不会显示。有就显示 —— 不编造。
    @ViewBuilder
    private var introBlock: some View {
        if let t = item?.intro, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            block("简介", t)
        } else if let t = detail?.intro, !t.isEmpty {
            block("简介", t)
        } else if detailLoading {
            HStack(spacing: 6) {
                ProgressView().scaleEffect(0.6).tint(Theme.dim)
                Text("正在取简介…").scaledFont(11).foregroundColor(Theme.dimText)
            }
        }
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .scaledFont(12, weight: .semibold)
                .foregroundColor(Theme.text)
            Text(text)
                .scaledFont(12)
                .foregroundColor(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - 动作区

    @ViewBuilder
    private var actionArea: some View {
        if let i = item, let key = listKey {
            VStack(spacing: 10) {
                // 本地条目：打卡（与列表上的圆圈同一条记录）
                let done = progress.isDone(key, i.id)
                Button {
                    progress.toggle(key, i.id)
                } label: {
                    Text(done ? "取消已看" : "标记已看")
                        .scaledFont(14, weight: .semibold)
                        .foregroundColor(done ? Theme.sub : .white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(done ? Theme.cardHi : Theme.red)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                // 本地条目也补「加入我的片单」：与搜索候选分支走同一个 WatchlistStore，
                // 不另写一套判断/存储逻辑（第二批第 1 步第 2 条）。
                watchlistButton(title: i.title,
                                type: i.isSeries ? "剧集" : "电影",
                                year: i.year,
                                d: i.d,
                                coverRemote: i.coverRemote ?? "",
                                coverLocal: i.cover,
                                doubanId: "",
                                intro: i.intro ?? "")
            }
        } else if let s = suggestion {
            // 搜索候选：加入 / 取消加入「我的片单」
            watchlistButton(title: s.title,
                            type: s.isSeries ? "剧集" : "电影",
                            year: ((detail?.year).flatMap { $0.isEmpty ? nil : $0 } ?? s.year),
                            d: detail?.rating ?? "",
                            coverRemote: detail?.cover ?? s.cover,
                            coverLocal: "",
                            doubanId: s.id,
                            intro: detail?.intro ?? "")
        }
    }

    /// 「加入我的片单 / 已加入 · 点此移除」的唯一实现，本地条目与搜索候选共用。
    private func watchlistButton(title: String, type: String, year: String, d: String,
                                 coverRemote: String, coverLocal: String,
                                 doubanId: String, intro: String) -> some View {
        let added = watchlist.contains(title: title)
            || (!doubanId.isEmpty && watchlist.contains(doubanId: doubanId))
        return Button {
            if added {
                watchlist.remove(title: title)
            } else {
                watchlist.add(title: title, type: type, year: year, d: d,
                              cover: coverRemote, doubanId: doubanId, intro: intro,
                              coverLocal: coverLocal, seasons: seasons)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: added ? "checkmark" : "plus")
                    .scaledFont(13, weight: .bold)
                Text(added ? "已加入我的片单 · 点此移除" : "加入我的片单")
                    .scaledFont(14, weight: .semibold)
            }
            .foregroundColor(added ? Theme.sub : .white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(added ? Theme.cardHi : Theme.red)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
