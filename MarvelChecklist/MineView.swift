import SwiftUI
import UniformTypeIdentifiers

/* 「我的」tab：统计 / 本月小结 / 徽章 / 存档导入导出 / 关于。
 * 对应小程序 pages/mine（+ utils/stats.js + utils/archive.js，关于页并入本页）。
 *
 * 两条纪律，都是从小程序那边带过来的：
 *   · 「看片时长」是按官方片长累加的**估算**，界面上必须写明 —— 不许让它看起来像真数据。
 *   · 统计全部按 id 去重：endgame 与 beginner 重叠 40 部，直接相加会算出「看了 400 部」这种假数。
 */
struct MineView: View {
    @AppStorage("appearance_mode") private var appearanceMode = "auto"
    @ObservedObject private var store = DataStore.shared
    @ObservedObject private var progress = ProgressStore.shared
    @ObservedObject private var vodSources = VodSourceStore.shared
    /// 第七批第 6 步：最近观看（本机位置记录，不进存档）。
    @ObservedObject private var playMarks = PlayProgressStore.shared
    @ObservedObject private var watchlist = WatchlistStore.shared

    @State private var exporting = false
    @State private var showImporter = false
    @State private var pending: Archive.Payload?
    @State private var pendingDeviceBackup: DevicePlaybackBackup?
    @State private var pendingName = ""
    @State private var showConfirm = false
    @State private var importMode = "merge"
    @State private var alert: AlertText?
    @State private var showAbout = false
    @State private var showPrivacy = false
    @State private var exportFile: URL?
    /// 第七批第 8 步：今晚看什么，抽中的那部（nil = 还没抽）。
    @State private var tonight: TonightPick?
    /* iPad 适配（2026-12-19）：宽度决定左右边距与统计 / 徽章列数（手机仍是 3 / 4 列）。 */
    @State private var pageWidth: CGFloat = 0

    private struct AlertText: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()

                ScrollView {
                    LazyVStack(spacing: 12) {
                        storageHealthCard
                        statsCard
                        monthCard
                        recentCard
                        tonightCard
                        vodCard
                        archiveCard
                        badgesCard
                        appearanceCard
                        aboutCard
                    }
                    .padding(.horizontal, Layout.hPadding(pageWidth))
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                    .contentColumn()
                }
            }
            .readPageWidth(into: $pageWidth)
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .sheet(isPresented: $showAbout) {
                NavigationStack { AboutView() }
            }
            .sheet(isPresented: $showPrivacy) {
                NavigationStack { PrivacyView() }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.json, .plainText],
                          allowsMultipleSelection: false) { result in
                handlePick(result)
            }
            .confirmationDialog(confirmTitle, isPresented: $showConfirm, titleVisibility: .visible) {
                Button("合并到本机") { if pendingDeviceBackup != nil { applyDeviceBackup() } else { apply("merge") } }
                if pendingDeviceBackup == nil { Button("覆盖本机", role: .destructive) { apply("replace") } }
                Button("取消", role: .cancel) { pending = nil; pendingDeviceBackup = nil }
            } message: {
                Text(confirmMessage)
            }
            .alert(item: $alert) { a in
                Alert(title: Text(a.title), message: Text(a.message), dismissButton: .default(Text("好")))
            }
        }
    }

    // MARK: - F1 存储健康

    /// 损坏数据时如实报错，并提供「重试读取 / 放弃损坏数据」；未处理前 save 已被暂停。
    @ViewBuilder private var storageHealthCard: some View {
        if progress.loadError != nil || watchlist.loadError != nil {
            Card(title: "本机数据需要处理", sub: "损坏的存储已暂停写入，原始数据已隔离备份") {
                if let e = progress.loadError {
                    healthRow("打卡进度", e, blocked: progress.storageBlocked,
                              retry: { progress.retryLoad() },
                              discard: { progress.discardCorruptData() },
                              dismiss: { progress.retryLoad() })
                }
                if let e = watchlist.loadError {
                    healthRow("我的片单", e, blocked: watchlist.storageBlocked,
                              retry: { watchlist.retryLoad() },
                              discard: { watchlist.discardCorruptData() },
                              dismiss: { watchlist.clearLoadWarning() })
                }
            }
        }
    }

    private func healthRow(_ title: String, _ message: String, blocked: Bool,
                           retry: @escaping () -> Void,
                           discard: @escaping () -> Void,
                           dismiss: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .scaledFont(12, weight: .semibold)
                .foregroundColor(Theme.text)
            Text(message)
                .scaledFont(11)
                .foregroundColor(Theme.orange)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button("重试读取", action: retry)
                    .scaledFont(11, weight: .semibold)
                    .foregroundColor(Theme.orange)
                if blocked {
                    Button("放弃损坏数据", role: .destructive, action: discard)
                        .scaledFont(11)
                } else {
                    Button("知道了", action: dismiss)
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                }
            }
        }
        .padding(.top, 4)
    }

    // MARK: - 统计

    private var statsCard: some View {
        let s = progress.summarize(store.lists)
        let streak = progress.streakAll(store.lists)
        return Card(title: "我的记录", sub: "连续打卡 \(streak) 天") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                     count: Layout.statColumns(pageWidth)), spacing: 12) {
                cell("\(s.films)", "影片")
                cell("\(s.done)", "看完")
                cell("\(s.watching)", "在看")
                cell("—", "笔记")
                cell(durationText(s.minutes), "看片时长", small: true)
                cell("\(s.lists)", "片单")
            }
            Text("看片时长 = 已看影片的官方片长相加（估算），App 并不记录你的实际观看时间。")
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }

    private func cell(_ value: String, _ label: String, small: Bool = false) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .scaledFont(small ? 13 : 19, weight: .bold)
                .foregroundColor(Theme.text)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
        }
        .frame(maxWidth: .infinity)
    }

    /// 分钟 → 「N 小时 M 分」；0 分钟给「—」（不摆一个看着像数据的 0）
    private func durationText(_ min: Int) -> String {
        guard min > 0 else { return "—" }
        let h = min / 60, m = min % 60
        if h == 0 { return "\(m) 分" }
        return m == 0 ? "\(h) 小时" : "\(h) 小时 \(m) 分"
    }

    // MARK: - 本月小结

    private var monthCard: some View {
        let r = progress.monthly(store.lists)
        return Card(title: "📊 本月小结", sub: "\(r.month) 月") {
            if r.n > 0 {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 12) {
                    cell("\(r.n)", "看完")
                    cell(durationText(r.minutes), "片长合计", small: true)
                    cell("电影 \(r.movies) · 剧集 \(r.series)", "分布", small: true)
                }
            } else {
                Text("这个月还没看完任何一部。勾掉一部，这里就有数了。")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
            }
        }
    }

    // MARK: - 最近观看（第七批第 6 步）

    /// 「最近观看」：只读本机位置记录（native_play_marks_v1），最多 5 条，没看完的才有。
    /// 位置：放在「我的」页「本月小结」与「点播源」之间 —— 点播源下面是数据与存档，
    /// 「最近在看的」属于日常入口，靠上更容易点到（接口径由 wan 看图定）。
    private var recentCard: some View {
        let recent = playMarks.recent(5)
        return Card(title: "⏱ 最近观看", sub: recent.isEmpty ? "" : "本机记录") {
            if recent.isEmpty {
                Text("还没有播放记录。在详情页点一集开始看，这里就会记下看到哪儿。")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(recent) { m in
                    recentRow(m)
                }
                Text("只记「看到第几秒」用来续播；打卡仍按 90% 弹确认，跟这里无关。")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
    }

    @ViewBuilder
    private func recentRow(_ m: PlayMark) -> some View {
        if let list = store.lists.first(where: { $0.storageKey == m.key || $0.key == m.key }),
           let it = list.items.first(where: { $0.id == m.itemId }) {
            NavigationLink {
                HomeDetailView(item: it, listKey: list.storageKey)
            } label: { recentRowLabel(m) }
            .buttonStyle(.plain)
        } else if let e = watchlist.entries.first(where: { $0.id == m.itemId }) {
            NavigationLink {
                HomeDetailView(suggestion: DoubanClient.Suggestion(
                    id: e.doubanId, title: e.title, subTitle: "", year: e.year,
                    type: e.isSeries ? "tv" : "movie",
                    cover: e.coverRemote, episode: 0))
            } label: { recentRowLabel(m) }
            .buttonStyle(.plain)
        } else {
            /* 条目已从清单/片单里移除：位置还留着，但这行打不开详情 ——
             * 明说「已不在清单里」，不半开着一个点不动的行。 */
            HStack(spacing: 10) {
                recentRowLabel(m)
                Text("已不在清单里")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
            }
        }
    }

    private func recentRowLabel(_ m: PlayMark) -> some View {
        HStack(spacing: 10) {
            PosterView(path: m.cover, height: 50, corner: 5)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(m.title)
                    .scaledFont(13, weight: .medium)
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                Text(m.lineText)
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .scaledFont(11, weight: .semibold)
                .foregroundColor(Theme.dim)
        }
        .contentShape(Rectangle())
    }

    // MARK: - 今晚看什么（第七批第 8 步）

    /// 抽签池里的一条：片单条目（按片单身份进详情）或清单条目（按清单 + 条目进详情）。
    enum TonightPick: Identifiable {
        case watch(WatchlistStore.Entry)
        case list(Item, String)

        var id: String {
            switch self {
            case .watch(let e): return "w-" + e.id
            case .list(let it, let key): return "l-" + key + "-" + it.id
            }
        }
        var title: String {
            switch self {
            case .watch(let e): return e.title
            case .list(let it, _): return it.title
            }
        }
        var cover: String {
            switch self {
            case .watch(let e): return e.cover.isEmpty ? e.coverRemote : e.cover
            case .list(let it, _): return it.cover.isEmpty ? (it.coverRemote ?? "") : it.cover
            }
        }
        var sub: String {
            switch self {
            case .watch(let e): return [e.year, e.type].filter { !$0.isEmpty }.joined(separator: " · ")
            case .list(let it, _): return [it.year, it.type].filter { !$0.isEmpty }.joined(separator: " · ")
            }
        }
    }

    /// 抽签池：优先「我的片单里没看的」；片单空了才退回各清单里没看的（按片名去重）。
    /// 只抽没看的 —— 看过的不进池，这条与「今晚看什么」的语义一致。
    private var tonightPool: [TonightPick] {
        let undone = watchlist.entries.filter {
            !progress.isDone(WatchlistStore.storageKey, $0.id)
        }
        if !undone.isEmpty { return undone.map { .watch($0) } }

        var out: [TonightPick] = []
        var seen = Set<String>()
        for list in store.lists {
            for it in list.items where !progress.isDone(list.storageKey, it.id) {
                if seen.insert(MatchKey.norm(it.title)).inserted {
                    out.append(.list(it, list.storageKey))
                }
            }
        }
        return out
    }

    private var tonightCard: some View {
        let pool = tonightPool
        return Card(title: "🎲 今晚看什么", sub: pool.isEmpty ? "" : "\(pool.count) 部没看过") {
            if pool.isEmpty {
                Text("没有没看过的片了。去片单加几部，或者把清单里看过的勾掉一些。")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let pick = tonight {
                HStack(spacing: 10) {
                    PosterView(path: pick.cover, height: 66, corner: 6)
                        .frame(width: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pick.title)
                            .scaledFont(13, weight: .semibold)
                            .foregroundColor(Theme.text)
                            .lineLimit(2)
                        if !pick.sub.isEmpty {
                            Text(pick.sub)
                                .scaledFont(11)
                                .foregroundColor(Theme.dimText)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                HStack(spacing: 8) {
                    Button {
                        rollTonight(pool)
                    } label: {
                        Text("换一部")
                            .scaledFont(12, weight: .medium)
                            .foregroundColor(Theme.text)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Theme.cardHi)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("tonight-reroll")

                    NavigationLink {
                        tonightDestination(pick)
                    } label: {
                        Text("看这部")
                            .scaledFont(12, weight: .semibold)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Theme.red)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("tonight-open")
                }
            } else {
                Button {
                    rollTonight(pool)
                } label: {
                    Text("抽一部")
                        .scaledFont(12, weight: .semibold)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Theme.red)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tonight-roll")
                Text("从没看过的条目里随机抽一部，抽中了点进去就能播。")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 随机换一部：池子里有多部时尽量不抽到当前这部（连点「换一部」才像在换）。
    private func rollTonight(_ pool: [TonightPick]) {
        guard !pool.isEmpty else { return }
        if pool.count == 1 { tonight = pool[0]; return }
        var next = pool.randomElement()
        for _ in 0..<6 where next?.id == tonight?.id {
            next = pool.randomElement()
        }
        tonight = next
    }

    @ViewBuilder
    private func tonightDestination(_ pick: TonightPick) -> some View {
        switch pick {
        case .watch(let e):
            HomeDetailView(suggestion: DoubanClient.Suggestion(
                id: e.doubanId, title: e.title, subTitle: "", year: e.year,
                type: e.isSeries ? "tv" : "movie",
                cover: e.coverRemote, episode: 0))
        case .list(let it, let key):
            HomeDetailView(item: it, listKey: key)
        }
    }

    // MARK: - 点播源

    private var vodCard: some View {
        Card(title: "📺 点播源", sub: "\(vodSources.activeSources.count) 个源") {
            NavigationLink {
                VodSourcesView()
            } label: {
                row(icon: "play.rectangle", title: "管理点播源", value: "添加 / 编辑 / 检测")
            }
            .buttonStyle(.plain)

            NavigationLink {
                VodDanmakuSettingsView()
            } label: {
                row(icon: "text.bubble", title: "弹幕设置", value: "API / 显示 / 手动绑定")
            }
            .buttonStyle(.plain)

            Text("App 不内置任何源地址；源由你自己添加，只存本机，不随存档导出。")
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)

            Text("在线弹幕同样不内置 API 地址或 token；地址与凭据只存本机，不随存档导出。")
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }

    // MARK: - 存档

    private var appearanceCard: some View {
        Card(title: "外观", sub: "自动随手机时间切换") {
            Picker("显示模式", selection: $appearanceMode) {
                Text("自动").tag("auto")
                Text("浅色").tag("light")
                Text("深色").tag("dark")
            }
            .pickerStyle(.segmented)
            Text("自动：07:00–19:00 浅色，其余为深色。")
                .scaledFont(11).foregroundColor(Theme.dimText)
        }
    }

    private var archiveCard: some View {
        Card(title: "🧳 数据与存档", sub: "与小程序互通") {
            Button {
                export()
            } label: {
                row(icon: "square.and.arrow.up", title: "导出存档", value: exporting ? "准备中…" : "JSON 文件")
            }
            .buttonStyle(.plain)

            Button {
                showImporter = true
            } label: {
                row(icon: "square.and.arrow.down", title: "导入存档", value: "合并 / 覆盖")
            }
            .buttonStyle(.plain)

            Button { exportDeviceBackup() } label: {
                row(icon: "iphone.and.arrow.forward", title: "导出 iOS 播放备份", value: "续播 + 源")
            }.buttonStyle(.plain)
            Text("普通存档与小程序互通。iOS 播放备份另存续播和点播源，含源地址（可能含私密参数），请只存私人文件；不含弹幕密钥或订阅链接。导入时自动识别，仅合并、不删除。")
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }

    private func row(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .scaledFont(13)
                .foregroundColor(Theme.sub)
                .frame(width: 18)
            Text(title)
                .scaledFont(13)   /* B 档批次 0 试水起点：批次 6 后本文件其余字号也已跟随系统，默认档位下视觉与原 .system(size: 13) 完全一致 */
                .foregroundColor(Theme.text)
            Spacer()
            Text(value)
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
            Image(systemName: "chevron.right")
                .scaledFont(11, weight: .semibold)
                .foregroundColor(Theme.dim)
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    private var confirmTitle: String {
        importMode == "replace" ? "覆盖本机记录？" : "合并到本机？"
    }

    private var confirmMessage: String {
        if let p = pendingDeviceBackup { return "iOS 播放备份：\(p.marks.count) 条续播、\(p.sources.count) 个源。仅合并，不覆盖已存源，不在导入时联网。" }
        guard let p = pending else { return "" }
        let lines = Archive.preview(p).joined(separator: "\n")
        return importMode == "replace"
            ? "覆盖会清空本机现有的全部片单和打卡记录，无法撤销。随后写入备份里的内容。\n\n\(lines)"
            : "只补缺失记录，不删本机已有的；同一作品保留较晚的完成时间。\n\n\(lines)"
    }

    private func exportDeviceBackup() {
        guard vodSources.loadError == nil else {
            alert = AlertText(title: "无法导出", message: "点播源未完整读取，请先处理本机数据。")
            return
        }
        do {
            let backup = DevicePlaybackBackup(marks: playMarks.marks, sources: vodSources.sources)
            let data = try JSONEncoder().encode(backup)
            guard data.count <= DevicePlaybackBackup.maxBytes else { throw Archive.ImportError.tooLarge }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("iOS播放备份-\(UUID().uuidString.prefix(8)).json")
            try data.write(to: url, options: .atomic)
            presentShare(url)
        } catch { alert = AlertText(title: "导出失败", message: error.localizedDescription) }
    }

    private func applyDeviceBackup() {
        guard let backup = pendingDeviceBackup else { return }
        pendingDeviceBackup = nil
        guard vodSources.mergeDeviceBackup(backup.sources) else {
            alert = AlertText(title: "导入失败", message: "点播源未能保存，续播未修改。")
            return
        }
        let marksOK = playMarks.mergeDeviceBackup(backup.marks)
        alert = AlertText(title: marksOK ? "已合并播放备份" : "部分导入",
                          message: marksOK ? "已合并源与续播；未删除本机数据。" : "源已合并；续播写入失败，原续播记录保留。")
    }

    private func export() {
        // H-m：本机数据没读全 / 清单为空时禁止导出，避免把残缺存档当完整备份。
        if let e = progress.loadError {
            alert = AlertText(title: "无法导出", message: "打卡进度未正常读取：\(e)")
            return
        }
        if let e = watchlist.loadError {
            alert = AlertText(title: "无法导出", message: "我的片单未正常读取：\(e)")
            return
        }
        if let e = store.loadError {
            alert = AlertText(title: "无法导出", message: "清单数据未正常加载：\(e)")
            return
        }
        guard !store.lists.isEmpty else {
            alert = AlertText(title: "无法导出", message: "清单数据没有加载出来，导出的存档会是空的。请重启后再试。")
            return
        }
        guard let data = Archive.export(progress, lists: store.lists) else {
            alert = AlertText(title: "导出失败", message: "存档序列化失败")
            return
        }
        exporting = true
        let dir = FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent(Archive.fileName())
        do {
            try data.write(to: url, options: .atomic)
            exportFile = url
            exporting = false
            presentShare(url)
        } catch {
            exporting = false
            alert = AlertText(title: "导出失败", message: error.localizedDescription)
        }
    }

    /// 走系统分享面板（存到「文件」、发微信、AirDrop 都行）—— 对应小程序的 shareFileMessage。
    private func presentShare(_ url: URL) {
        let av = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
        guard let root = window?.rootViewController else {
            alert = AlertText(title: "无法打开分享", message: "请稍后再试")
            return
        }
        if let pop = av.popoverPresentationController {
            pop.sourceView = root.view
            pop.sourceRect = CGRect(x: root.view.bounds.midX, y: root.view.bounds.midY, width: 0, height: 0)
        }
        root.present(av, animated: true)
    }

    private func handlePick(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let e):
            alert = AlertText(title: "读不了这个文件", message: e.localizedDescription)
        case .success(let urls):
            guard let url = urls.first else { return }
            // 安全作用域：文件来自「文件」App，不申请就 read 不到
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: DevicePlaybackBackup.maxBytes + 1) ?? Data()
                guard data.count <= DevicePlaybackBackup.maxBytes else { throw Archive.ImportError.tooLarge }
                pendingDeviceBackup = nil
                pending = nil
                if let backup = try DevicePlaybackBackup.parseIfDeviceBackup(data) {
                    pendingDeviceBackup = backup
                    importMode = "merge"
                    showConfirm = true
                    return
                }
                let p = try Archive.parse(data)
                pending = p
                pendingName = url.lastPathComponent
                importMode = "merge"
                showConfirm = true
            } catch {
                alert = AlertText(title: "读不了这份存档", message: error.localizedDescription)
            }
        }
    }

    private func apply(_ mode: String) {
        guard let p = pending else { return }
        // F1：本机存储损坏且写盘已暂停时，导入写不进去；先让用户处理，别假装成功。
        if progress.storageBlocked || watchlist.storageBlocked {
            alert = AlertText(title: "无法导入",
                              message: "本机存储损坏，写入已暂停。请先在上一张卡片里重试读取或放弃损坏数据。")
            return
        }
        importMode = mode
        // 先拍快照，写完没落盘就整份恢复 —— 半份存档比导入失败更糟（archive.js 同一处理）
        let snapDone = progress.done, snapSting = progress.sting
        let snapEps = progress.eps, snapSeasons = progress.seasons
        let snapWatch = watchlist.entries

        if mode == "replace" {
            // 覆盖：备份里没有的清单要清空（与 applyArchive('replace') 的语义一致）
            var d: [String: [String: Int]] = [:]
            var s: [String: [String: Int]] = [:]
            var e: [String: [String: [String: Int]]] = [:]
            var ss: [String: [String: [[String: Int]]]] = [:]
            for key in Archive.knownKeys {
                d[key] = p.done[key] ?? [:]
                s[key] = p.sting[key] ?? [:]
                e[key] = p.eps[key] ?? [:]
                ss[key] = p.seasons[key] ?? [:]
            }
            progress.replaceAll(done: d, sting: s, eps: e, seasons: ss)
            if p.itemsPresent { WatchlistStore.shared.replaceAll(p.items) }
        } else {
            progress.merge(done: p.done, sting: p.sting, eps: p.eps, seasons: p.seasons)
            // 我的片单：合并只补缺失（按 id 去重）；覆盖则整份替换
            if p.itemsPresent { WatchlistStore.shared.ingest(p.items) }
        }

        /* 落盘校验：写完从 UserDefaults 重新解码，和内存逐项比。
         * 旧实现拿 payload 和刚 replaceAll 过的同一份内存字典比，恒等，永远不会回滚；
         * merge 分支更是完全没校验。两条路径都必须真的读回磁盘。 */
        let progressOK = progress.persistedMatchesMemory()
        let watchOK = !p.itemsPresent || watchlist.persistedMatchesMemory()
        guard progressOK && watchOK else {
            // H-n：回滚后必须再读盘复查；两边都校验，不只校验 Progress。
            progress.replaceAll(done: snapDone, sting: snapSting, eps: snapEps, seasons: snapSeasons)
            if p.itemsPresent { watchlist.restore(snapWatch) }
            let recovered = progress.persistedMatchesMemory()
                && (!p.itemsPresent || watchlist.persistedMatchesMemory())
            if recovered {
                alert = AlertText(title: "导入失败", message: "本机记录已恢复，未受影响。")
            } else {
                let keys = writeRollbackSnapshot(progress: (snapDone, snapSting, snapEps, snapSeasons),
                                                 watch: snapWatch)
                alert = AlertText(title: "导入失败，回滚也未确认",
                                  message: "本机存储可能异常。已把导入前的快照写入本机"
                                    + (keys.isEmpty ? "（快照写入失败）" : "（\(keys.joined(separator: "、"))）")
                                    + "，请不要继续覆盖，先导出备份或重启 App。")
            }
            return
        }

        let name = pendingName
        pending = nil
        alert = AlertText(title: mode == "replace" ? "已覆盖" : "已合并",
                          message: name + "\n" + Archive.preview(p).joined(separator: " · "))
    }

    /// H-n：回滚后仍然对不上时，把导入前快照另存一份，至少不让数据凭空消失。
    private func writeRollbackSnapshot(progress snap: ([String: [String: Int]],
                                                       [String: [String: Int]],
                                                       [String: [String: [String: Int]]],
                                                       [String: [String: [[String: Int]]]]),
                                       watch: [WatchlistStore.Entry]) -> [String] {
        var keys: [String] = []
        let obj: [String: Any] = ["done": snap.0, "sting": snap.1, "eps": snap.2, "seasons": snap.3]
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: []) {
            let key = "native_import_rollback_progress"
            UserDefaults.standard.set(data, forKey: key)
            if UserDefaults.standard.data(forKey: key) != nil { keys.append(key) }
        }
        if let data = try? JSONEncoder().encode(watch) {
            let key = "native_import_rollback_watchlist"
            UserDefaults.standard.set(data, forKey: key)
            if UserDefaults.standard.data(forKey: key) != nil { keys.append(key) }
        }
        return keys
    }

    // MARK: - 徽章

    private var badgesCard: some View {
        let all = store.lists.flatMap { list in progress.badges(for: list) }
        // 各清单徽章按名字取并集：同名只留一枚，任一清单达成即点亮（mine.js 同一口径）
        var order: [String] = []
        var byName: [String: (icon: String, name: String, got: Bool)] = [:]
        for b in all {
            if var cur = byName[b.name] {
                cur.got = cur.got || b.got
                byName[b.name] = cur
            } else {
                byName[b.name] = b
                order.append(b.name)
            }
        }
        let rows = order.compactMap { byName[$0] }
        let lit = rows.filter { $0.got }.count

        return Card(title: "🏅 成就", sub: "已点亮 \(lit) / \(rows.count)") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6),
                                     count: Layout.badgeColumns(pageWidth)), spacing: 10) {
                ForEach(rows, id: \.name) { b in
                    VStack(spacing: 3) {
                        Text(b.icon).scaledFont(20).opacity(b.got ? 1 : 0.28)
                        Text(b.name)
                            .scaledFont(11)
                            .foregroundColor(b.got ? Theme.text : Theme.dimText)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(b.got ? Theme.cardHi : Theme.cardHi.opacity(0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
            Text("灰的是还没拿到的。同一枚徽章在任一片单里达成即点亮，规则与小程序 utils/stats.js 一致。")
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }

    // MARK: - 关于

    private var aboutCard: some View {
        Card(title: "关于", sub: "") {
            Button { showAbout = true } label: {
                row(icon: "info.circle", title: "关于本 App", value: BuildInfo.id)
            }
            .buttonStyle(.plain)
            Button { showPrivacy = true } label: {
                row(icon: "hand.raised", title: "隐私说明", value: "")
            }
            .buttonStyle(.plain)
            Text("所有数据都存在本机（UserDefaults），不上传服务器；卸载即丢失，换机请先导出存档。本 App 与漫威、迪士尼、豆瓣等平台均无官方关联。")
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }
}

/* 通用卡片容器：标题 + 右上角副标题 + 内容，视觉与片单/专题卡片一致。 */
struct Card<Content: View>: View {
    let title: String
    let sub: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .scaledFont(14, weight: .semibold)
                    .foregroundColor(Theme.text)
                Spacer()
                if !sub.isEmpty {
                    Text(sub)
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                }
            }
            content()
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}


// Separate opt-in iOS backup; the cross-platform archive format remains exactly v1.
private struct DevicePlaybackBackup: Codable {
    static let maxBytes = 4 * 1024 * 1024
    var kind = "ios-playback-backup"
    var version = 1
    let marks: [PlayMark]
    let sources: [VodSource]

    static func parseIfDeviceBackup(_ data: Data) throws -> Self? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["kind"] as? String == "ios-playback-backup" else { return nil }
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.version == 1, value.marks.count <= 20, value.sources.count <= 1000,
              value.marks.allSatisfy({ mark in
                  mark.position.isFinite && mark.duration.isFinite &&
                  (0...31_536_000).contains(mark.position) && (0...31_536_000).contains(mark.duration) &&
                  mark.updated.timeIntervalSince1970.isFinite && mark.updated.timeIntervalSince1970 <= Date().timeIntervalSince1970 + 86_400 &&
                  (0...10000).contains(mark.episode) && (0...10000).contains(mark.season) &&
                  (0...10000).contains(mark.episodeIndex) && (0...10000).contains(mark.lineCount) &&
                  [mark.key, mark.itemId, mark.title, mark.cover, mark.episodeName, mark.lineName].allSatisfy { $0.count <= 4096 }
              }),
              value.sources.allSatisfy({ source in
                  !source.id.isEmpty && source.id.count <= 128 && !source.name.isEmpty &&
                  source.name.count <= 512 && source.base.count <= 4096 &&
                  VodNetGuard.rejection(for: URL(string: source.base), requireHTTPS: source.kind == .js,
                                        blockPrivateHosts: source.kind == .js) == nil &&
                  (source.kind != .js || source.jsRule == source.base) &&
                  (source.jsEngine?.count ?? 0) <= 4096
              }) else { throw Archive.ImportError.notArchive }
        return value
    }
}
