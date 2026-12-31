import SwiftUI
import Foundation

/* 「我的片单」tab —— 用户自己加入的待看影片。
 *
 * 数据就是第 1 步「加入我的片单」写进去的那批（复用小程序 mcu_movies_v1 的条目形状）。
 * 本页提供三件事：
 *   · 列表：只显示待看（未勾选）的在前，已勾的沉到底（与清单页「看完沉底」同一口径）；
 *   · 移除：左滑或行尾的 ✕，二次确认后删除条目（连同它的打卡记录一起清掉，
 *     否则下次同名再加回来会「一出生就是已看」）；
 *   · 标记已看：写进 ProgressStore 的 mcu_movies_v1 —— 与其它清单同一条登记，
 *     所以在「片单 / 专题」里看到同一条也是已看，统计与徽章立刻跟着变。
 *
 * 这里不复制 ItemRowView：那个组件是「随便点哪儿都打卡」，
 * 而本页的主操作是移除与标记已看，误触代价高（删了就没），所以单独写一行。
 */
struct WatchlistView: View {
    @ObservedObject private var progress = ProgressStore.shared
    @ObservedObject private var watchlist = WatchlistStore.shared
    @ObservedObject private var store = DataStore.shared
    /// 第七批第 7 步：片单剧集「有新集」提示（只存本机，打开 App 时检查）。
    @ObservedObject private var updates = UpdateAlertStore.shared

    @State private var pendingDelete: WatchlistStore.Entry?
    @State private var showDeleteConfirm = false

    /// 搜索（从首页移过来）：加片的落点在这里，搜索就该在这儿。
    @State private var query = ""
    @State private var suggestions: [DoubanClient.Suggestion] = []
    @State private var sugLoading = false
    @State private var sugFailed = false
    @State private var sugSeq = 0
    @State private var debounce: Task<Void, Never>?
    @FocusState private var searchFocused: Bool
    /* iPad 适配（2026-12-19）：宽度决定左右边距与内容上限，手机仍是 16pt、单列铺满。 */
    @State private var pageWidth: CGFloat = 0

    /// 行模型：用具名结构体而不是元组 —— 元组在 sort 闭包里取 .entry/.done 时
    /// Swift 推不出成员名（CI 报 cannot infer type of closure parameter）。
    private struct Row: Identifiable {
        let entry: WatchlistStore.Entry
        let done: Bool
        var id: String { entry.id }
    }

    private var rows: [Row] {
        watchlist.entries
            .map { Row(entry: $0, done: progress.isDone(WatchlistStore.storageKey, $0.id)) }
            // 未看的在前、已看沉底；同组内按加入时间倒序（最近加的在上）
            .sorted { a, b in
                if a.done != b.done { return !a.done }
                return a.entry.added > b.entry.added
            }
    }

    private var doneCount: Int {
        watchlist.entries.filter { progress.isDone(WatchlistStore.storageKey, $0.id) }.count
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()

                ScrollView {
                    LazyVStack(spacing: 10) {
                        searchBar

                        if !suggestions.isEmpty {
                            suggestionList
                        } else {
                            if sugFailed && searchActive {
                                searchFailed
                            }
                            header
                            openFilmCatalogSection

                            if rows.isEmpty {
                                emptyState
                            }

                            ForEach(rows) { row in
                                WatchRow(
                                    entry: row.entry,
                                    done: row.done,
                                    update: updates.hit(for: row.entry.id)?.latest,
                                    onAck: { updates.acknowledge(row.entry.id) },
                                    onToggle: { progress.toggle(WatchlistStore.storageKey, row.entry.id) },
                                    onDelete: {
                                        pendingDelete = row.entry
                                        showDeleteConfirm = true
                                    }
                                )
                            }

                            if !watchlist.entries.isEmpty {
                                Text("列表存在本机，导出存档时会一并带走。")
                                    .scaledFont(11)
                                    .foregroundColor(Theme.dimText)
                                    .padding(.top, 6)
                            }
                        }
                    }
                    .padding(.horizontal, Layout.hPadding(pageWidth))
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                    .contentColumn()
                }
                /* 第八批第 6 步：滚动即收键盘。 */
                .scrollDismissesKeyboard(.immediately)
            }
            .readPageWidth(into: $pageWidth)
            .navigationTitle("我的片单")
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .alert("从我的片单移除？", isPresented: $showDeleteConfirm) {
                Button("移除", role: .destructive) {
                    if let e = pendingDelete {
                        // 连打卡记录一起清：否则同名再加回来会「一出生就是已看」
                        if let _ = progress.done[WatchlistStore.storageKey]?[e.id] {
                            progress.toggle(WatchlistStore.storageKey, e.id)
                        }
                        watchlist.remove(id: e.id)
                    }
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            } message: {
                Text(pendingDelete.map { "《\($0.title)》会从待看列表里删掉，已看的记录也一并清除。" } ?? "")
            }
        }
    }

    // Official web catalogs are links, never playable MacCMS sources or watchlist entries.
    private struct OpenFilmItem: Decodable, Identifiable {
        let name: String
        let url: URL
        let type: String
        var id: String { url.absoluteString }
    }
    private struct OpenFilmCatalog: Decodable {
        let schema: Int
        let kind: String
        let items: [OpenFilmItem]
    }
    private static let openFilmURL = "https://raw.githubusercontent.com/Howe198/open-cinema-catalog/main/catalog.json"
    private static let openFilmDefaults: [OpenFilmItem] = [
            ("WikiFlix — 公开授权及公版电影", "https://commons.wikimedia.org/wiki/User:Spinster/WikiFlix"),
            ("Blender Studio 开放电影", "https://studio.blender.org/films/"),
            ("Wikimedia Commons 公版影片", "https://commons.wikimedia.org/wiki/Category:Videos_of_films_in_the_public_domain"),
    ].compactMap { item in
        URL(string: item.1).map { OpenFilmItem(name: item.0, url: $0, type: "official_web_catalog") }
    }
    @State private var openFilmItems: [OpenFilmItem] = WatchlistView.openFilmDefaults
    @State private var openFilmExpanded = false
    @State private var openFilmLoading = false
    @State private var openFilmStatus = ""

    private var openFilmCatalogSection: some View {
        DisclosureGroup("开放影视 · 正规网页目录", isExpanded: $openFilmExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                Text("开放电影网站入口，不属于 JSON 点播源。点击在浏览器观看。")
                    .scaledFont(12).foregroundColor(Theme.dimText)
                ForEach(openFilmItems) { item in
                    Link(destination: item.url) {
                        Label(item.name, systemImage: "arrow.up.right.square")
                            .scaledFont(13)
                    }
                }
                Button(openFilmLoading ? "刷新中…" : "刷新共享目录") {
                    Task { await refreshOpenFilmCatalog() }
                }
                .disabled(openFilmLoading)
                if !openFilmStatus.isEmpty {
                    Text(openFilmStatus).scaledFont(11).foregroundColor(Theme.dimText)
                }
            }
            .padding(.vertical, 8)
        }
        .scaledFont(13)
        .padding(12)
        .accessibilityIdentifier("watchlist-open-film-catalog")
    }

    @MainActor
    private func refreshOpenFilmCatalog() async {
        guard !openFilmLoading, let url = URL(string: Self.openFilmURL) else { return }
        openFilmLoading = true
        defer { openFilmLoading = false }
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url == url, data.count <= 32_000 else {
                openFilmStatus = "刷新失败，保留现有目录。"; return
            }
            let catalog = try JSONDecoder().decode(OpenFilmCatalog.self, from: data)
            let allowed = Set(["commons.wikimedia.org", "studio.blender.org"])
            guard catalog.schema == 1, catalog.kind == "official_web_catalog",
                  !catalog.items.isEmpty, catalog.items.count <= 30,
                  Set(catalog.items.map(\.id)).count == catalog.items.count,
                  catalog.items.allSatisfy({
                      $0.type == "official_web_catalog" && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && $0.name.count <= 160 && $0.url.scheme == "https"
                      && allowed.contains($0.url.host ?? "") && $0.url.user == nil
                      && $0.url.password == nil && $0.url.port == nil
                  }) else { openFilmStatus = "目录格式异常，保留现有目录。"; return }
            openFilmItems = catalog.items
            openFilmStatus = "共享目录已刷新"
        } catch {
            openFilmStatus = "刷新失败，保留现有目录。"
        }
    }

    // MARK: - 搜索（原先在首页，第 2 步移到这里）

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .scaledFont(14)
                .foregroundColor(Theme.dim)
            TextField("搜片名，加入我的片单", text: $query)
                .scaledFont(14)
                .foregroundColor(Theme.text)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onChange(of: query) { _, v in scheduleSuggest(v) }
                /* 第八批第 6 步：提交后收键盘（与首页同一套口径）。 */
                .onSubmit {
                    searchFocused = false
                    scheduleSuggest(query, immediate: true)
                }
            if sugLoading {
                ProgressView().scaleEffect(0.6).tint(Theme.dim)
            } else if !query.isEmpty {
                Button {
                    query = ""
                    suggestions = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .scaledFont(14)
                        .foregroundColor(Theme.dim)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Theme.card)
        .clipShape(Capsule())
    }

    /// 与网页版同一套触发条件：2–30 字、不是链接、不含「《」。
    private var searchActive: Bool {
        let t = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count >= 2 && t.count <= 30
            && !t.lowercased().hasPrefix("http") && !t.contains("《")
    }

    /* 触发条件不变，停顿 380ms → 300ms；请求节流在 DoubanClient（全局 400ms）。 */
    private func scheduleSuggest(_ raw: String, immediate: Bool = false) {
        debounce?.cancel()
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2, t.count <= 30, !t.lowercased().hasPrefix("http"),
              !t.contains("《") else {
            suggestions = []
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
            guard seq == sugSeq else { return }   // 旧请求不得覆盖新关键词
            await MainActor.run { suggestions = list; sugLoading = false; sugFailed = false }
        } catch {
            guard seq == sugSeq else { return }
            await MainActor.run { suggestions = []; sugLoading = false; sugFailed = true }
        }
    }

    private var searchFailed: some View {
        Button {
            scheduleSuggest(query, immediate: true)
        } label: {
            VStack(spacing: 5) {
                Text("搜索没连上")
                    .scaledFont(13, weight: .semibold)
                    .foregroundColor(Theme.text)
                Text("点此重试。豆瓣搜索接口可能限流，隔几秒再试也行。")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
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
                                .scaledFont(13, weight: .medium)
                                .foregroundColor(Theme.text)
                                .lineLimit(1)
                            Text([s.year, s.isSeries ? "剧集" : "电影"].filter { !$0.isEmpty }.joined(separator: " · "))
                                .scaledFont(11)
                                .foregroundColor(Theme.dimText)
                        }
                        Spacer()
                        if watchlist.contains(doubanId: s.id) || watchlist.contains(title: s.title) {
                            Text("已在片单").scaledFont(11).foregroundColor(Theme.dimText)
                        } else {
                            Text("＋ 加入").scaledFont(11, weight: .medium).foregroundColor(Theme.redText)
                        }
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                /* 第八批第 6 步：点候选进详情时收键盘。 */
                .simultaneousGesture(TapGesture().onEnded { searchFocused = false })
                if s.id != suggestions.last?.id { Divider().background(Theme.line) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("待看 \(watchlist.entries.count - doneCount) 部")
                .scaledFont(13, weight: .semibold)
                .foregroundColor(Theme.text)
            Spacer()
            HStack(spacing: 8) {
                if !updates.pending.isEmpty {
                    Text("\(updates.pending.count) 部有更新")
                        .scaledFont(11, weight: .medium)
                        .foregroundColor(Theme.redText)
                }
                if doneCount > 0 {
                    Text("已看 \(doneCount)")
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                }
            }
        }
        .padding(.bottom, 2)
    }

    /// 空态要给**下一步做什么**，不是一句「暂无数据」
    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("还没有待看的片子")
                .scaledFont(14, weight: .semibold)
                .foregroundColor(Theme.text)
            Text("用本页顶部的搜索框搜片名 → 点开详情 → 「加入我的片单」。")
                .scaledFont(12)
                .foregroundColor(Theme.dimText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct WatchRow: View {
    let entry: WatchlistStore.Entry
    let done: Bool
    /// 源上的最新集数；nil = 没有提示。只来自本机记录，打开 App 时检查。
    let update: Int?
    let onAck: () -> Void
    let onToggle: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 11) {
                /* 海报 + 文字整块是详情入口；打卡 / 删除 / 更新提示仍是兄弟按钮，
                 * 不塞进 NavigationLink 的 label —— 否则手势互抢，点打卡可能跳详情。 */
                NavigationLink {
                    detail
                } label: {
                    HStack(spacing: 11) {
                        // 海报：本地清单条目带过来的本地图优先，其次远程豆瓣封面
                        PosterView(path: entry.cover.isEmpty ? entry.coverRemote : entry.cover, height: 68, corner: 6)
                            .frame(width: 48)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.title)
                                .scaledFont(14, weight: .medium)
                                .foregroundColor(done ? Theme.dimText : Theme.text)
                                .lineLimit(2)
                            let bits = [entry.year, entry.type, entry.d.isEmpty ? "" : "豆瓣 \(RateText.one(entry.d))"]
                                .filter { !$0.isEmpty }
                            if !bits.isEmpty {
                                Text(bits.joined(separator: " · "))
                                    .scaledFont(11)
                                    .foregroundColor(Theme.dimText)
                                    .lineLimit(1)
                            }
                            if !entry.note.isEmpty {
                                Text(entry.note)
                                    .scaledFont(11)
                                    .foregroundColor(Theme.sub)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("watch-detail-link-\(entry.id)")

                // 标记已看：与清单页的勾选是同一份记录
                Button(action: onToggle) {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .scaledFont(20)
                        .foregroundColor(done ? Theme.red : Theme.dim)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(done ? "打卡：取消已看" : "打卡：标记已看")
                .accessibilityAddTraits(done ? .isSelected : [])

                Button(action: onDelete) {
                    Image(systemName: "xmark")
                        .scaledFont(11, weight: .bold)
                        .foregroundColor(Theme.dim)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("从片单移除")
            }

            // 更新提示放在内容行下面：不挤占片名，也不让「点掉」和进详情抢手势。
            if let up = update {
                Button(action: onAck) {
                    HStack(spacing: 4) {
                        Circle().fill(Theme.red).frame(width: 6, height: 6)
                        Text("更新到第 \(up) 集")
                            .scaledFont(11, weight: .semibold)
                            .foregroundColor(Theme.redText)
                        Text("点掉")
                            .scaledFont(11)
                            .foregroundColor(Theme.dimText)
                    }
                    .padding(.vertical, 1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 59)
                .accessibilityIdentifier("update-badge-\(entry.id)")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// 已加条目 → 详情。HomeDetailView 通过「片单里有同 id/同片名」识别出
    /// watchlistEntry，逐集面板与播放都走它已经支持的那条分支。
    private var detail: some View {
        HomeDetailView(suggestion: DoubanClient.Suggestion(
            id: entry.doubanId, title: entry.title, subTitle: "", year: entry.year,
            type: entry.isSeries ? "tv" : "movie",
            cover: entry.coverRemote, episode: 0))
    }
}
