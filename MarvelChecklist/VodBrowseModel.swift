import Foundation
import Combine

/* 「点播」tab 的数据层：最近更新 / 分类浏览 / 源内搜索。
 *
 * 三条红线（第六批第 2 步）：
 *   · 不做全量同步：只拉「最新一页」和「用户点的那一页」，绝不预拉整库；
 *   · 先到先显示：每个源单独一个请求，回来一个并一个，界面不等全部源到齐；
 *   · 单源失败不拖垮整页：错误按源名记下来，如实显示，好源的结果照常出。
 *
 * 请求节流不在这一层做：VodClient 内部已有全局 0.4s 间隔（串行 slot），
 * 并发发起也会被它排成间隔请求，不会把源站打爆。
 */

/// 跨源合并后的一条：同一部片在多个源的条目并成一条，点开再选源。
struct VodMergedItem: Identifiable {
    let key: String
    let name: String
    let year: String
    let pic: String
    let items: [VodItem]

    var id: String { key }
    var sources: [String] { items.map { $0.sourceName } }
    /// 网格卡片用的类型：多源合并后取第一个非空的 `type_name`（各源分类口径不同，不拼不猜）。
    var typeText: String { items.map { $0.typeName }.first(where: { !$0.isEmpty }) ?? "" }
    /// 网格卡片用的更新备注：同上，取第一个非空的 `vod_remarks`。
    var remarkText: String { items.map { $0.remarks }.first(where: { !$0.isEmpty }) ?? "" }
}

/// 跨源合并规则（纯函数，便于和 tools 里的 JS 镜像对拍）。
enum VodMerge {
    /// 归一化片名 + 4 位年份。片名已被 MatchKey 去掉年份与标点，所以
    /// 「沙丘（2021）」和「沙丘 2021」会合并；年份取不到时只按片名合并
    /// —— 宁可并成一条让用户挑源，也不把同一部片拆成两条。
    static func key(name: String, year: String) -> String {
        MatchKey.norm(stripBracketYear(name)) + "#" + (firstYear(year).map(String.init) ?? "")
    }

    /// 先去掉片名里的「（2021）」「(2021)」「2021年」再归一化。
    /// 顺序有讲究：MatchKey.norm 会先把括号当标点删掉，删完 "沙丘（2021）" 就成了
    /// "沙丘2021"，它自己的年份剥离规则就再也匹配不上了 —— 于是同一个源写
    /// "沙丘（2021）"、另一个源写 "沙丘"，两条永远并不到一起。这里先剥年份。
    /// 只剥带括号 / 带「年」的写法，不剥裸 4 位数字 —— 片名「1917」不能被吃掉。
    static func stripBracketYear(_ raw: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "[（(]\\d{4}[)）]|\\d{4}年") else { return raw }
        return re.stringByReplacingMatches(in: raw,
                                           range: NSRange(location: 0, length: raw.utf16.count),
                                           withTemplate: "")
    }

    /// 取文本里第一个 4 位数字（如 "2021"、"2021-10-22"），取不到返回 nil。
    static func firstYear(_ raw: String) -> Int? {
        guard let re = try? NSRegularExpression(pattern: "\\d{4}") else { return nil }
        let ns = raw as NSString
        guard let m = re.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        return Int(ns.substring(with: m.range))
    }

    /// 保序合并：先出现的条目决定顺序，后来的同名片并进同一组。
    static func merge(_ items: [VodItem]) -> [VodMergedItem] {
        var order: [String] = []
        var groups: [String: [VodItem]] = [:]
        for it in items {
            let k = key(name: it.name, year: it.year)
            if groups[k] == nil {
                groups[k] = []
                order.append(k)
            }
            groups[k]?.append(it)
        }
        return order.compactMap { k in
            guard let list = groups[k], let head = list.first else { return nil }
            return VodMergedItem(key: k,
                                 name: head.name,
                                 year: list.first(where: { !$0.year.isEmpty })?.year ?? "",
                                 pic: list.first(where: { !$0.pic.isEmpty })?.pic ?? "",
                                 items: list)
        }
    }
}

/// 同名分类跨源合并后的 chip：每个源自己那份分类 id 都留着，点开时分别去问。
struct VodCategoryChip: Identifiable {
    let name: String
    let refs: [VodClass]
    var id: String { name }
}

/// 搜索时一个源的结果块。
struct VodSearchGroup: Identifiable {
    let sourceId: String
    let sourceName: String
    let items: [VodItem]
    var id: String { sourceId }
}

@MainActor
final class VodBrowseModel: ObservableObject {
    /// 最近更新
    @Published private(set) var latest: [VodMergedItem] = []
    @Published private(set) var latestLoading = false
    @Published private(set) var latestDone = 0
    @Published private(set) var latestTotal = 0
    @Published private(set) var latestErrors: [String] = []
    @Published private(set) var latestLoaded = false

    /// 分类
    @Published private(set) var categories: [VodCategoryChip] = []
    @Published private(set) var categoriesLoading = false
    @Published private(set) var categoriesLoaded = false
    @Published private(set) var categoryErrors: [String] = []
    @Published private(set) var category: String?
    @Published private(set) var categoryItems: [VodMergedItem] = []
    @Published private(set) var categoryLoading = false
    @Published private(set) var categoryDone = 0
    @Published private(set) var categoryTotal = 0
    @Published private(set) var categoryCanLoadMore = false
    @Published private(set) var categoryLoadedPages = 0

    /// 搜索
    @Published private(set) var searchWord = ""
    @Published private(set) var searchGroups: [VodSearchGroup] = []
    @Published private(set) var searchErrors: [String] = []
    @Published private(set) var searchDone = 0
    @Published private(set) var searchTotal = 0
    @Published private(set) var searching = false
    @Published private(set) var searchFinished = false

    private var sources: [VodSource] = []
    private var latestTask: Task<Void, Never>?
    private var categoriesTask: Task<Void, Never>?
    private var categoryTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?

    /* H4：每次刷新/切分类/搜索都推进代次；await 回来后只有代次仍相等才允许写状态，
     * 避免旧请求晚到覆盖新结果。 */
    private var latestGen = 0
    private var categoriesGen = 0
    private var categoryGen = 0
    private var searchGen = 0
    /// 有界并发：fan-out 一次最多同时打 4 个源，既提速又不把源站/JS 引擎打满。
    private let fanoutLimit = 4

    /// 分类分页缓存：key = sourceId|typeId|page。切回拉过的分类立刻出内容，不重复打源站。
    private var pageCache: [String: [VodItem]] = [:]
    private var categoryRaw: [VodItem] = []
    private var categoryRefs: [VodClass] = []
    private var categoryPage = 0

    var currentSources: [VodSource] { sources }

    // MARK: - 最近更新

    func loadLatest(sources: [VodSource], force: Bool = false) {
        if latestLoading && !force { return }
        if latestLoaded && !force { return }
        self.sources = sources
        latestTask?.cancel()
        latestGen += 1
        let gen = latestGen
        latest = []
        latestErrors = []
        latestDone = 0
        latestTotal = sources.count
        latestLoading = !sources.isEmpty
        latestLoaded = true
        guard !sources.isEmpty else { return }

        let perf = VodPerf.begin("browse.latest", meta: "sources=\(sources.count)")
        latestTask = Task { [weak self] in
            var slots = [[VodItem]?](repeating: nil, count: sources.count)
            await withTaskGroup(of: (Int, Result<[VodItem], Error>).self) { group in
                var next = 0
                while next < min(4, sources.count) {
                    let i = next; let s = sources[i]; next += 1
                    group.addTask {
                        do {
                            return (i, .success(try await VodClient.shared.latest(source: s, page: 1)))
                        } catch {
                            return (i, .failure(error))
                        }
                    }
                }
                while let (i, result) = await group.next() {
                    guard let self, !Task.isCancelled, gen == self.latestGen else {
                        group.cancelAll()
                        break
                    }
                    switch result {
                    case .success(let items):
                        slots[i] = items
                    case .failure(let error):
                        self.latestErrors.append("\(sources[i].name)：\(error.localizedDescription)")
                    }
                    self.latestDone += 1
                    self.latest = VodMerge.merge(slots.compactMap { $0 }.flatMap { $0 })
                    if next < sources.count {
                        let j = next; let s = sources[j]; next += 1
                        group.addTask {
                            do {
                                return (j, .success(try await VodClient.shared.latest(source: s, page: 1)))
                            } catch {
                                return (j, .failure(error))
                            }
                        }
                    }
                }
            }
            guard let self, !Task.isCancelled, gen == self.latestGen else { return }
            self.latestLoading = false
            VodPerf.end(perf, extra: "errors=\(self.latestErrors.count)")
        }
    }

    // MARK: - 分类

    func loadCategories(sources: [VodSource], force: Bool = false) {
        if categoriesLoading && !force { return }
        if categoriesLoaded && !force { return }
        self.sources = sources
        categoriesTask?.cancel()
        categoriesGen += 1
        let gen = categoriesGen
        categories = []
        categoryErrors = []
        categoriesLoading = !sources.isEmpty
        categoriesLoaded = true
        guard !sources.isEmpty else { return }

        let perf = VodPerf.begin("browse.categories", meta: "sources=\(sources.count)")
        categoriesTask = Task { [weak self] in
            var arrives = [[VodClass]?](repeating: nil, count: sources.count)
            await withTaskGroup(of: (Int, Result<[VodClass], Error>).self) { group in
                var next = 0
                while next < min(4, sources.count) {
                    let i = next; let s = sources[i]; next += 1
                    group.addTask {
                        do { return (i, .success(try await VodClient.shared.classes(source: s))) }
                        catch { return (i, .failure(error)) }
                    }
                }
                while let (i, result) = await group.next() {
                    guard let self, !Task.isCancelled, gen == self.categoriesGen else {
                        group.cancelAll()
                        break
                    }
                    switch result {
                    case .success(let list):
                        arrives[i] = list
                    case .failure(let error):
                        self.categoryErrors.append("\(sources[i].name)：\(error.localizedDescription)")
                    }
                    // 先到先显示：每个源回来后立刻按源顺序重算 chip，不等全部源。
                    var order: [String] = []
                    var byName: [String: [VodClass]] = [:]
                    for list in arrives.compactMap({ $0 }) {
                        for c in list {
                            let k = MatchKey.norm(c.name)
                            guard !k.isEmpty else { continue }
                            if byName[k] == nil {
                                byName[k] = []
                                order.append(k)
                            }
                            byName[k]?.append(c)
                        }
                    }
                    self.categories = order.compactMap { k in
                        guard let refs = byName[k], let first = refs.first else { return nil }
                        return VodCategoryChip(name: first.name, refs: refs)
                    }
                    if next < sources.count {
                        let j = next; let s = sources[j]; next += 1
                        group.addTask {
                            do { return (j, .success(try await VodClient.shared.classes(source: s))) }
                            catch { return (j, .failure(error)) }
                        }
                    }
                }
            }
            guard let self, !Task.isCancelled, gen == self.categoriesGen else { return }
            self.categoriesLoading = false
            VodPerf.end(perf, extra: "categories=\(self.categories.count) errors=\(self.categoryErrors.count)")
        }
    }

    /// 选一个分类：把各源第 1 页并发拉起来，回来一个并一个。
    func selectCategory(_ chip: VodCategoryChip?) {
        categoryTask?.cancel()
        categoryGen += 1
        category = chip?.name
        categoryRaw = []
        categoryItems = []
        categoryErrors = []
        categoryRefs = chip?.refs ?? []
        categoryPage = 0
        categoryDone = 0
        categoryTotal = categoryRefs.count
        categoryCanLoadMore = !categoryRefs.isEmpty
        categoryLoadedPages = 0
        guard !categoryRefs.isEmpty else {
            categoryLoading = false
            return
        }
        loadCategoryPage()
    }

    /// 加载更多：每个源各自翻下一页，同样是谁先回谁先显示。
    func loadMoreCategory() {
        guard !categoryLoading, categoryCanLoadMore else { return }
        loadCategoryPage()
    }

    private func loadCategoryPage() {
        guard !categoryRefs.isEmpty else { return }
        let page = categoryPage + 1
        let refs = categoryRefs
        var byId: [String: VodSource] = [:]
        for s in sources { byId[s.id] = s }

        categoryGen += 1
        let gen = categoryGen
        categoryLoading = true
        categoryDone = 0
        categoryTotal = refs.count
        let perf = VodPerf.begin("browse.categoryPage",
                                 meta: "refs=\(refs.count) page=\(page)")
        categoryTask = Task { [weak self] in
            var slots = [[VodItem]?](repeating: nil, count: refs.count)
            var fresh = 0
            var pending: [(Int, VodClass, VodSource)] = []
            guard let self else { return }
            for (i, ref) in refs.enumerated() {
                let cacheKey = "\(ref.sourceId)|\(ref.typeId)|\(page)"
                if let hit = self.pageCache[cacheKey] {
                    slots[i] = hit
                    fresh += hit.count
                    self.categoryDone += 1
                } else if let src = byId[ref.sourceId] {
                    pending.append((i, ref, src))
                }
            }
            self.categoryRaw = slots.compactMap { $0 }.flatMap { $0 }
            self.categoryItems = VodMerge.merge(self.categoryRaw)

            await withTaskGroup(of: (Int, Result<[VodItem], Error>).self) { group in
                var next = 0
                while next < min(4, pending.count) {
                    let (i, ref, src) = pending[next]
                    next += 1
                    group.addTask {
                        do {
                            return (i, .success(try await VodClient.shared.list(source: src,
                                                                                typeId: ref.typeId,
                                                                                page: page)))
                        } catch {
                            return (i, .failure(error))
                        }
                    }
                }
                while let (i, result) = await group.next() {
                    guard !Task.isCancelled, gen == self.categoryGen else {
                        group.cancelAll()
                        break
                    }
                    let cacheKey = "\(refs[i].sourceId)|\(refs[i].typeId)|\(page)"
                    switch result {
                    case .success(let items):
                        self.pageCache[cacheKey] = items
                        slots[i] = items
                        fresh += items.count
                    case .failure(let error):
                        self.categoryErrors.append("\(byId[refs[i].sourceId]?.name ?? refs[i].sourceId)：\(error.localizedDescription)")
                    }
                    self.categoryDone += 1
                    self.categoryRaw = slots.compactMap { $0 }.flatMap { $0 }
                    self.categoryItems = VodMerge.merge(self.categoryRaw)
                    if next < pending.count {
                        let (j, ref, src) = pending[next]
                        next += 1
                        group.addTask {
                            do {
                                return (j, .success(try await VodClient.shared.list(source: src,
                                                                                    typeId: ref.typeId,
                                                                                    page: page)))
                            } catch {
                                return (j, .failure(error))
                            }
                        }
                    }
                }
            }
            guard !Task.isCancelled, gen == self.categoryGen else { return }
            self.categoryRaw = slots.compactMap { $0 }.flatMap { $0 }
            self.categoryItems = VodMerge.merge(self.categoryRaw)
            self.categoryPage = page
            self.categoryLoadedPages = page
            // 这一页没有任何新条目 = 到底了；有就继续允许「加载更多」，不猜总数。
            self.categoryCanLoadMore = fresh > 0
            self.categoryLoading = false
            VodPerf.end(perf, extra: "items=\(self.categoryItems.count) errors=\(self.categoryErrors.count)")
        }
    }

    // MARK: - 搜索

    func search(_ word: String, sources: [VodSource]) {
        let q = word.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask?.cancel()
        searchGen += 1
        let gen = searchGen
        self.sources = sources
        searchWord = q
        searchGroups = []
        searchErrors = []
        searchDone = 0
        searchTotal = sources.count
        searchFinished = false
        searching = !q.isEmpty && !sources.isEmpty
        guard searching else {
            searchFinished = true
            return
        }

        let perf = VodPerf.begin("browse.search", meta: "sources=\(sources.count)")
        searchTask = Task { [weak self] in
            await withTaskGroup(of: (VodSource, Result<[VodItem], Error>).self) { group in
                var next = 0
                while next < min(4, sources.count) {
                    let s = sources[next]; next += 1
                    group.addTask {
                        do { return (s, .success(try await VodClient.shared.search(source: s, title: q))) }
                        catch { return (s, .failure(error)) }
                    }
                }
                while let (s, result) = await group.next() {
                    guard let self, !Task.isCancelled, gen == self.searchGen else {
                        group.cancelAll()
                        break
                    }
                    switch result {
                    case .success(let items):
                        if !items.isEmpty {
                            self.searchGroups.append(VodSearchGroup(sourceId: s.id,
                                                                    sourceName: s.name,
                                                                    items: items))
                        }
                    case .failure(let error):
                        self.searchErrors.append("\(s.name)：\(error.localizedDescription)")
                    }
                    self.searchDone += 1
                    if next < sources.count {
                        let ns = sources[next]; next += 1
                        group.addTask {
                            do { return (ns, .success(try await VodClient.shared.search(source: ns, title: q))) }
                            catch { return (ns, .failure(error)) }
                        }
                    }
                }
            }
            guard let self, !Task.isCancelled, gen == self.searchGen else { return }
            self.searching = false
            self.searchFinished = true
            VodPerf.end(perf, extra: "groups=\(self.searchGroups.count) errors=\(self.searchErrors.count)")
        }
    }

    func cancelSearch() {
        searchTask?.cancel()
        searchGen += 1
        searching = false
        searchFinished = true
    }

    /// 源列表变了（增删改）：把拉过的都作废，下次进页面重新拉。
    /// H4：同时重置 loading / done / total / errors，避免旧任务留下的「加载中」永远不落。
    func invalidate() {
        latestGen += 1
        categoriesGen += 1
        categoryGen += 1
        searchGen += 1
        latestTask?.cancel(); categoriesTask?.cancel(); categoryTask?.cancel(); searchTask?.cancel()
        latestTask = nil; categoriesTask = nil; categoryTask = nil; searchTask = nil

        latestLoaded = false
        latest = []
        latestLoading = false
        latestDone = 0
        latestTotal = 0
        latestErrors = []

        categoriesLoaded = false
        categories = []
        categoriesLoading = false
        categoryErrors = []

        category = nil
        categoryItems = []
        categoryRaw = []
        categoryRefs = []
        categoryPage = 0
        categoryLoading = false
        categoryDone = 0
        categoryTotal = 0
        categoryCanLoadMore = false
        categoryLoadedPages = 0

        searchWord = ""
        searchGroups = []
        searchErrors = []
        searchDone = 0
        searchTotal = 0
        searching = false
        searchFinished = false

        pageCache.removeAll()
        // 源地址 / 类型 / 规则变了，跨源结果缓存与失败冷却也不能继续用（M6）。
        VodClient.shared.invalidateSourceCaches()
    }
}
