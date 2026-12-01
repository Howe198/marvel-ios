import SwiftUI

/* 片单首页：顶部搜索 → 影片卡片流。
 * 对应网页版 web/index.html 的首页（搜索栏 + 海报墙），2026-12-01 按用户真机反馈改造：
 *
 *   ① 顶部搜索栏：与网页版同一处候选来源（豆瓣 j/subject_suggest）、同样 380ms 防抖、
 *      最多 6 条候选、片名后带年份（网页版 sugRender 的口径）。点候选 → 进详情页。
 *   ② 剧照**完整显示**：原来的行内小卡是 42×60 的 fill 裁切，这里改成按原始比例 fit 的
 *      大卡（高度固定、宽度自适应），不再裁掉关键画面。
 *   ③ 点卡片进详情页（新 HomeDetailView），列表行上的勾选圆点仍然直接可点 ——
 *      打卡是最高频动作，不该被详情页多挡一层。
 *
 * 首页展示哪些条目：沿用首版口径，8 个清单的条目按清单顺序铺开；「我的片单」的条目
 * 排在最前（用户自己加的最该看见）。
 */
struct ShelfView: View {
    @ObservedObject private var store = DataStore.shared
    @ObservedObject private var progress = ProgressStore.shared
    @ObservedObject private var watchlist = WatchlistStore.shared

    /// 搜索框内容与候选
    @State private var query = ""
    @State private var suggestions: [DoubanClient.Suggestion] = []
    @State private var sugLoading = false
    @State private var sugSeq = 0
    @State private var debounce: Task<Void, Never>?
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        searchBar

                        if !suggestions.isEmpty {
                            suggestionList
                        } else {
                            // 有候选时先看候选，不把整页内容挤在下面
                            content
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("片单")
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(Theme.bg, for: .navigationBar)
        }
    }

    // MARK: - 搜索

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundColor(Theme.dim)
            TextField("搜片名，加入我的片单", text: $query)
                .font(.system(size: 14))
                .foregroundColor(Theme.text)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onChange(of: query) { _, v in scheduleSuggest(v) }
                .onSubmit { scheduleSuggest(query, immediate: true) }
            if sugLoading {
                ProgressView().scaleEffect(0.6).tint(Theme.dim)
            } else if !query.isEmpty {
                Button {
                    query = ""
                    suggestions = []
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

    /* 与网页版同一套触发条件：2–30 字、不是链接、不含「《」，停顿 380ms 才查。
     * 这些边界不是随手写的 —— 网页版注释里写明：整句/链接/书名号一律不查，
     * 否则会把整段盘点文案丢给 suggest，返回一堆无关候选。 */
    private func scheduleSuggest(_ raw: String, immediate: Bool = false) {
        debounce?.cancel()
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2, t.count <= 30, !t.lowercased().hasPrefix("http"),
              !t.contains("《") else {
            suggestions = []
            sugLoading = false
            return
        }
        debounce = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 380_000_000)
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
            guard seq == sugSeq else { return }
            await MainActor.run {
                suggestions = list
                sugLoading = false
            }
        } catch {
            guard seq == sugSeq else { return }
            // 搜不到/没网就收起下拉，不演成「这部片不存在」（网页版 sugClose 同义）
            await MainActor.run {
                suggestions = []
                sugLoading = false
            }
        }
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
                            Text("已在片单")
                                .font(.system(size: 10))
                                .foregroundColor(Theme.dim)
                        } else {
                            Text("＋ 加入")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(Theme.red)
                        }
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if s.id != suggestions.last?.id {
                    Divider().background(Theme.line)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if let err = store.loadError {
            Text(err)
                .font(.system(size: 12))
                .foregroundColor(Theme.red)
                .padding(.top, 30)
        }

        // 我的片单排最前：用户自己加的最该看见
        if !watchlist.entries.isEmpty, let myList = store.list("movies") {
            sectionHeader("我的片单", count: watchlist.entries.count)
            ForEach(store.watchlistItems()) { item in
                card(item, listKey: myList.key)
            }
        }

        ForEach(store.lists.filter { $0.storageKey != WatchlistStore.storageKey }) { list in
            sectionHeader(list.short.isEmpty ? list.title : list.short, count: list.count)
            ForEach(list.items) { item in
                card(item, listKey: list.key)
            }
        }
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.text)
            Spacer()
            Text("\(count) 部")
                .font(.system(size: 11))
                .foregroundColor(Theme.dim)
                .monospacedDigit()
        }
        .padding(.top, 8)
    }

    /// 一张完整剧照卡：海报按比例完整显示 + 片名/评分 + 右上角勾选。
    /// 点卡片进详情，点右下角的圆圈直接打卡。
    private func card(_ item: Item, listKey: String) -> some View {
        let done = progress.isDone(listKey, item.id)
        return NavigationLink {
            HomeDetailView(item: item, listKey: listKey)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .topTrailing) {
                    PosterView(path: item.cover.isEmpty ? (item.coverRemote ?? "") : item.cover,
                               height: 190, corner: 10, fit: true)
                    Button {
                        progress.toggle(listKey, item.id)
                    } label: {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20))
                            .foregroundColor(done ? Theme.red : Color.white.opacity(0.85))
                            .padding(7)
                            .background(Color.black.opacity(0.35))
                            .clipShape(Circle())
                            .padding(8)
                    }
                    .buttonStyle(.plain)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(done ? Theme.dim : Theme.text)
                        .lineLimit(2)
                    Spacer(minLength: 6)
                    Text(item.douban)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.sub)
                        .monospacedDigit()
                }
                if !item.meta.isEmpty {
                    Text(item.meta)
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dim)
                        .lineLimit(1)
                }
            }
            .padding(10)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/* 封面视图：本地图优先（AppData/img/），否则走远程 URL（我的片单里的豆瓣封面）。
 * fit = true 时按比例完整显示（首页要求「剧照完整显示，不裁切关键画面」）；
 * fit = false 时 fill + 裁切（小缩略图用，列表里用这个）。
 * 远程图失败时退成首字块，不留破图。 */
struct PosterView: View {
    let path: String
    let height: CGFloat
    var corner: CGFloat = 8
    var fit: Bool = false

    @State private var remote: UIImage?
    @State private var failed = false

    private var isRemote: Bool { path.lowercased().hasPrefix("http") }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Theme.cardHi)

            if let local = isRemote ? nil : PosterCache.shared.image(path) {
                image(local)
            } else if let remote {
                image(remote)
            } else if failed || path.isEmpty || isRemote == false {
                placeholder
            }
        }
        .frame(height: height)
        .task(id: path) { await loadRemote() }
    }

    @ViewBuilder
    private func image(_ img: UIImage) -> some View {
        if fit {
            // 完整显示：高度吃满、宽度按比例，超出部分由外层裁掉横向（竖向一定完整）
            Image(uiImage: img)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity)
        } else {
            Image(uiImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
        }
    }

    private var placeholder: some View {
        Text("🎬").font(.system(size: 22)).foregroundColor(Theme.dim)
    }

    private func loadRemote() async {
        guard isRemote, remote == nil, !failed else { return }
        guard let u = URL(string: path) else { failed = true; return }
        var req = URLRequest(url: u)
        req.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                     forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let img = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
            remote = img
        } catch {
            failed = true
        }
    }
}
