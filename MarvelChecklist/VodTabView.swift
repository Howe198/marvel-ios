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

    /* 双渠道（2026-12-18）：常规 / TVBox 两个渠道的源、影片、播放线路完全隔离。
     * 选中的渠道存在本机键 `vod_last_channel`（@AppStorage），下次打开点播页恢复。 */
    @AppStorage("vod_last_channel") private var channel: VodChannel = .regular

    @State private var query = ""
    @State private var mode = 0          // 0 最近更新 / 1 分类
    @State private var pickedCategory: String?
    /* 第八批第 6 步：键盘自动收起。只让输入框自己失焦，不监听键盘通知、不动 UIKit。 */
    @FocusState private var searchFocused: Bool
    /* iPad 适配（2026-12-19）：宽度决定海报墙列数与左右边距（手机仍是 3 列 / 16pt）。 */
    @State private var pageWidth: CGFloat = 0

    /// 当前渠道启用的源：本页一切查询（源选择 / 分类 / 最新 / 海报墙 / 搜索）只用它。
    private var currentSources: [VodSource] { store.activeSources(in: channel) }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    channelPicker
                        .padding(.horizontal, Layout.hPadding(pageWidth))
                        .padding(.top, 6)
                        .padding(.bottom, 4)
                    if currentSources.isEmpty {
                        emptyState
                    } else {
                        content
                    }
                }
            }
            .readPageWidth(into: $pageWidth)
            .navigationTitle("点播")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.bg, for: .navigationBar)
        }
        .onAppear {
            model.loadLatest(sources: currentSources)
            /* 第八批第 3 步：分类 chips 直接排在搜索栏下，进 tab 就得有名字可点。
             * 仍然走 VodBrowseModel 的串行限速与内存缓存，不是全量预同步。 */
            model.loadCategories(sources: currentSources)
        }
        .onChange(of: channel) { _, _ in
            // 切换渠道：上一个渠道的列表 / 分类 / 搜索结果全部作废，不残留。
            switchChannel()
        }
        .onChange(of: store.sources) { _, _ in
            // 源增删改后回来：结果全部作废重拉，不留在旧源的结果上
            model.invalidate()
            pickedCategory = nil
            model.loadLatest(sources: currentSources)
            if mode == 1 { model.loadCategories(sources: currentSources, force: true) }
        }
    }

    /// 切换渠道时整页刷新：作废缓存与旧结果，清掉搜索词与已选分类。
    private func switchChannel() {
        model.invalidate()
        query = ""
        mode = 0
        pickedCategory = nil
        model.loadLatest(sources: currentSources)
        model.loadCategories(sources: currentSources)
    }

    private var channelPicker: some View {
        Picker("渠道", selection: $channel) {
            Text("常规").tag(VodChannel.regular)
            Text("TVBox").tag(VodChannel.tvbox)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("vod-channel-picker")
    }

    // MARK: - 空态

    private var emptyState: some View {
        VStack(spacing: 10) {
            Text("\(channel.title)渠道还没有启用的点播源")
                .scaledFont(20, weight: .bold)
                .foregroundColor(Theme.text)
            Text(channel == .tvbox
                 ? "TVBox 渠道只使用 TVBox 配置导入的源；去「点播源」的 TVBox 列表导入配置。"
                 : "常规渠道只使用手动添加 / 源清单导入 / 订阅同步的源；App 不内置任何源地址。")
                .scaledFont(12)
                .foregroundColor(Theme.sub)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            NavigationLink {
                VodSourcesView(initialChannel: channel)
            } label: {
                Text(channel == .tvbox ? "去 TVBox 列表添加源" : "去常规列表添加源")
                    .scaledFont(13, weight: .semibold)
                    .foregroundColor(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background(Theme.red)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
            Text("两个渠道的源、影片与播放线路互不相通；在顶部可以切换渠道。")
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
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
                    chipBar
                    if mode == 0 { latestBlock } else { categoryBlock }
                } else {
                    searchBlock
                }
            }
            .padding(.horizontal, Layout.hPadding(pageWidth))
            .padding(.top, 6)
            .padding(.bottom, 30)
            .contentColumn()
        }
        /* 第八批第 6 步：结果列表一滚动就收键盘（SwiftUI 自带口径，不自己算偏移）。 */
        .scrollDismissesKeyboard(.immediately)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .scaledFont(13, weight: .semibold)
                .foregroundColor(Theme.dim)
            TextField("搜片名，查当前渠道的点播源", text: $query)
                .textFieldStyle(.plain)
                .scaledFont(13)
                .foregroundColor(Theme.text)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("vod-search-field")
                .focused($searchFocused)
                /* 提交（键盘搜索键）后先收键盘再发请求：请求逻辑本身一行没改。 */
                .onSubmit {
                    searchFocused = false
                    runSearch()
                }
            if !query.isEmpty {
                Button {
                    query = ""
                    model.cancelSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .scaledFont(13)
                        .foregroundColor(Theme.dim)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
            Button("搜索") {
                searchFocused = false
                runSearch()
            }
                .scaledFont(12, weight: .semibold)
                .foregroundColor(Theme.redText)
                /* 文字按钮原先只有约 24×15 的热区（低于 HIG 最低 28pt）。
                 * 用 minWidth / minHeight 而不是固定 width / height —— 文案不变形。 */
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .frame(minHeight: 44)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    /* 第八批第 3 步：搜索栏下面一行可横滑的 chips —— 「最近更新」+ 各源合并后的分类名。
     * 原来的「最近更新 / 分类」两段式切走，分类 chip 选中即切到该分类（选中态就是红底）。 */
    private var chipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("最近更新", on: mode == 0) { mode = 0 }
                ForEach(model.categories) { c in
                    chip(c.name, on: mode == 1 && pickedCategory == c.name) {
                        mode = 1
                        pickedCategory = c.name
                        model.selectCategory(c)
                    }
                }
                if model.categoriesLoading && model.categories.isEmpty {
                    HStack(spacing: 5) {
                        ProgressView().scaleEffect(0.5).tint(Theme.dim)
                        Text("正在汇总各源的分类…")
                            .scaledFont(11)
                            .foregroundColor(Theme.dimText)
                    }
                    .padding(.leading, 2)
                }
            }
            .padding(.vertical, 1)
        }
    }

    private func chip(_ title: String, on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            /* 2026-12-10 配色/尺寸优化：11pt+5pt 竖边距 tap 高仅 ~23pt，远低于 44pt 指南。
             * 提到 14pt + 16/12 边距（tap 高 ≈44pt）；仍走 scaledFont，AX3 继续放大。 */
            Text(title)
                .scaledFont(14, weight: on ? .semibold : .regular)
                .foregroundColor(on ? .white : Theme.sub)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(on ? Theme.red : Theme.cardHi)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("vod-chip-" + title)
    }

    // MARK: - 最近更新

    private var latestBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.latest.isEmpty && model.latestLoading {
                Text("正在取各源最新一页…")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
            } else if model.latest.isEmpty {
                Text("各源最新一页都没有可显示的条目。")
                    .scaledFont(11)
                    .foregroundColor(Theme.sub)
            } else {
                /* 第八批第 3 步：最近更新改 3 列 2:3 网格（原来是一行一张的长列表）。 */
                vodGrid(model.latest)
                if model.latestLoading {
                    Text("已取 \(model.latestDone) / \(model.latestTotal) 个源")
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                        .monospacedDigit()
                }
            }
            errorNotes(model.latestErrors)
        }
    }

    // MARK: - 分类

    private var categoryBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            /* 分类 chips 已提到搜索栏下（chipBar），这里只留「取不到分类」的说明与数据。 */
            if model.categories.isEmpty && !model.categoriesLoading {
                Text("各源都没有返回分类（ac=list 无 class 数组）。")
                    .scaledFont(11)
                    .foregroundColor(Theme.sub)
            }
            errorNotes(model.categoryErrors)

            if model.category != nil {
                if model.categoryItems.isEmpty && model.categoryLoading {
                    Text("正在按分类拉取各源…")
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                }
                vodGrid(model.categoryItems)
                HStack(spacing: 8) {
                    if model.categoryLoading {
                        ProgressView().scaleEffect(0.6).tint(Theme.dim)
                        Text("已取 \(model.categoryDone) / \(model.categoryTotal) 个源")
                            .scaledFont(11)
                            .foregroundColor(Theme.dimText)
                    } else if model.categoryCanLoadMore {
                        Button("加载更多") { model.loadMoreCategory() }
                            .scaledFont(11, weight: .medium)
                            .foregroundColor(Theme.redText)
                            .buttonStyle(.plain)
                    } else if !model.categoryItems.isEmpty {
                        Text("没有更多了")
                            .scaledFont(11)
                            .foregroundColor(Theme.dimText)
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
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                        .monospacedDigit()
                    Button("取消") { model.cancelSearch() }
                        .scaledFont(11)
                        .foregroundColor(Theme.redText)
                        .buttonStyle(.plain)
                } else if model.searchFinished {
                    Text("已查 \(model.searchTotal) 个源")
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                }
                Spacer()
            }
            ForEach(model.searchGroups) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(group.sourceName)
                        .scaledFont(11, weight: .semibold)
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
                        /* 第八批第 6 步：点结果进详情时收键盘（与滚动收起同一套口径）。 */
                        .simultaneousGesture(TapGesture().onEnded { searchFocused = false })
                    }
                }
            }
            if model.searchFinished && model.searchGroups.isEmpty && model.searchErrors.isEmpty {
                Text("已查 \(model.searchTotal) 个源，没有找到「\(model.searchWord)」。")
                    .scaledFont(13)
                    .foregroundColor(Theme.sub)
            }
            errorNotes(model.searchErrors)
        }
    }

    private func runSearch() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        model.search(q, sources: currentSources)
    }

    // MARK: - 列表行

    /* 第八批第 3 步：2:3 海报网格（与首页网格同尺寸口径）。
     * 卡片只留：海报 / 片名（≤2 行）/ 一行「年份 · 更新备注」。
     * 「N 个源」不再进网格 —— 那是详情里才需要的信息。
     * iPad 适配（2026-12-19）：列数与单卡宽度都按页面宽度算（手机 3 列、结果与改造前一致）。 */
    private var vodColumns: Int { Layout.posterColumns(pageWidth) }

    private var gridWidth: CGFloat {
        Layout.posterWidth(pageWidth: pageWidth, columns: vodColumns, spacing: 10)
    }

    private func vodGrid(_ list: [VodMergedItem]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: vodColumns),
                  spacing: 12) {
            ForEach(list) { m in
                NavigationLink {
                    VodItemDetailView(merged: m)
                } label: {
                    vodCard(m)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func vodCard(_ m: VodMergedItem) -> some View {
        let w = gridWidth
        var meta: [String] = []
        if !m.year.isEmpty { meta.append(m.year) }
        if !m.typeText.isEmpty { meta.append(m.typeText) }
        let remark = m.remarkText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remark.isEmpty { meta.append(remark) }
        return VStack(alignment: .leading, spacing: 5) {
            PosterView(path: m.pic, height: w * 3 / 2, corner: 7, width: w)
            Text(m.name)
                .scaledFont(12, weight: .medium)
                .foregroundColor(Theme.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if !meta.isEmpty {
                Text(meta.joined(separator: " · "))
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                    .lineLimit(1)
            }
        }
        .frame(width: w, alignment: .leading)
    }

    private func vodRow(name: String, year: String, pic: String, note: String) -> some View {
        HStack(spacing: 10) {
            PosterView(path: pic, height: 66, corner: 6)
                .frame(width: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .scaledFont(14, weight: .medium)
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if !year.isEmpty {
                        Text(year)
                            .scaledFont(11)
                            .foregroundColor(Theme.dimText)
                    }
                    Text(note)
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .scaledFont(11, weight: .semibold)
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
                        .scaledFont(11)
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
    @ObservedObject private var store = DataStore.shared
    @ObservedObject private var vodSources = VodSourceStore.shared

    @State private var pickedId: String?
    @State private var lineIndex = 0
    @State private var playTarget: PlayTarget?
    @State private var playError = ""
    /// B2：列表里的 vod_id 往往只是详情页地址，选集前必须先按源+vodId 调 detail。
    @State private var detailItem: VodItem?
    @State private var detailLoading = false
    @State private var detailError = ""
    @State private var droppedEpisodes = 0
    @State private var resolvingEpisode = false
    /* iPad 适配（2026-12-19）：宽屏双栏（左片名 / 来源 / 加入片单，右选源与选集），手机单栏不变。 */
    @State private var pageWidth: CGFloat = 0

    private var current: VodItem {
        if let id = pickedId, let hit = merged.items.first(where: { $0.id == id }) { return hit }
        return merged.items[0]
    }

    private var currentSource: VodSource? {
        vodSources.source(id: current.sourceId)
    }

    /// 详情返回的选集优先；详情失败时退回列表线路，但界面会明确标注（不假装详情成功）。
    private var displayLines: (lines: [VodLine], dropped: Int, unresolved: Int) {
        let base = (detailItem?.sourceId == current.sourceId && detailItem?.vodId == current.vodId
                    && !(detailItem?.lines.isEmpty ?? true)) ? detailItem!.lines : current.lines
        return VodPlaybackSupport.sanitize(base)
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

    /// 本地清单里的同一部片：片名对得上、年份（两边都能取到时）也一致。
    /// 命中就**不建片单条目**，直接指向本地详情 —— 主 App 优先，打卡/逐集面板都在那边。
    private var localHit: (key: String, item: Item)? {
        let k = MatchKey.norm(merged.name)
        let y = VodMerge.firstYear(merged.year)
        var fallback: (key: String, item: Item)?
        for list in store.lists {
            for item in list.items where item.matchKey == k {
                guard let y else { return (key: list.storageKey, item: item) }
                if let iy = VodMerge.firstYear(item.year) {
                    if iy == y { return (key: list.storageKey, item: item) }
                } else if fallback == nil {
                    fallback = (key: list.storageKey, item: item)
                }
            }
        }
        return fallback
    }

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
        .navigationTitle(merged.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .task(id: current.id) { await loadDetail() }
        .fullScreenCover(item: $playTarget) { target in
            /* 修复六：同 HomeDetailView，勿在此 ignoresSafeArea，功能栏要靠安全区避开状态栏。 */
            VodPlayerSheet(target: target,
                           promptText: { promptMessage(for: target) },
                           onConfirm: { confirmPlayback($0) },
                           onProgress: { pos, dur in recordProgress(target, pos, dur) })
        }
    }

    /* iPad 适配（2026-12-19）：宽屏双栏 —— 左片名 / 来源 / 加入片单，右选源、线路与选集。
     * 手机（<700）保持改造前的单栏顺序。 */
    private var narrowBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if merged.items.count > 1 { sourceChips }
            playbackCard
            actionArea
        }
    }

    private var wideBody: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                header
                actionArea
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 12) {
                if merged.items.count > 1 { sourceChips }
                playbackCard
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            PosterView(path: merged.pic, height: 150, corner: 8)
                .frame(width: 100)
            VStack(alignment: .leading, spacing: 4) {
                Text(merged.name)
                    .scaledFont(17, weight: .semibold)
                    .foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if !merged.year.isEmpty {
                    Text(merged.year)
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                }
                Text("\(merged.items.count) 个源有这部片")
                    .scaledFont(11)
                    .foregroundColor(Theme.sub)
                if let e = linkEntry {
                    Text("已在我的片单（\(e.title)）· 播到节点会问要不要标记")
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("不在我的片单 · 只播放，不写打卡")
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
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
                            .scaledFont(11, weight: current.id == item.id ? .semibold : .regular)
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
                    .scaledFont(12, weight: .semibold)
                    .foregroundColor(Theme.text)
                Spacer()
                Text(current.sourceName)
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
            }

            if detailLoading {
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

            let clean = displayLines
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
                Text(detailLoading ? "详情返回后才有选集。" : "这个源没有可播放的线路。")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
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
                                        .scaledFont(11, weight: lineIndex == idx ? .semibold : .regular)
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
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5),
                              spacing: 6) {
                        ForEach(Array(eps.enumerated()), id: \.offset) { offset, ep in
                            Button {
                                play(ep, index: offset + 1,
                                     lineName: lines[idx].name, lineCount: eps.count)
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
    }

    // MARK: - 加入我的片单（第六批第 3 步）

    /// 三个状态，按「主 App 优先」排序：
    ///   1. 本地清单里有同一部片 → 直接给「查看详情」入口，不建第二个条目；
    ///   2. 已在「我的片单」→ 已加入（点一下移除，与详情页同一套）；
    ///   3. 都没有 → 加入我的片单。
    @ViewBuilder
    private var actionArea: some View {
        if let hit = localHit {
            NavigationLink {
                HomeDetailView(item: hit.item, listKey: hit.key)
            } label: {
                actionLabel("已在本地清单 · 查看详情", icon: "checkmark", done: true)
            }
            .buttonStyle(.plain)
            Text("这部片在 App 的本地清单里：打卡、逐集面板都以本地条目为准，不重复建片单条目。")
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
                .fixedSize(horizontal: false, vertical: true)
        } else if let e = linkEntry {
            Button {
                watchlist.remove(id: e.id)
            } label: {
                actionLabel("已加入我的片单 · 点此移除", icon: "checkmark", done: true)
            }
            .buttonStyle(.plain)
        } else {
            Button {
                addToWatchlist()
            } label: {
                actionLabel("加入我的片单", icon: "plus", done: false)
            }
            .buttonStyle(.plain)
            Text("片名 / 年份 / 海报用源里的数据；季集留空，打开详情时按豆瓣集数回填 —— 不按线路集数编季结构。")
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func actionLabel(_ title: String, icon: String, done: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .scaledFont(13, weight: .bold)
            Text(title)
                .scaledFont(14, weight: .semibold)
        }
        .foregroundColor(done ? Theme.sub : .white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(done ? Theme.cardHi : Theme.red)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// 只写存档里已有的可选字段：title / type / year / cover（远程 vod_pic）。
    /// type 由「线路里有没有多集」判断 —— 源接口没有电影/剧集字段；
    /// seasons 故意不写：线路集数不等于正片季集，编错了逐集打卡会记错集。
    private func addToWatchlist() {
        let series = current.lines.contains { $0.episodes.count > 1 }
        watchlist.add(title: merged.name,
                      type: series ? "剧集" : "电影",
                      year: merged.year,
                      cover: merged.pic)
    }

    /// B2：选集前按源 + vodId 走一次 detail；详情失败时保留列表线路并明确提示。
    private func loadDetail() async {
        detailItem = nil
        detailError = ""
        droppedEpisodes = 0
        guard let src = currentSource else {
            detailError = "这个源已被删除，无法读取详情。"
            return
        }
        detailLoading = true
        defer { detailLoading = false }
        do {
            let item = try await VodClient.shared.detail(source: src, vodId: current.vodId)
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

    private func play(_ ep: VodEpisode, index: Int, lineName: String, lineCount: Int) {
        guard let u = URL(string: ep.url), VodPlaybackSupport.canPlay(u) else {
            playError = "该地址不支持播放"
            return
        }
        playError = ""
        if VodPlaybackSupport.isDirectMedia(u) {
            present(u, ep: ep, index: index, lineName: lineName, lineCount: lineCount)
            return
        }
        guard let src = currentSource, src.kind == .js else {
            playError = "该地址不是 m3u8/mp4 直链，MacCMS 源无法再解析。"
            return
        }
        resolvingEpisode = true
        Task { @MainActor in
            defer { resolvingEpisode = false }
            do {
                guard let resolved = try await VodClient.shared.play(source: src,
                                                                     flag: lineName,
                                                                     id: ep.url) else {
                    playError = "这一集需要外部解析接口才能拿到直链，App 不内置解析，无法播放。"
                    return
                }
                present(resolved, ep: ep, index: index, lineName: lineName, lineCount: lineCount)
            } catch {
                playError = "解析直链失败：\(error.localizedDescription)"
            }
        }
    }

    private func present(_ url: URL, ep: VodEpisode, index: Int, lineName: String, lineCount: Int) {
        playTarget = PlayTarget(url: url,
                                episodeIndex: index,
                                episodeName: ep.name,
                                lineName: lineName,
                                lineCount: lineCount,
                                promptOn: linkEntry?.isSeries == true ? .ninety : .ended,
                                danmakuTitle: merged.name,
                                danmakuYear: VodMerge.firstYear(merged.year),
                                danmakuSeason: nil,
                                danmakuEpisode: linkEntry?.isSeries == true ? index : nil)
    }

    /// 第七批第 6 步：点播 tab 里播过的片，如果已在「我的片单」里（linkEntry），
    /// 也记下位置 —— 这样首页详情页的「继续」和「我的 → 最近观看」都能接上。
    /// 不在片单里的片没有打卡落点，本步不记（PR 里写明这条边界）。
    private func recordProgress(_ target: PlayTarget, _ position: Double, _ duration: Double) {
        guard let e = linkEntry else { return }
        let slot = localSlot(for: target)
        PlayProgressStore.shared.record(PlayMark(key: WatchlistStore.storageKey,
                                                 itemId: e.id,
                                                 title: merged.name,
                                                 cover: merged.pic,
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
                                                 channel: currentSource?.channel))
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
