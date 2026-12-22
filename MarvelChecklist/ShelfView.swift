import SwiftUI

/* 片单首页：顶部搜索 → 影片卡片流。
 * 对应网页版 web/index.html 的首页（搜索栏 + 海报墙），2026-12-01 按用户真机反馈改造：
 *
 *   ① 搜索栏已移到「我的片单」tab（第 2 步）：那边是「加片」的落点，
 *      放在首页会让首页同时承担浏览与添加两件事。
 *   ② 剧照**完整显示**：原来的行内小卡是 42×60 的 fill 裁切，这里改成按原始比例 fit 的
 *      大卡（高度固定、宽度自适应），不再裁掉关键画面。
 *   ③ 点卡片进详情页（新 HomeDetailView），列表行上的勾选圆点仍然直接可点 ——
 *      打卡是最高频动作，不该被详情页多挡一层。
 *
 * 首页展示哪些条目：8 个清单的条目按清单顺序铺开；「我的片单」的条目排在最前。
 * 第 2 步后 8 个清单也进了「专题」tab，这里保留完整浏览入口（两边都能进同一份清单）。
 */
struct ShelfView: View {
    @ObservedObject private var store = DataStore.shared
    @ObservedObject private var progress = ProgressStore.shared
    @ObservedObject private var watchlist = WatchlistStore.shared
    /* iPad 适配（2026-12-19）：与五个 tab 同一套边距 / 内容上限（手机仍是 16pt 铺满）。 */
    @State private var pageWidth: CGFloat = 0

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        content
                    }
                    .padding(.horizontal, Layout.hPadding(pageWidth))
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                    .contentColumn()
                }
            }
            .readPageWidth(into: $pageWidth)
            .navigationTitle("片单")
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(Theme.bg, for: .navigationBar)
        }
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if let err = store.loadError {
            Text(err)
                .scaledFont(12)
                .foregroundColor(Theme.redText)
                .padding(.top, 30)
        }

        // 我的片单排最前：用户自己加的最该看见
        if !watchlist.entries.isEmpty, let myList = store.list("movies") {
            sectionHeader("我的片单", count: watchlist.entries.count)
            ForEach(store.watchlistItems()) { item in
                card(item, listKey: myList.storageKey)
            }
        }

        ForEach(store.lists.filter { $0.storageKey != WatchlistStore.storageKey }) { list in
            sectionHeader(list.short.isEmpty ? list.title : list.short, count: list.count)
            ForEach(list.items) { item in
                card(item, listKey: list.storageKey)
            }
        }
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .scaledFont(13, weight: .semibold)
                .foregroundColor(Theme.text)
            Spacer()
            Text("\(count) 部")
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
                .monospacedDigit()
        }
        .padding(.top, 8)
    }

    /// 一张完整剧照卡：海报按比例完整显示 + 片名/评分 + 右上角勾选。
    /// 点卡片进详情，点右下角的圆圈直接打卡。
    private func card(_ item: Item, listKey: String) -> some View {
        let done = progress.isDone(listKey, item.id)
        return ZStack(alignment: .topTrailing) {
            /* NavigationLink 只包卡片内容；打卡按钮是它的**兄弟节点**。
             * 为什么不能把 Button 放进 NavigationLink 的 label：两个按钮叠在一起时
             * 手势会互相抢，点击可能既不打卡也不进详情（真机上表现为「点卡片没反应」）。
             * 拆成兄弟节点后，按钮区域归按钮，其余任意区域都归详情链接。 */
            NavigationLink {
                HomeDetailView(item: item, listKey: listKey)
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    PosterView(path: item.cover.isEmpty ? (item.coverRemote ?? "") : item.cover,
                               height: 190, corner: 10, fit: true)

                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.title)
                            .scaledFont(14, weight: .medium)
                            .foregroundColor(done ? Theme.dimText : Theme.text)
                            .lineLimit(2)
                        Spacer(minLength: 6)
                        Text(RateText.one(item.douban))
                            .scaledFont(11, weight: .semibold)
                            .foregroundColor(Theme.sub)
                            .monospacedDigit()
                    }
                    if !item.meta.isEmpty {
                        Text(item.meta)
                            .scaledFont(11)
                            .foregroundColor(Theme.dimText)
                            .lineLimit(1)
                    }
                }
                .padding(10)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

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
            .accessibilityLabel(done ? "打卡：取消已看" : "打卡：标记已看")
            .accessibilityAddTraits(done ? .isSelected : [])
        }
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
    /* 第八批第 3 步：网格需要固定槽位（宽 × 高）的 aspect-fill 裁剪。
     * 不给 width 时行为与原来完全一致（只固定高度，列表缩略图都走这条）。 */
    var width: CGFloat? = nil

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
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: path) { await loadRemote() }
    }

    @ViewBuilder
    private func image(_ img: UIImage) -> some View {
        if fit {
            // 整图可见：在高度确定的容器里按比例 fit，左右/上下留边，不裁任何一边。
            // 旧实现只给了 maxWidth，宽图在高容器里会向上溢出（表现为「被横向裁切」）。
            Image(uiImage: img)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Image(uiImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
        }
    }

    private var placeholder: some View {
        Text("🎬").scaledFont(22).foregroundColor(Theme.dim)
    }

    private func loadRemote() async {
        guard isRemote, remote == nil, !failed else { return }
        // 同一张封面在候选刷新 / 来回导航时直接命中内存缓存，不再走网络
        if let hit = PosterCache.shared.remoteImage(path) {
            remote = hit
            return
        }
        guard let u = URL(string: path) else { failed = true; return }
        var req = URLRequest(url: u)
        req.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                     forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let img = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
            PosterCache.shared.setRemoteImage(path, img)
            remote = img
        } catch {
            failed = true
        }
    }
}
