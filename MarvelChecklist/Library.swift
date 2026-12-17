import Foundation
import Combine
import UIKit

/* F1（2026-12-17）：本机存储损坏时的统一处理。
 *
 * 原则：
 *   · 解码失败绝不静默当成空表继续 save —— 那会把用户的原始数据覆盖掉；
 *   · 原始 raw 先隔离到 `<key>_corrupt_backup`，界面报错，写盘暂停；
 *   · 数组只坏一条时逐条 lossy 解码，坏一条丢一条，不灭整表（原始 raw 仍留备份）；
 *   · 用户点「放弃损坏数据」后才删除主键与备份，恢复可写。
 */
enum StorageRepair {
    static func backupKey(for key: String) -> String { key + "_corrupt_backup" }

    /// 把损坏的 raw 写进隔离键并读回校验；返回备份键，失败返回 nil。
    @discardableResult
    static func quarantine(key: String, raw: Data) -> String? {
        let b = backupKey(for: key)
        UserDefaults.standard.set(raw, forKey: b)
        return UserDefaults.standard.data(forKey: b) == raw ? b : nil
    }

    /// 逐条解码数组：坏的条目跳过并计数；顶层不是数组时才视为整份损坏。
    static func lossyArray<T: Decodable>(_ type: T.Type, from raw: Data) -> (items: [T], dropped: Int, fatal: Bool) {
        guard let any = try? JSONSerialization.jsonObject(with: raw),
              let arr = any as? [Any] else {
            return ([], 0, true)
        }
        let dec = JSONDecoder()
        var out: [T] = []
        var dropped = 0
        for obj in arr {
            guard let data = try? JSONSerialization.data(withJSONObject: obj),
                  let one = try? dec.decode(T.self, from: data) else {
                dropped += 1
                continue
            }
            out.append(one)
        }
        return (out, dropped, false)
    }

    /// 放弃损坏数据：删主键和备份，之后允许重新写。
    static func discardCorrupt(key: String) {
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: backupKey(for: key))
    }
}

/* 数据与打卡状态。
 *
 * 打卡状态存在 UserDefaults，key 沿用小程序那套（mcu_endgame_v1 等），
 * 目的是以后做存档互通时，两边的 id 与清单键能对上，不用再做一次映射。
 * 注意：与小程序之间**目前不通**——小程序存在 wx storage，原生端存在 UserDefaults，
 * 中间没有桥。这一版只解决「原生端自己记得住」。 */
final class DataStore: ObservableObject {
    static let shared = DataStore()

    @Published private(set) var data: NativeData?
    @Published private(set) var loadError: String?

    private init() { load() }

    private func load() {
        // AppData 是文件夹引用，整体拷进 Bundle；先按子目录找，再退回根目录
        let url = Bundle.main.url(forResource: "native-data", withExtension: "json", subdirectory: "AppData")
            ?? Bundle.main.url(forResource: "native-data", withExtension: "json")
        guard let u = url else {
            loadError = "Bundle 里没有 AppData/native-data.json"
            return
        }
        do {
            let raw = try Data(contentsOf: u)
            let decoded = try JSONDecoder().decode(NativeData.self, from: raw)
            data = decoded
            var byId: [String: Item] = [:]
            for list in decoded.lists {
                for item in list.items where byId[item.id] == nil { byId[item.id] = item }
            }
            itemsById = byId
        } catch {
            loadError = "数据解析失败：\(error.localizedDescription)"
        }
    }

    var lists: [ListDef] { data?.lists ?? [] }
    var topics: [TopicDef] { data?.topics ?? [] }

    /// 条目 id → 条目。专题只给 id，靠它换回完整条目。
    /// 跨清单重复的 id（漫威 40 部同时在 endgame 与 beginner）内容一致，取到哪个都对；
    /// 打卡状态不在这里查 —— 状态永远按 listKey + id 问 ProgressStore。
    private var itemsById: [String: Item] = [:]

    func item(_ id: String) -> Item? { itemsById[id] }

    func list(_ key: String) -> ListDef? { lists.first { $0.key == key } }

    /// 专题的条目，按专题自己给的 id 顺序（= 小程序的展示顺序）。
    /// 找不到的 id 直接跳过：宁可少一行，也不要拿空条目占位。
    func items(of topic: TopicDef) -> [Item] {
        topic.itemIds.compactMap { itemsById[$0] }
    }

    /// 「我的片单」（mcu_movies_v1）的条目。它们不在 native-data.json 里（用户后加的），
    /// 所以不进 itemsById，只有清单页直接渲染时按需转换。
    /// 转换后与 Item 同形，详情/勾选/统计都走同一套代码，不用为它开分支。
    func watchlistItems() -> [Item] {
        WatchlistStore.shared.entries.map { e in
            let ss = e.seasons ?? []
            let sText = ss.isEmpty ? (e.isSeries ? "剧集" : "") : SeasonMath.label(ss)
            return Item(id: e.id, title: e.title, en: e.en, year: e.year, type: e.type,
                        tier: "opt", tierLabel: "待看", order: 0, why: e.note,
                        intro: e.intro.isEmpty ? nil : e.intro, stinger: nil,
                        d: e.d, r: "", i: "", min: e.min,
                        seasonsText: sText, cover: e.cover, seasonList: ss,
                        coverRemote: e.coverRemote)
        }
    }

    /// 清单页真正要渲染的条目：静态清单直接给，movies 用用户自建的那批。
    func displayItems(_ list: ListDef) -> [Item] {
        list.storageKey == WatchlistStore.storageKey ? watchlistItems() : list.items
    }

    // MARK: - UI 截图测试专用注入口（B 档验收基建 2026-12-09）

    /* 修 P0-2：`ScreenshotTests` / `DynamicTypeScreenshots` 的既有锚点
     * 「终局之战往后 · 追到《毁灭之日》」是 endgame 清单卡的 short（native-data.json），
     * 而那张卡已被 `TopicsView.listCardsAbsorbedByTopic` 去重掉 → 清单详情的两个 job
     * 恒为 `04-list-detail-unavailable`，ItemRowView 的小行（large: false）根本走不到。
     *
     * 这里注入一份**同内容的 fixture 清单**把锚点放回来：
     *   · key = "uitestFixture"：不在去重集合里，`TopicsView.cards` 的清单循环会自然出卡；
     *   · storageKey = "mcu_uitest_v1"：既不是 movies（不会被当成用户自建）也不与既有清单撞键；
     *   · short 原样保留锚点字符串（一字不差）；
     *   · items 复用 endgame 的真实条目 —— 它们已在 `itemsById` 里，不需要重建索引。
     *
     * 只改内存里的 `lists`，不写任何存储键、不动 TopicsView 一行。
     * 只由 `UITestSeed.apply()`（启动参数 -uitest-seed）调用；正常启动不执行。 */
    func uiTestInjectFixtureList() {
        guard let src = list("endgame"), let old = data else { return }
        let fixture = ListDef(key: "uitestFixture",
                              storageKey: "mcu_uitest_v1",
                              title: src.title,
                              short: src.short,
                              sub: src.sub,
                              tiers: src.tiers,
                              tierLabels: src.tierLabels,
                              flatTitle: src.flatTitle,
                              addable: src.addable,
                              hero: src.hero,
                              foot: src.foot,
                              badges: src.badges,
                              count: src.count,
                              items: src.items)
        /* NativeData.lists 是 let → 构造新 NativeData（memberwise init），其余字段照抄。 */
        data = NativeData(generatedAt: old.generatedAt,
                          source: old.source,
                          release: old.release,
                          listCount: old.listCount,
                          itemCount: old.itemCount,
                          lists: old.lists + [fixture],
                          topics: old.topics,
                          topicCount: old.topicCount,
                          topicItemCount: old.topicItemCount)
    }
}

final class ProgressStore: ObservableObject {
    static let shared = ProgressStore()

    /// storageKey -> { 条目 id: 完成时间戳(ms) }。
    /// 存时间戳而不是 Bool，是为了和小程序存档同一个形状（done 里那个值就是「哪天看完」），
    /// 连续打卡、本月小结都靠它；0 表示「勾了但没记时间」（老数据迁移过来的）。
    @Published private(set) var done: [String: [String: Int]] = [:]

    /// 季集进度与彩蛋标记：原生端暂时没有编辑入口，但存档互通要求原样搬运，
    /// 否则「iOS 导出 → 小程序导入」会把用户的逐集记录抹掉。
    @Published private(set) var eps: [String: [String: [String: Int]]] = [:]
    @Published private(set) var sting: [String: [String: Int]] = [:]
    @Published private(set) var seasons: [String: [String: [[String: Int]]]] = [:]

    private let defaultsKey = "native_progress_v1"

    /// F1：本机数据损坏时给界面看；非 nil 时 save 暂停，避免覆盖原始数据。
    @Published private(set) var loadError: String?
    @Published private(set) var storageBlocked = false

    private init() { load() }

    func isDone(_ listKey: String, _ itemId: String) -> Bool {
        done[listKey]?[itemId] != nil
    }

    func count(_ listKey: String) -> Int {
        done[listKey]?.count ?? 0
    }

    /* 勾选 / 取消。**勾上时放烟花**，取消时不放 —— 小程序 pages/list 的注释写明理由：
     * 取消勾选是撤回，放烟花等于庆祝用户改错。
     *
     * 烟花放在这里而不是各个按钮里，是为了让「所有打卡入口」行为一致：
     * 列表行、详情页、我的片单、专题页点的是同一个 toggle，不必各自记得调一次
     * （少写一处就是「这个页面的打卡没有烟花」，最难发现的那种不一致）。
     * 位置交给调用方 hint（屏幕坐标）；给不出就用屏幕中心。 */
    func toggle(_ listKey: String, _ itemId: String, at point: CGPoint? = nil) {
        var map = done[listKey] ?? [:]
        let wasDone = map[itemId] != nil
        if wasDone { map.removeValue(forKey: itemId) } else { map[itemId] = ProgressStore.nowMs() }
        done[listKey] = map
        save()
        /* 触觉与烟花同一处：所有打卡入口（列表行 / 详情页 / 我的片单 / 专题页）
         * 走的都是这个 toggle，放在这里才不会出现「某个页面的打卡没有反馈」。
         * 取消勾选是撤回，不给触觉 —— 跟烟花的处理逻辑一致（放烟花等于庆祝用户改错）。 */
        if !wasDone {
            FireworksCenter.shared.fire(at: point)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    /// 导出的存档要不要带这个键 —— 空清单不写，备份文件短一截（小程序 compact 模式同一取舍）。
    static func nowMs() -> Int { Int(Date().timeIntervalSince1970 * 1000) }

    // MARK: - 统计（口径见小程序 utils/stats.js）

    /// 连续打卡天数：从今天（今天没打卡就从昨天）往回数，数到第一个断档为止。
    /// 与 stats.js 的 streakFromDays 同一条规则：今天还没看不该显示成 0 天。
    func streak(for keys: [String]) -> Int {
        var days = Set<String>()
        for key in keys {
            for (_, ts) in done[key] ?? [:] where ts > 0 {
                days.insert(Self.dayKey(ts))
            }
        }
        return Self.streakFrom(days)
    }

    /// 全部清单合计的连续打卡（「我的」页用）：只算 movies 的话，只用专题的人永远是 0 天。
    func streakAll(_ lists: [ListDef]) -> Int {
        streak(for: lists.map { $0.storageKey })
    }

    static func dayKey(_ ts: Int) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-M-d"   // 与 stats.js 的 dayKey 一致：不补零
        return f.string(from: Date(timeIntervalSince1970: Double(ts) / 1000))
    }

    static func streakFrom(_ days: Set<String>) -> Int {
        guard !days.isEmpty else { return 0 }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        var cursor = cal.startOfDay(for: Date())
        if !days.contains(dayKey(Int(cursor.timeIntervalSince1970 * 1000))) {
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = prev
        }
        var n = 0
        while days.contains(dayKey(Int(cursor.timeIntervalSince1970 * 1000))) {
            n += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }
        return n
    }

    /// 本月小结（stats.js 的 monthlyReport）：done 里的时间戳落在本月就算「本月看完」，
    /// 同一部片挂多个清单按 id 去重、取最晚那次。是「看完的日期」，不是「添加的日期」。
    func monthly(_ lists: [ListDef], now: Date = Date()) -> (month: Int, n: Int, minutes: Int, series: Int, movies: Int) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let y = cal.component(.year, from: now)
        let m = cal.component(.month, from: now)

        var byId: [String: (ts: Int, min: Int?, series: Bool)] = [:]
        for list in lists {
            let map = done[list.storageKey] ?? [:]
            for item in DataStore.shared.displayItems(list) {
                guard let ts = map[item.id], ts > 0 else { continue }
                var cur = byId[item.id] ?? (0, nil, false)
                if ts > cur.ts { cur.ts = ts }
                if cur.min == nil, let mn = item.min { cur.min = mn }
                if item.isSeries { cur.series = true }
                byId[item.id] = cur
            }
        }
        var n = 0, minutes = 0, series = 0
        for (_, r) in byId {
            let d = Date(timeIntervalSince1970: Double(r.ts) / 1000)
            guard cal.component(.year, from: d) == y, cal.component(.month, from: d) == m else { continue }
            n += 1
            minutes += r.min ?? 0
            if r.series { series += 1 }
        }
        return (m, n, minutes, series, n - series)
    }

    /// 全清单合计（stats.js 的 summarizeAll）：**按 id 去重**，任一处勾了就算已看。
    /// 直接相加会把同一部片算好几遍（endgame 与 beginner 重叠 40 部）。
    func summarize(_ lists: [ListDef]) -> (films: Int, done: Int, watching: Int, notes: Int, minutes: Int, lists: Int) {
        var byId: [String: (min: Int?, series: Bool, done: Bool, epsDone: Int, epsTotal: Int)] = [:]
        for list in lists {
            let map = done[list.storageKey] ?? [:]
            for item in DataStore.shared.displayItems(list) {
                var cur = byId[item.id] ?? (nil, false, false, 0, 0)
                if cur.min == nil, let mn = item.min { cur.min = mn }
                if item.isSeries {
                    cur.series = true
                    // 逐集进度：原生端不编辑，但从小程序导入的要能算进「在看」
                    let e = eps[list.storageKey]?[item.id] ?? [:]
                    let total = item.seasonList.reduce(0) { $0 + ($1["eps"] ?? 0) }
                    /* 修复 1：整部已看时有效已看集数按总集数算 —— 统计口径与界面同一条派生规则，
                     * 不出现「已看完但集数为 0」。 */
                    let epDone = (total > 0 && map[item.id] != nil) ? total : e.count
                    if epDone > cur.epsDone { cur.epsDone = epDone }
                    if total > cur.epsTotal { cur.epsTotal = total }
                }
                if map[item.id] != nil { cur.done = true }
                byId[item.id] = cur
            }
        }
        var doneN = 0, watching = 0, minutes = 0
        for (_, r) in byId {
            if r.done { doneN += 1; minutes += r.min ?? 0 }
            if r.series && r.epsTotal > 0 && r.epsDone > 0 && r.epsDone < r.epsTotal { watching += 1 }
        }
        return (byId.count, doneN, watching, 0, minutes, lists.filter { !DataStore.shared.displayItems($0).isEmpty }.count)
    }

    /// 倒计时天数（漫威主线卡片用）：目标日读 native-data.json 的 `release`，
    /// 按**本机日历**解析，公式仍是 `ceil((target-now)/86400)` 且不小于 0。
    /// 解析失败或已经过期返回 nil —— 调用方不显示倒计时，而不是永远挂「还有 0 天」。
    static var daysToRelease: Int? {
        guard let raw = DataStore.shared.data?.release, !raw.isEmpty else { return nil }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        guard let target = f.date(from: raw) else { return nil }
        let secs = target.timeIntervalSince(Date())
        guard secs > 0 else { return nil }
        return max(0, Int(ceil(secs / 86_400)))
    }

    /// 某条剧集的逐集进度（只读）：已看集数 / 总集数 / 每季已看。
    /// seasons 来自条目自身的季集结构；状态仍存在 ProgressStore.eps 的「季-集」键里。
    func episodeStats(_ listKey: String, _ itemId: String,
                      seasons: [[String: Int]]) -> (done: Int, total: Int, bySeason: [Int: Int]) {
        let st = SeasonMath.stats(seasons, eps[listKey]?[itemId] ?? [:])
        return (st.total, SeasonMath.total(seasons), st.bySeason)
    }

    /// **有效已看集数**（2026-12-16 反馈修复 1）：整部已看（行尾打勾）时，已看集数按总集数算。
    /// 这是派生口径，**不写回 eps**：逐集记录原样保留，取消打勾后立刻回到打勾前的逐集进度
    /// （打勾前 2/6 → 打勾显示 6/6 → 取消仍 2/6）。
    /// 总集数未知 / 为 0 时不编数字，退回逐集统计（调用方已有「总集数未取到」兜底）。
    func effectiveEpisodeStats(_ listKey: String, _ itemId: String,
                               seasons: [[String: Int]]) -> (done: Int, total: Int, bySeason: [Int: Int]) {
        let total = SeasonMath.total(seasons)
        guard total > 0, isDone(listKey, itemId) else {
            return episodeStats(listKey, itemId, seasons: seasons)
        }
        var bySeason: [Int: Int] = [:]
        for s in SeasonMath.norm(seasons) { bySeason[s.n] = s.eps }
        return (total, total, bySeason)
    }

    /// 某一集是否已看。
    func isEpisodeDone(_ listKey: String, _ itemId: String, season: Int, episode: Int) -> Bool {
        eps[listKey]?[itemId]?[SeasonMath.epKey(season, episode)] != nil
    }

    /// 点某一集：未看 → 勾上并补齐「本季 1..N-1 + 更早的整季」；已看 → 只取消这一集。
    /// 返回跨季补上的集数（别的季的勾选不在当前面板里，调用方据此提示）。
    /// 取消不做级联 —— 取消第 5 集不该顺手抹掉 6..12，与小程序同一取舍。
    @discardableResult
    func toggleEpisode(_ listKey: String, _ itemId: String, seasons: [[String: Int]],
                       season: Int, episode: Int) -> Int {
        var map = eps[listKey]?[itemId] ?? [:]
        let key = SeasonMath.epKey(season, episode)
        var hidden = 0
        if map[key] != nil {
            map.removeValue(forKey: key)
        } else {
            // 同一次操作共用同一个时间戳：补前面的集不会被拆到不同「打卡日」
            let ts = Self.nowMs()
            map[key] = ts
            // 坏数据里的 eps 可能极大；补集最多补 5 万个，避免一次点击卡死主线程。
            var budget = 50_000
            for s in SeasonMath.norm(seasons) where s.n <= season {
                let upTo = (s.n == season) ? episode - 1 : s.eps
                guard upTo >= 1 else { continue }
                for e in 1...upTo {
                    guard budget > 0 else { break }
                    budget -= 1
                    let k = SeasonMath.epKey(s.n, e)
                    if map[k] != nil { continue }
                    map[k] = ts
                    if s.n != season { hidden += 1 }
                }
            }
        }
        writeEpisodes(listKey, itemId, map, seasons: seasons)
        return hidden
    }

    /// 本季全看 / 本季全部取消。
    func setSeason(_ listKey: String, _ itemId: String, seasons: [[String: Int]],
                   season: Int, watched: Bool) {
        let n = SeasonMath.seasonEps(seasons, season)
        guard n > 0 else { return }
        var map = eps[listKey]?[itemId] ?? [:]
        let ts = Self.nowMs()
        for e in 1...n {
            let k = SeasonMath.epKey(season, e)
            if watched {
                if map[k] == nil { map[k] = ts }
            } else {
                map.removeValue(forKey: k)
            }
        }
        writeEpisodes(listKey, itemId, map, seasons: seasons)
    }

    /// 写回逐集状态 + 同步整条 done（全剧看完才算已看）。
    /// 逐集操作**不放烟花**：烟花仍只在整条打卡时放，避免每点一集炸一次。
    private func writeEpisodes(_ listKey: String, _ itemId: String,
                               _ map: [String: Int], seasons: [[String: Int]]) {
        var list = eps[listKey] ?? [:]
        if map.isEmpty { list.removeValue(forKey: itemId) } else { list[itemId] = map }
        if list.isEmpty { eps.removeValue(forKey: listKey) } else { eps[listKey] = list }

        // 整条「已看」跟逐集进度对齐：全剧看完才置 done，否则撤掉。
        // 与小程序 _syncDoneBySeason 同一口径（开始逐集后，逐集就是唯一准绳）。
        let total = SeasonMath.total(seasons)
        guard total > 0 else { save(); return }
        let doneN = SeasonMath.stats(seasons, map).total
        var dmap = done[listKey] ?? [:]
        if doneN >= total {
            if dmap[itemId] == nil { dmap[itemId] = Self.nowMs() }
        } else {
            dmap.removeValue(forKey: itemId)
        }
        done[listKey] = dmap
        save()
    }

    /// 某个子清单里「必看/主线」档的完成数（小程序 mustStat）。
    func mustStat(_ listKey: String, _ items: [Item]) -> (done: Int, total: Int) {
        let must = items.filter { $0.tier == "must" }
        return (must.filter { isDone(listKey, $0.id) }.count, must.count)
    }

    /// 专题进度（小程序 topicSummary）：**按 id 去重**，同一部片挂在两个子清单里只算一次，
    /// 且**任一处勾了就算已看** —— 所以要先把这个 id 在所有子清单里的状态并起来，
    /// 不能只看第一次遇到它的那个清单（endgame 没勾、beginner 勾了，就得算已看）。
    func topicStat(entries: [TopicEntry], itemsOf: (String) -> [Item]) -> (done: Int, total: Int) {
        var seen = Set<String>()
        var doneIds = Set<String>()
        for entry in entries {
            for item in itemsOf(entry.list) {
                seen.insert(item.id)
                if isDone(entry.storageKey, item.id) { doneIds.insert(item.id) }
            }
        }
        return (doneIds.count, seen.count)
    }

    // MARK: - 持久化

    /* 存储形状：
     *   v2 = { "done": {key: {id: ts}}, "sting": {...}, "eps": {...}, "seasons": {...} }
     *   v1 = { key: [id, id] }（首版只存 id 集合）
     * 读到 v1 就迁成 v2，时间戳给 0（「勾了但不知道哪天」——连续打卡与本月小结不把它算进任何一天，
     * 与小程序老扁平格式迁移时 d[k] = 0 的取舍一致）。迁移只做一次，写完即落 v2。 */
    private struct Snapshot: Codable {
        var done: [String: [String: Int]]?
        var sting: [String: [String: Int]]?
        var eps: [String: [String: [String: Int]]]?
        var seasons: [String: [String: [[String: Int]]]]?
    }

    private func load() {
        guard let raw = UserDefaults.standard.data(forKey: defaultsKey) else { return }
        let dec = JSONDecoder()
        if let snap = try? dec.decode(Snapshot.self, from: raw),
           snap.done != nil || snap.sting != nil || snap.eps != nil || snap.seasons != nil {
            done = snap.done ?? [:]
            sting = snap.sting ?? [:]
            eps = snap.eps ?? [:]
            seasons = snap.seasons ?? [:]
            loadError = nil
            storageBlocked = false
            migrateShortKeysIfNeeded()
            return
        }
        // v1：{ storageKey: [id] }
        if let legacy = try? dec.decode([String: [String]].self, from: raw) {
            done = legacy.mapValues { ids in ids.reduce(into: [String: Int]()) { $0[$1] = 0 } }
            loadError = nil
            storageBlocked = false
            save()
            migrateShortKeysIfNeeded()
            return
        }
        // 整份解不出来：隔离原始 raw，暂停写盘，界面报错。绝不能当成空表继续 save。
        let backup = StorageRepair.quarantine(key: defaultsKey, raw: raw)
        storageBlocked = true
        loadError = "本机进度数据损坏，已暂停写入以免覆盖。"
            + (backup.map { "原始数据备份在 \($0)。" } ?? "备份失败，请先不要操作。")
    }

    /// 用户处理完损坏数据：重试读取或放弃损坏数据。
    func retryLoad() {
        storageBlocked = false
        loadError = nil
        load()
    }

    func discardCorruptData() {
        StorageRepair.discardCorrupt(key: defaultsKey)
        done = [:]
        sting = [:]
        eps = [:]
        seasons = [:]
        storageBlocked = false
        loadError = nil
    }

    /* 2026-12-04：p11 及更早的版本把「清单短键」当存储键写（endgame），而统计、徽章与存档
     * 读的是 storageKey（mcu_endgame_v1），两边各记一套。这里把短键并进长键，逐 id 合并：
     *   · done 同一 id 取较晚时间戳（两边都勾过不丢日期）
     *   · eps 同一集取较晚时间戳，短键独有的条目照样搬过去
     *   · sting / seasons 同一 id 以长键为准，长键没有的 id 才从短键补
     * 迁完删除短键并立即落盘。短键不存在时直接返回，所以重复执行结果不变（幂等）；
     * 逐 id 合并而不是整表覆盖，保证迁移前后每张表的 id 并集不缩水。 */
    private func migrateShortKeysIfNeeded() {
        let pairs = DataStore.shared.lists.compactMap { list -> (String, String)? in
            guard list.key != list.storageKey else { return nil }
            return (list.key, list.storageKey)
        }
        guard !pairs.isEmpty else { return }

        var newDone = done
        var newSting = sting
        var newEps = eps
        var newSeasons = seasons
        var changed = false

        for (short, long) in pairs {
            if let map = newDone.removeValue(forKey: short) {
                if !map.isEmpty {
                    var target = newDone[long] ?? [:]
                    for (id, ts) in map { target[id] = max(target[id] ?? 0, ts) }
                    newDone[long] = target
                }
                changed = true
            }
            if let map = newSting.removeValue(forKey: short) {
                if !map.isEmpty {
                    var target = newSting[long] ?? [:]
                    for (id, v) in map where target[id] == nil { target[id] = v }
                    newSting[long] = target
                }
                changed = true
            }
            if let map = newEps.removeValue(forKey: short) {
                if !map.isEmpty {
                    var target = newEps[long] ?? [:]
                    for (id, inner) in map {
                        var cur = target[id] ?? [:]
                        for (ep, ts) in inner { cur[ep] = max(cur[ep] ?? 0, ts) }
                        target[id] = cur
                    }
                    newEps[long] = target
                }
                changed = true
            }
            if let map = newSeasons.removeValue(forKey: short) {
                if !map.isEmpty {
                    var target = newSeasons[long] ?? [:]
                    for (id, ss) in map where target[id] == nil { target[id] = ss }
                    newSeasons[long] = target
                }
                changed = true
            }
        }

        guard changed else { return }
        done = newDone
        sting = newSting
        eps = newEps
        seasons = newSeasons
        save()
    }

    private func save() {
        // F1：损坏数据还没处理完时拒绝写入，避免把原始数据覆盖成空表。
        guard !storageBlocked else { return }
        let snap = Snapshot(done: done, sting: sting, eps: eps, seasons: seasons)
        guard let raw = try? JSONEncoder().encode(snap) else { return }
        UserDefaults.standard.set(raw, forKey: defaultsKey)
    }

    /// 落盘校验：从 UserDefaults 重新解码，和内存里的四张表**逐项**比较。
    /// 只比 count 查不出「写失败但旧数据还在」—— 那种情况计数常常正好相等。
    func persistedMatchesMemory() -> Bool {
        guard let raw = UserDefaults.standard.data(forKey: defaultsKey),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: raw) else { return false }
        return (snap.done ?? [:]) == done
            && (snap.sting ?? [:]) == sting
            && (snap.eps ?? [:]) == eps
            && (snap.seasons ?? [:]) == seasons
    }

    // MARK: - 存档互通（utils/archive.js 的格式）

    func replaceAll(done: [String: [String: Int]], sting: [String: [String: Int]],
                    eps: [String: [String: [String: Int]]], seasons: [String: [String: [[String: Int]]]]) {
        self.done = done
        self.sting = sting
        self.eps = eps
        self.seasons = seasons
        save()
    }

    /// 合并（archive.js 的 mergeArchiveState）：只补缺失记录，不删本机已有的；
    /// 同一作品保留较晚的完成时间。导入失败时调用方负责回滚 —— 这里只在内存里改，成功后才 save。
    func merge(done addDone: [String: [String: Int]], sting addSting: [String: [String: Int]],
               eps addEps: [String: [String: [String: Int]]], seasons addSeasons: [String: [String: [[String: Int]]]]) {
        for (key, map) in addDone {
            var cur = done[key] ?? [:]
            for (id, ts) in map { cur[id] = max(cur[id] ?? 0, ts) }
            done[key] = cur
        }
        for (key, map) in addSting {
            var cur = sting[key] ?? [:]
            for (id, v) in map { cur[id] = v }
            sting[key] = cur
        }
        for (key, byItem) in addEps {
            var cur = eps[key] ?? [:]
            for (id, m) in byItem {
                var inner = cur[id] ?? [:]
                for (ep, ts) in m { inner[ep] = max(inner[ep] ?? 0, ts) }
                cur[id] = inner
            }
            eps[key] = cur
        }
        // 季集没有时间戳，无法判断谁新，以本机为准（archive.js 同一取舍）
        for (key, map) in addSeasons {
            var cur = seasons[key] ?? [:]
            for (id, ss) in map where cur[id] == nil { cur[id] = ss }
            seasons[key] = cur
        }
        save()
    }

    // MARK: - 徽章（stats.js 的 evalBadges，同一批规则）

    func badges(for list: ListDef) -> [(icon: String, name: String, got: Bool)] {
        let rows = DataStore.shared.displayItems(list)
        let doneN = rows.filter { isDone(list.storageKey, $0.id) }.count
        let allDone = !rows.isEmpty && doneN == rows.count
        let mustRows = rows.filter { $0.tier == "must" }
        let optRows = rows.filter { $0.tier == "opt" }
        let highRows = rows.filter { (Double($0.d) ?? 0) >= 8.5 }
        let s = streak(for: [list.storageKey])

        return list.badges.map { b in
            var got = false
            switch b.kind {
            case "streak7": got = s >= 7
            case "all": got = allDone
            case "must": got = !mustRows.isEmpty && mustRows.allSatisfy { isDone(list.storageKey, $0.id) }
            case "opt": got = !optRows.isEmpty && optRows.allSatisfy { isDone(list.storageKey, $0.id) }
            case "done": got = doneN >= (b.need ?? 10)
            case "high": got = !highRows.isEmpty && highRows.allSatisfy { isDone(list.storageKey, $0.id) }
            case "stinger":
                // 彩蛋：原生端没有彩蛋编辑入口，只能看导入的存档；没有标记就判未获得（不猜）
                got = false
            default: got = false
            }
            return (b.icon, b.name, got)
        }
    }
}

/* 封面读本地文件。501 张图随包发布，不走网络；
 * 用 NSCache 缓存已解码的图，避免长列表来回滚动时反复解码。
 * 封面与专题图标都在 AppData 下（img/ 与 images/），同一个入口。 */
final class PosterCache {
    static let shared = PosterCache()
    private let cache = NSCache<NSString, UIImage>()
    private var missing: Set<String> = []

    /// 远程海报内存缓存（搜索候选 / 我的片单的豆瓣封面）。按 URL 缓存，
    /// 避免同一张图在候选刷新、来回导航时重复下载；失败不缓存，下次还能重试。
    private let remoteCache = NSCache<NSString, UIImage>()

    func remoteImage(_ url: String) -> UIImage? {
        guard !url.isEmpty else { return nil }
        return remoteCache.object(forKey: url as NSString)
    }

    func setRemoteImage(_ url: String, _ img: UIImage) {
        guard !url.isEmpty else { return }
        remoteCache.setObject(img, forKey: url as NSString)
    }

    func image(_ name: String) -> UIImage? {
        guard !name.isEmpty else { return nil }
        if let hit = cache.object(forKey: name as NSString) { return hit }
        if missing.contains(name) { return nil }
        guard let img = UIImage(contentsOfFile: Bundle.main.bundlePath + "/AppData/" + name) else {
            missing.insert(name)
            return nil
        }
        cache.setObject(img, forKey: name as NSString)
        return img
    }
}
