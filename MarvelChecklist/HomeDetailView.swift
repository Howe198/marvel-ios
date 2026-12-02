import SwiftUI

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

    /// 详情（封面/简介/片长/类型）—— 搜索候选那条路要联网取；本地条目已有全部字段。
    /// 取不到就保持 nil，界面不留空白段、也不假装「暂无简介」是数据结论。
    @State private var detail: DoubanClient.Detail?
    @State private var detailLoading = false

    /// 逐集面板：当前选的季（nil = 自动落在第一个没看完的季）与一次性提示。
    @State private var pickedSeason: Int?
    @State private var epNotice = ""

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    metaRow
                    ratingsRow
                    episodeCard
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

    // MARK: - 元信息

    private var metaRow: some View {
        let bits = metaBits
        return Group {
            if !bits.isEmpty {
                HStack(spacing: 14) {
                    ForEach(bits, id: \.0) { kv in
                        VStack(spacing: 2) {
                            Text(kv.1)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Theme.text)
                                .monospacedDigit()
                            Text(kv.0)
                                .font(.system(size: 9))
                                .foregroundColor(Theme.dim)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    /// 只显示**有值**的项：宁缺毋滥，不摆「—」占位（网页版也是这个取舍）。
    /// 第三批第 2 步起：类型移到标题区、集数移到「剧集进度」卡，这里不再重复；
    /// 片长/地区只取一次（本地字段优先，其次豆瓣详情）。
    private var metaBits: [(String, String)] {
        var out: [(String, String)] = []
        if let m = item?.min ?? detail?.minutes {
            out.append(("片长", "\(m) 分钟"))
        }
        if let c = detail?.countries.first, !c.isEmpty {
            out.append(("地区", c))
        }
        if let s = item?.stinger {
            out.append(("彩蛋", s == 0 ? "无片尾彩蛋" : "×\(s)"))
        }
        return out
    }

    private var ratingsRow: some View {
        let has = ["豆瓣", "烂番茄", "IMDb"].enumerated().compactMap { idx, name -> (String, String)? in
            let v: String
            switch idx {
            case 0: v = item?.d ?? (detail?.rating ?? "")
            case 1: v = item?.r ?? ""
            default: v = item?.i ?? ""
            }
            return v.isEmpty ? nil : (name, v)
        }
        return Group {
            if !has.isEmpty {
                HStack(spacing: 8) {
                    ForEach(has, id: \.0) { kv in
                        Text("\(kv.0) \(kv.1)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Theme.text)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Theme.cardHi)
                            .clipShape(Capsule())
                    }
                    Spacer()
                }
            }
        }
    }

    // MARK: - 剧集进度 / 逐集打卡

    /// 剧集：总集数 + 已看/总集数 + 逐集面板。
    /// 语义对齐小程序 pages/list 的 onToggleEp（实现见 ProgressStore.toggleEpisode）：
    /// 点第 N 集 → 补齐本季 1..N-1 与更早的整季；取消只退被点的那一集。
    @ViewBuilder
    private var episodeCard: some View {
        if isSeries, episodesTotal > 0 {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline) {
                    Text("剧集进度")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.text)
                    Spacer()
                    Text("已看 \(episodesWatched) / \(episodesTotal) 集")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Theme.sub)
                        .monospacedDigit()
                }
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
                    // 搜索候选还没加入片单：逐集状态没有落点，先说清入口，不摆假按钮。
                    Text("加入我的片单后可逐集打卡。")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dim)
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
