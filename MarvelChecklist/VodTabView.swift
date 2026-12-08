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
    /* 第八批第 6 步：键盘自动收起。只让输入框自己失焦，不监听键盘通知、不动 UIKit。 */
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                if store.activeSources.isEmpty {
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
            model.loadLatest(sources: store.activeSources)
            /* 第八批第 3 步：分类 chips 直接排在搜索栏下，进 tab 就得有名字可点。
             * 仍然走 VodBrowseModel 的串行限速与内存缓存，不是全量预同步。 */
            model.loadCategories(sources: store.activeSources)
        }
        .onChange(of: store.sources) { _, _ in
            // 源增删改后回来：结果全部作废重拉，不留在旧源的结果上
            model.invalidate()
            pickedCategory = nil
            model.loadLatest(sources: store.activeSources)
            if mode == 1 { model.loadCategories(sources: store.activeSources, force: true) }
        }
    }

    // MARK: - 空态

    private var emptyState: some View {
        VStack(spacing: 10) {
            Text(store.sources.isEmpty ? "还没有点播源" : "没有启用的点播源")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(Theme.text)
            Text(store.sources.isEmpty ? "点播片库靠你自己添加的源来供片；App 不内置任何源地址。"
                                       : "源都停用了。去「点播源」里恢复启用，或添加 / 同步新的源。")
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
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 30)
        }
        /* 第八批第 6 步：结果列表一滚动就收键盘（SwiftUI 自带口径，不自己算偏移）。 */
        .scrollDismissesKeyboard(.immediately)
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
                        .font(.system(size: 13))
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
                .font(.system(size: 12, weight: .semibold))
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
                            .font(.system(size: 10))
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
            Text(title)
                .font(.system(size: 11, weight: on ? .semibold : .regular))
                .foregroundColor(on ? .white : Theme.sub)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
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
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dimText)
            } else if model.latest.isEmpty {
                Text("各源最新一页都没有可显示的条目。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.sub)
            } else {
                /* 第八批第 3 步：最近更新改 3 列 2:3 网格（原来是一行一张的长列表）。 */
                vodGrid(model.latest)
                if model.latestLoading {
                    Text("已取 \(model.latestDone) / \(model.latestTotal) 个源")
                        .font(.system(size: 10))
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
                    .font(.system(size: 11))
                    .foregroundColor(Theme.sub)
            }
            errorNotes(model.categoryErrors)

            if model.category != nil {
                if model.categoryItems.isEmpty && model.categoryLoading {
                    Text("正在按分类拉取各源…")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.dimText)
                }
                vodGrid(model.categoryItems)
                HStack(spacing: 8) {
                    if model.categoryLoading {
                        ProgressView().scaleEffect(0.6).tint(Theme.dim)
                        Text("已取 \(model.categoryDone) / \(model.categoryTotal) 个源")
                            .font(.system(size: 10))
                            .foregroundColor(Theme.dimText)
                    } else if model.categoryCanLoadMore {
                        Button("加载更多") { model.loadMoreCategory() }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Theme.redText)
                            .buttonStyle(.plain)
                    } else if !model.categoryItems.isEmpty {
                        Text("没有更多了")
                            .font(.system(size: 10))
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
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dimText)
                        .monospacedDigit()
                    Button("取消") { model.cancelSearch() }
                        .font(.system(size: 11))
                        .foregroundColor(Theme.redText)
                        .buttonStyle(.plain)
                } else if model.searchFinished {
                    Text("已查 \(model.searchTotal) 个源")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dimText)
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
                        /* 第八批第 6 步：点结果进详情时收键盘（与滚动收起同一套口径）。 */
                        .simultaneousGesture(TapGesture().onEnded { searchFocused = false })
                    }
                }
            }
            if model.searchFinished && model.searchGroups.isEmpty && model.searchErrors.isEmpty {
                Text("已查 \(model.searchTotal) 个源，没有找到「\(model.searchWord)」。")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.sub)
            }
            errorNotes(model.searchErrors)
        }
    }

    private func runSearch() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        model.search(q, sources: store.activeSources)
    }

    // MARK: - 列表行

    /* 第八批第 3 步：3 列 2:3 海报网格（与首页网格同尺寸口径）。
     * 卡片只留：海报 / 片名（≤2 行）/ 一行「年份 · 更新备注」。
     * 「N 个源」不再进网格 —— 那是详情里才需要的信息。 */
    private var gridWidth: CGFloat {
        max(72, (UIScreen.main.bounds.width - 32 - 20) / 3)
    }

    private func vodGrid(_ list: [VodMergedItem]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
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
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Theme.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if !meta.isEmpty {
                Text(meta.joined(separator: " · "))
                    .font(.system(size: 10))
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
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if !year.isEmpty {
                        Text(year)
                            .font(.system(size: 10))
                            .foregroundColor(Theme.dimText)
                    }
                    Text(note)
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dimText)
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
    @ObservedObject private var store = DataStore.shared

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
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if merged.items.count > 1 { sourceChips }
                    playbackCard
                    actionArea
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
                           onConfirm: { confirmPlayback($0) },
                           onProgress: { pos, dur in recordProgress(target, pos, dur) })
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
                        .foregroundColor(Theme.dimText)
                }
                Text("\(merged.items.count) 个源有这部片")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.sub)
                if let e = linkEntry {
                    Text("已在我的片单（\(e.title)）· 播到节点会问要不要标记")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dimText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("不在我的片单 · 只播放，不写打卡")
                        .font(.system(size: 10))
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
                    .foregroundColor(Theme.dimText)
            }

            let lines = current.lines
            if lines.isEmpty {
                Text("这个源返回的条目没有播放地址。")
                    .font(.system(size: 10))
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
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(Theme.text)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 32)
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
                .font(.system(size: 10))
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
                .font(.system(size: 10))
                .foregroundColor(Theme.dimText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func actionLabel(_ title: String, icon: String, done: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
            Text(title)
                .font(.system(size: 14, weight: .semibold))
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
                                                 finished: false))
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
