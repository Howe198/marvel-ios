import SwiftUI

/* 「点播」tab —— 点播片库的发现入口（第六批第 2 步）。
 *
 * 定位（wan 的总原则）：「主是我们 app，次才是点播片单」。所以这里只做三件事：
 *   1. 源内搜索：一个搜索框查所有已配置源，结果按源分组，逐源出结果；
 *   2. 分类浏览：汇总各源 ac=list 的分类（同名合并）成 chips，点开按源分页拉；
 *   3. 最近更新（默认）：各源最新一页，按归一化片名+年份跨源合并成一条。
 *
 * 三条红线写死在数据层（VodBrowseModel）：不做全量同步、先到先显示、单源失败只标注。
 * 海报只用条目自带的 vod_pic，没有就占位（PosterView 的🎬块），不外链乱拉图。
 *
 * 打卡口径：点播条目不在「我的片单」里 → 只播不打卡、不弹确认；
 * 对上片单条目 → 沿用第五批规则（线路集数 == 片单总集数才映射，播到 90% 问一次）。
 */
struct VodTabView: View {
    @ObservedObject private var store = VodSourceStore.shared
    @StateObject private var model = VodBrowseModel()

    @State private var query = ""
    @State private var mode = 0          // 0 最近更新 / 1 分类
    @State private var pickedCategory: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                if store.sources.isEmpty {
                    emptyState
                } else {
                    content
                }
            }
            .navigationTitle("点播")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.bg, for: .navigationBar)
        }
        .onAppear {
            model.loadLatest(sources: store.sources)
        }
        .onChange(of: store.sources) { _, _ in
            // 源增删改后回来：结果全部作废重拉，不留在旧源的结果上
            model.invalidate()
            pickedCategory = nil
            model.loadLatest(sources: store.sources)
            if mode == 1 { model.loadCategories(sources: store.sources, force: true) }
        }
    }

    // MARK: - 空态

    private var emptyState: some View {
        VStack(spacing: 10) {
            Text("还没有点播源")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(Theme.text)
            Text("点播片库靠你自己添加的源来供片；App 不内置任何源地址。")
                .font(.system(size: 12))
                .foregroundColor(Theme.sub)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            NavigationLink {
                VodSourcesView()
            } label: {
                Text("去添加点播源")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background(Theme.red)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
            Text("有清单链接的话，在「点播源管理」右上角「导入」里可以一次批量添加。")
                .font(.system(size: 10))
                .foregroundColor(Theme.dim)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
    }

    // MARK: - 主内容

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                searchBar
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    modeBar
                    if mode == 0 { latestBlock } else { categoryBlock }
                } else {
                    searchBlock
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 30)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.dim)
            TextField("搜片名，查所有点播源", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(Theme.text)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("vod-search-field")
                .onSubmit { runSearch() }
            if !query.isEmpty {
                Button {
                    query = ""
                    model.cancelSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundColor(Theme.dim)
                }
                .buttonStyle(.plain)
            }
            Button("搜索") { runSearch() }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.red)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var modeBar: some View {
        HStack(spacing: 8) {
            modeButton("最近更新", 0)
            modeButton("分类", 1)
            Spacer()
            if mode == 0, model.latestTotal > 0, model.latestLoading {
                Text("已取 \(model.latestDone) / \(model.latestTotal) 个源")
                    .font(.system(size: 10))
                    .foregroundColor(Theme.dim)
                    .monospacedDigit()
            }
        }
    }

    private func modeButton(_ title: String, _ value: Int) -> some View {
        Button {
            guard mode != value else { return }
            mode = value
            if value == 1 { model.loadCategories(sources: store.sources) }
        } label: {
            Text(title)
                .font(.system(size: 11, weight: mode == value ? .semibold : .regular))
                .foregroundColor(mode == value ? .white : Theme.sub)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(mode == value ? Theme.red : Theme.cardHi)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 最近更新

    private var latestBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.latest.isEmpty && model.latestLoading {
                Text("正在取各源最新一页…")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
            } else if model.latest.isEmpty {
                Text("各源最新一页都没有可显示的条目。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.sub)
            }
            itemRows(model.latest, emptyNote: nil)
            errorNotes(model.latestErrors)
        }
    }

    // MARK: - 分类

    private var categoryBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.categoriesLoading && model.categories.isEmpty {
                Text("正在汇总各源的分类…")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
            } else if model.categories.isEmpty {
                Text("各源都没有返回分类（ac=list 无 class 数组）。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.sub)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.categories) { chip in
                            Button {
                                pickedCategory = chip.name
                                model.selectCategory(chip)
                            } label: {
                                Text(chip.name)
                                    .font(.system(size: 11,
                                                  weight: pickedCategory == chip.name ? .semibold : .regular))
                                    .foregroundColor(pickedCategory == chip.name ? .white : Theme.sub)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(pickedCategory == chip.name ? Theme.red : Theme.cardHi)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 1)
                }
            }
            errorNotes(model.categoryErrors)

            if model.category != nil {
                if model.categoryItems.isEmpty && model.categoryLoading {
                    Text("正在按分类拉取各源…")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.dim)
                }
                itemRows(model.categoryItems, emptyNote: nil)
                HStack(spacing: 8) {
                    if model.categoryLoading {
                        ProgressView().scaleEffect(0.6).tint(Theme.dim)
                        Text("已取 \(model.categoryDone) / \(model.categoryTotal) 个源")
                            .font(.system(size: 10))
                            .foregroundColor(Theme.dim)
                    } else if model.categoryCanLoadMore {
                        Button("加载更多") { model.loadMoreCategory() }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Theme.red)
                            .buttonStyle(.plain)
                    } else if !model.categoryItems.isEmpty {
                        Text("没有更多了")
                            .font(.system(size: 10))
                            .foregroundColor(Theme.dim)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    // MARK: - 搜索

    private var searchBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if model.searching {
                    ProgressView().scaleEffect(0.6).tint(Theme.dim)
                    Text("已查 \(model.searchDone) / 共 \(model.searchTotal) 个源")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dim)
                        .monospacedDigit()
                    Button("取消") { model.cancelSearch() }
                        .font(.system(size: 11))
                        .foregroundColor(Theme.red)
                        .buttonStyle(.plain)
                } else if model.searchFinished {
                    Text("已查 \(model.searchTotal) 个源")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dim)
                }
                Spacer()
            }
            ForEach(model.searchGroups) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(group.sourceName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.sub)
                    ForEach(group.items) { item in
                        NavigationLink {
                            VodItemDetailView(merged: VodMergedItem(key: item.id,
                                                                   name: item.name,
                                                                   year: item.year,
                                                                   pic: item.pic,
                                                                   items: [item]))
                        } label: {
                            vodRow(name: item.name, year: item.year, pic: item.pic,
                                   note: item.lines.isEmpty ? "无播放地址" : "\(item.lines.count) 条线路")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if model.searchFinished && model.searchGroups.isEmpty && model.searchErrors.isEmpty {
                Text("已查 \(model.searchTotal) 个源，没有找到「\(model.searchWord)」。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.sub)
            }
            errorNotes(model.searchErrors)
        }
    }

    private func runSearch() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        model.search(q, sources: store.sources)
    }

    // MARK: - 列表行

    @ViewBuilder
    private func itemRows(_ list: [VodMergedItem], emptyNote: String?) -> some View {
        if let note = emptyNote, list.isEmpty {
            Text(note)
                .font(.system(size: 11))
                .foregroundColor(Theme.sub)
        }
        LazyVStack(spacing: 7) {
            ForEach(list) { m in
                NavigationLink {
                    VodItemDetailView(merged: m)
                } label: {
                    vodRow(name: m.name, year: m.year, pic: m.pic,
                           note: m.items.count > 1 ? "\(m.items.count) 个源" : (m.sources.first ?? ""))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func vodRow(name: String, year: String, pic: String, note: String) -> some View {
        HStack(spacing: 10) {
            PosterView(path: pic, height: 66, corner: 6)
                .frame(width: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if !year.isEmpty {
                        Text(year)
                            .font(.system(size: 10))
                            .foregroundColor(Theme.dim)
                    }
                    Text(note)
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dim)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(Theme.dim)
        }
        .padding(8)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    @ViewBuilder
    private func errorNotes(_ notes: [String]) -> some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(notes, id: \.self) { n in
                    Text(n)
                        .font(.system(size: 10))
                        .foregroundColor(Theme.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/* 点播条目详情：有哪些源有这部片 / 选源 → 选线路 → 选集播放。
 * 播放区与首页详情页共用 VodPlayback.swift 里的同一套（VodPlayerSheet / PlayTarget），
 * 不另写一个播放器，也不在播放层碰存档。 */
struct VodItemDetailView: View {
    let merged: VodMergedItem

    @ObservedObject private var watchlist = WatchlistStore.shared
    @ObservedObject private var progress = ProgressStore.shared

    @State private var pickedId: String?
    @State private var lineIndex = 0
    @State private var playTarget: PlayTarget?
    @State private var playError = ""

    private var current: VodItem {
        if let id = pickedId, let hit = merged.items.first(where: { $0.id == id }) { return hit }
        return merged.items[0]
    }

    private var duplicateNames: Bool {
        Set(merged.items.map { $0.sourceId }).count != merged.items.count
    }

    /// 片名（+ 年份，能取到就取）对上的「我的片单」条目。对不上 = 不在片单，只播不打卡。
    private var linkEntry: WatchlistStore.Entry? {
        let k = MatchKey.norm(merged.name)
        let y = VodMerge.firstYear(merged.year)
        return watchlist.entries.first { e in
            guard MatchKey.norm(e.title) == k else { return false }
            guard let y, let ey = VodMerge.firstYear(e.year) else { return true }
            return y == ey
        }
    }

    private var linkSeasons: [[String: Int]] { linkEntry?.seasons ?? [] }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if merged.items.count > 1 { sourceChips }
                    playbackCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 30)
            }
        }
        .navigationTitle(merged.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .fullScreenCover(item: $playTarget) { target in
            VodPlayerSheet(target: target,
                           promptText: { promptMessage(for: target) },
                           onConfirm: { confirmPlayback($0) })
                .ignoresSafeArea()
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            PosterView(path: merged.pic, height: 150, corner: 8)
                .frame(width: 100)
            VStack(alignment: .leading, spacing: 4) {
                Text(merged.name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if !merged.year.isEmpty {
                    Text(merged.year)
                        .font(.system(size: 11))
                        .foregroundColor(Theme.dim)
                }
                Text("\(merged.items.count) 个源有这部片")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.sub)
                if let e = linkEntry {
                    Text("已在我的片单（\(e.title)）· 播到节点会问要不要标记")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("不在我的片单 · 只播放，不写打卡")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dim)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
        }
    }

    private var sourceChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(merged.items) { item in
                    Button {
                        pickedId = item.id
                        lineIndex = 0
                        playError = ""
                    } label: {
                        Text(duplicateNames ? "\(item.sourceName) · \(item.vodId)" : item.sourceName)
                            .font(.system(size: 11,
                                          weight: current.id == item.id ? .semibold : .regular))
                            .foregroundColor(current.id == item.id ? .white : Theme.sub)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(current.id == item.id ? Theme.red : Theme.cardHi)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var playbackCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text("选集播放")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.text)
                Spacer()
                Text(current.sourceName)
                    .font(.system(size: 10))
                    .foregroundColor(Theme.dim)
            }

            let lines = current.lines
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
                                    lineIndex = idx
                                    playError = ""
                                } label: {
                                    Text(line.name)
                                        .font(.system(size: 10,
                                                      weight: lineIndex == idx ? .semibold : .regular))
                                        .foregroundColor(lineIndex == idx ? .white : Theme.sub)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(lineIndex == idx ? Theme.red : Theme.cardHi)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                let idx = min(max(0, lineIndex), lines.count - 1)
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
                                play(ep, index: offset + 1,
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
    }

    private func play(_ ep: VodEpisode, index: Int, lineName: String, lineCount: Int) {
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
                                promptOn: linkEntry?.isSeries == true ? .ninety : .ended)
    }

    /// 点播第 i 集 → 片单条目的「季/集」。与第五批同一口径：只按集数完全一致映射。
    private func localSlot(for target: PlayTarget) -> (season: Int, episode: Int)? {
        guard let idx = target.episodeIndex, idx >= 1 else { return nil }
        let ss = SeasonMath.norm(linkSeasons)
        guard !ss.isEmpty, target.lineCount == SeasonMath.total(linkSeasons) else { return nil }
        var n = idx
        for s in ss {
            if n <= s.eps { return (s.n, n) }
            n -= s.eps
        }
        return nil
    }

    /// 不在片单 / 集数对不上 / 这一集已经标过 → 不弹。
    private func promptMessage(for target: PlayTarget) -> String? {
        guard let e = linkEntry else { return nil }
        if e.isSeries {
            guard SeasonMath.total(linkSeasons) > 0, let slot = localSlot(for: target) else { return nil }
            guard !progress.isEpisodeDone(WatchlistStore.storageKey, e.id,
                                          season: slot.season, episode: slot.episode) else { return nil }
            if SeasonMath.norm(linkSeasons).count > 1 {
                return "看到第 \(slot.season) 季第 \(slot.episode) 集，标记到这一集？"
            }
            return "看到第 \(slot.episode) 集，标记到第 \(slot.episode) 集？"
        }
        guard !progress.isDone(WatchlistStore.storageKey, e.id) else { return nil }
        return "标记为已看？"
    }

    private func confirmPlayback(_ target: PlayTarget) {
        guard playTarget?.id == target.id, let e = linkEntry else { return }
        if e.isSeries {
            guard SeasonMath.total(linkSeasons) > 0, let slot = localSlot(for: target) else { return }
            guard !progress.isEpisodeDone(WatchlistStore.storageKey, e.id,
                                          season: slot.season, episode: slot.episode) else { return }
            _ = progress.toggleEpisode(WatchlistStore.storageKey, e.id, seasons: linkSeasons,
                                       season: slot.season, episode: slot.episode)
        } else {
            guard !progress.isDone(WatchlistStore.storageKey, e.id) else { return }
            progress.toggle(WatchlistStore.storageKey, e.id)
        }
    }
}
