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
    @State private var selectedSourceId: String?
    @State private var selectedVodId: String?
    @State private var selectedLine = 0
    @State private var playTarget: PlayTarget?
    @State private var playError = ""

    private struct SourcePlayback: Identifiable {
        let source: VodSource
        let candidates: [VodItem]
        let error: String?
        var id: String { source.id }
    }

    /* 播放会话 `PlayTarget` 与进度节点 `VodMilestone` 定义在文件末尾：
     * 播放页只报「到 90% / 播完」，映射到哪一集、要不要写打卡都在详情页决定。 */

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    episodeCard
                    playbackCard
                    whyBlock
                    introBlock
                    actionArea
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 30)
            }
        }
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
        .onChange(of: vodSources.sources) { _, _ in
            // 增删改源后回到详情页：重新查一遍，状态不留在旧源上
            Task { await queryPlayback(force: true) }
        }
        .toolbarBackground(Theme.bg, for: .navigationBar)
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
        return progress.episodeStats(ctx.key, ctx.id, seasons: seasons).done
    }

    private var seasonList: [(n: Int, eps: Int)] { SeasonMath.norm(seasons) }

    private var currentSeason: Int {
        let ss = seasonList
        guard !ss.isEmpty else { return 0 }
        if let p = pickedSeason, ss.contains(where: { $0.n == p }) { return p }
        guard let ctx = episodeContext else { return ss[0].n }
        let st = progress.episodeStats(ctx.key, ctx.id, seasons: seasons)
        return ss.first { (st.bySeason[$0.n] ?? 0) < $0.eps }?.n ?? ss[0].n
    }

    private var currentSeasonEps: Int { SeasonMath.seasonEps(seasons, currentSeason) }

    private var currentSeasonDone: Int {
        guard let ctx = episodeContext else { return 0 }
        let st = progress.episodeStats(ctx.key, ctx.id, seasons: seasons)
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
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)

                let parts = [year, typeText].filter { !$0.isEmpty }
                if !parts.isEmpty {
                    Text(parts.joined(separator: " · "))
                        .font(.system(size: 12))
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
                        .font(.system(size: 11))
                        .foregroundColor(Theme.dim)
                        .lineLimit(2)
                }

                if let i = item, !i.tierLabel.isEmpty {
                    Text(i.tierLabel)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Theme.red)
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
                .font(.system(size: 10))
                .foregroundColor(Theme.dim)
                .fixedSize()
            Text(value)
                .font(.system(size: 11))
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
            return v.isEmpty ? nil : (name, v)
        }
    }

    private var ratingChips: some View {
        HStack(spacing: 6) {
            ForEach(ratingPairs, id: \.0) { kv in
                Text("\(kv.0) \(kv.1)")
                    .font(.system(size: 10, weight: .medium))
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
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.text)
                    Spacer()
                    if episodesTotal > 0 {
                        Text("已看 \(episodesWatched) / \(episodesTotal) 集")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Theme.sub)
                            .monospacedDigit()
                    } else {
                        Text("总集数未取到")
                            .font(.system(size: 12, weight: .medium))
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
                            .font(.system(size: 10))
                            .foregroundColor(Theme.dim)
                        Spacer()
                        Text("\(episodePctInt)%")
                            .font(.system(size: 10))
                            .foregroundColor(Theme.dim)
                            .monospacedDigit()
                    }

                    if let ctx = episodeContext {
                        Divider().background(Theme.line)
                        HStack(alignment: .firstTextBaseline) {
                            Text("逐集打卡")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Theme.text)
                            Spacer()
                            Text("点第 N 集自动补齐前面")
                                .font(.system(size: 10))
                                .foregroundColor(Theme.dim)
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
                                .font(.system(size: 10))
                                .foregroundColor(Theme.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Divider().background(Theme.line)
                        // 搜索候选还没加入片单：逐集状态没有落点，先说清入口，不摆假按钮。
                        Text("加入我的片单后可逐集打卡。")
                            .font(.system(size: 10))
                            .foregroundColor(Theme.dim)
                    }
                } else {
                    Text("这条没有季集数据，豆瓣详情也没返回集数，暂时算不出已看进度。")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dim)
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
                                .font(.system(size: 11, weight: currentSeason == s.n ? .semibold : .regular))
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
                .font(.system(size: 10))
                .foregroundColor(Theme.dim)
                .monospacedDigit()
            Spacer()
            Button {
                progress.setSeason(ctx.key, ctx.id, seasons: seasons,
                                   season: currentSeason, watched: true)
            } label: {
                Text("本季全看")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Theme.red)
            }
            .buttonStyle(.plain)
            Button {
                progress.setSeason(ctx.key, ctx.id, seasons: seasons,
                                   season: currentSeason, watched: false)
            } label: {
                Text("全部取消")
                    .font(.system(size: 10))
                    .foregroundColor(Theme.dim)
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
                .font(.system(size: 12, weight: done ? .semibold : .regular))
                .foregroundColor(done ? .white : Theme.sub)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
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
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.text)
                Spacer()
                if playbackLoading {
                    ProgressView().scaleEffect(0.6).tint(Theme.dim)
                } else if !vodSources.sources.isEmpty {
                    Text("\(vodSources.sources.count) 个源")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dim)
                }
            }

            if vodSources.sources.isEmpty {
                Text("未添加点播源")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.sub)
                Text("在线播放需要你自己添加点播源；App 不内置任何源地址。")
                    .font(.system(size: 10))
                    .foregroundColor(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                NavigationLink {
                    VodSourcesView()
                } label: {
                    Text("去添加点播源")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Theme.red)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
            } else if playbackLoading && playback.isEmpty {
                Text("正在查询 \(vodSources.sources.count) 个源…")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
            } else if let sp = selectedPlayback {
                sourceTabs
                sourceContent(sp)
                failureNotes
            } else {
                Text("未找到播放源")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.sub)
                Text("已查 \(vodSources.sources.count) 个源，没有片名完全一致的结果。")
                    .font(.system(size: 10))
                    .foregroundColor(Theme.dim)
                failureNotes
                Button {
                    Task { await queryPlayback(force: true) }
                } label: {
                    Text("重新查询")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.red)
                }
                .buttonStyle(.plain)
            }

            if !playError.isEmpty {
                Text(playError)
                    .font(.system(size: 10))
                    .foregroundColor(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .fullScreenCover(item: $playTarget) { target in
            VodPlayerSheet(target: target,
                           promptText: { promptMessage(for: target) },
                           onConfirm: { confirmPlayback($0) })
                .ignoresSafeArea()
        }
    }

    private var selectedPlayback: SourcePlayback? {
        if let id = selectedSourceId,
           let sp = playback.first(where: { $0.id == id && !$0.candidates.isEmpty }) {
            return sp
        }
        return playback.first { !$0.candidates.isEmpty }
    }

    @ViewBuilder
    private var sourceTabs: some View {
        let usable = playback.filter { !$0.candidates.isEmpty }
        if usable.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(usable) { sp in
                        Button {
                            selectedSourceId = sp.id
                            selectedVodId = nil
                            selectedLine = 0
                            playError = ""
                        } label: {
                            Text(sp.source.name)
                                .font(.system(size: 11,
                                              weight: selectedPlayback?.id == sp.id ? .semibold : .regular))
                                .foregroundColor(selectedPlayback?.id == sp.id ? .white : Theme.sub)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(selectedPlayback?.id == sp.id ? Theme.red : Theme.cardHi)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var failureNotes: some View {
        let failed = playback.filter { $0.error != nil }
        if !failed.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(failed) { sp in
                    Text("\(sp.source.name)：\(sp.error ?? "查询失败")")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private func sourceContent(_ sp: SourcePlayback) -> some View {
        let chosen = chosenItem(sp)
        if sp.candidates.count > 1 && selectedVodId == nil {
            Text("这个源有 \(sp.candidates.count) 条同名结果，先选一条：")
                .font(.system(size: 10))
                .foregroundColor(Theme.dim)
            ForEach(sp.candidates) { item in
                Button {
                    selectedVodId = item.vodId
                    selectedLine = 0
                    playError = ""
                } label: {
                    HStack(spacing: 6) {
                        Text(item.name)
                            .font(.system(size: 12))
                            .foregroundColor(Theme.text)
                            .lineLimit(1)
                        if !item.year.isEmpty {
                            Text(item.year)
                                .font(.system(size: 10))
                                .foregroundColor(Theme.dim)
                        }
                        Spacer(minLength: 4)
                        Text("选这条")
                            .font(.system(size: 10))
                            .foregroundColor(Theme.red)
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
                .font(.system(size: 10))
                .foregroundColor(Theme.sub)
                .buttonStyle(.plain)
            }

            let lines = item.lines
            if lines.isEmpty {
                Text("这个源返回的条目没有播放地址。")
                    .font(.system(size: 10))
                    .foregroundColor(Theme.dim)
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
                                        .font(.system(size: 10,
                                                      weight: selectedLine == idx ? .semibold : .regular))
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
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dim)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5),
                              spacing: 6) {
                        ForEach(Array(eps.enumerated()), id: \.offset) { offset, ep in
                            Button {
                                /* 把「第几集 / 哪条线路 / 这条线路几集」一起带进播放会话，
                                 * 播放完的确认才知道该记到哪一集。 */
                                playEpisode(ep, index: offset + 1,
                                            lineName: lines[idx].name, lineCount: eps.count)
                            } label: {
                                Text(ep.name)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(Theme.text)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 28)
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

    private func playEpisode(_ ep: VodEpisode, index: Int, lineName: String, lineCount: Int) {
        guard let u = URL(string: ep.url), VodPlaybackSupport.canPlay(u) else {
            playError = "该地址不支持播放"
            return
        }
        playError = ""
        playTarget = PlayTarget(url: u,
                                episodeIndex: index,
                                episodeName: ep.name,
                                lineName: lineName,
                                lineCount: lineCount,
                                promptOn: isSeries ? .ninety : .ended)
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
        guard !playbackLoading else { return }
        if !force && playbackQueried { return }
        playbackQueried = true

        let sources = vodSources.sources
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
        let results = await VodClient.shared.searchAll(sources: sources, title: title)
        let key = MatchKey.norm(title)
        let targetYear = Self.firstYear(year)

        let mapped: [SourcePlayback] = results.compactMap { r in
            let exact = r.items.filter { MatchKey.norm($0.name) == key }
            let ranked = Self.rankByYear(exact, target: targetYear)
            if ranked.isEmpty && r.error == nil { return nil }
            return SourcePlayback(source: r.source, candidates: ranked, error: r.error)
        }

        await MainActor.run {
            playback = mapped
            playbackLoading = false
            if let cur = selectedSourceId,
               mapped.contains(where: { $0.id == cur && !$0.candidates.isEmpty }) {
                // 当前源还有结果，保留
            } else {
                selectedSourceId = mapped.first(where: { !$0.candidates.isEmpty })?.id
            }
            selectedVodId = nil
            selectedLine = 0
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
                Text("正在取简介…").font(.system(size: 11)).foregroundColor(Theme.dim)
            }
        }
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.text)
            Text(text)
                .font(.system(size: 12))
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
                        .font(.system(size: 14, weight: .semibold))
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
                    .font(.system(size: 13, weight: .bold))
                Text(added ? "已加入我的片单 · 点此移除" : "加入我的片单")
                    .font(.system(size: 14, weight: .semibold))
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

/// 播放地址的保守校验：只拒绝明确的非媒体扩展名；无扩展名 / php 之类交给 AVPlayer 试。
/// 非 http(s) 一律拒绝，并给「该地址不支持播放」提示，不静默失败。
enum VodPlaybackSupport {
    static func canPlay(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        let ext = url.pathExtension.lowercased()
        let bad: Set<String> = [
            "html", "htm", "jpg", "jpeg", "png", "gif", "webp",
            "css", "js", "json", "txt", "zip", "rar", "pdf",
        ]
        return !bad.contains(ext)
    }
}

/// 播放进度节点：剧集在 90% 问一次，电影在播完问一次。
fileprivate enum VodMilestone { case ninety, ended }

/// 一次播放会话。带上「第几集 / 哪条线路 / 这条线路几集」，
/// 播放页只负责报节点，映射与写打卡都由详情页决定（播放层不直接碰存档）。
fileprivate struct PlayTarget: Identifiable {
    let id = UUID()
    let url: URL
    /// 1 起的点播集序号；电影为 nil。
    let episodeIndex: Int?
    let episodeName: String
    let lineName: String
    /// 本次线路的集数，用于「集数完全一致才映射」的判断。
    let lineCount: Int
    let promptOn: VodMilestone
}

/// 播放页 + 「要标记吗」确认。只观察进度，不自动写打卡；
/// 点「标记」才把这次会话回调给详情页。
private struct VodPlayerSheet: View {
    let target: PlayTarget
    let promptText: () -> String?
    let onConfirm: (PlayTarget) -> Void

    @State private var alertText = ""
    @State private var asked = false

    var body: some View {
        VodPlayerView(url: target.url) { milestone in
            guard !asked, milestone == target.promptOn, let text = promptText() else { return }
            asked = true
            alertText = text
        }
        .ignoresSafeArea()
        .alert(alertText, isPresented: Binding(
            get: { !alertText.isEmpty },
            set: { if !$0 { alertText = "" } })) {
            Button("标记") {
                onConfirm(target)
                alertText = ""
            }
            Button("不改", role: .cancel) { alertText = "" }
        } message: {
            Text("只在你点「标记」时写打卡；剧集按逐集规则补齐前面的集，不会按时长自动标记。")
        }
    }
}

/// 系统 AVPlayerViewController 全屏播放（m3u8 / mp4 等由 AVFoundation 决定）。
/// 进度观察：每秒一次，≥90% 报 .ninety；播到结尾报 .ended；同一会话各只报一次。
private struct VodPlayerView: UIViewControllerRepresentable {
    let url: URL
    let onMilestone: (VodMilestone) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url, onMilestone: onMilestone)
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        let player = AVPlayer(url: url)
        context.coordinator.attach(player)
        vc.player = player
        player.play()
        return vc
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: AVPlayerViewController,
                                          coordinator: Coordinator) {
        coordinator.detach()
        uiViewController.player?.pause()
        uiViewController.player = nil
    }

    final class Coordinator {
        private let url: URL
        private let onMilestone: (VodMilestone) -> Void
        private var player: AVPlayer?
        private var timeObserver: Any?
        private var endObserver: NSObjectProtocol?
        private var firedNinety = false
        private var firedEnded = false

        init(url: URL, onMilestone: @escaping (VodMilestone) -> Void) {
            self.url = url
            self.onMilestone = onMilestone
        }

        func attach(_ player: AVPlayer) {
            self.player = player
            let interval = CMTime(seconds: 1, preferredTimescale: 600)
            timeObserver = player.addPeriodicTimeObserver(forInterval: interval,
                                                         queue: .main) { [weak self] time in
                self?.tick(time)
            }
            if let item = player.currentItem {
                endObserver = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime,
                    object: item,
                    queue: .main) { [weak self] _ in
                        guard let self, !self.firedEnded else { return }
                        self.firedEnded = true
                        self.onMilestone(.ended)
                    }
            }
        }

        private func tick(_ time: CMTime) {
            guard !firedNinety, let item = player?.currentItem else { return }
            let duration = item.duration
            // 直播 / 时长未知时 duration 不是数值，直接不判断（不猜、不弹）
            guard duration.isNumeric, duration.seconds > 0 else { return }
            if time.seconds / duration.seconds >= 0.9 {
                firedNinety = true
                onMilestone(.ninety)
            }
        }

        func detach() {
            if let o = timeObserver, let p = player { p.removeTimeObserver(o) }
            timeObserver = nil
            if let e = endObserver { NotificationCenter.default.removeObserver(e) }
            endObserver = nil
            player = nil
        }
    }
}
