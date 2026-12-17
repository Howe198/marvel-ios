import Foundation

/* 存档文件：与小程序 utils/archive.js **同一个格式**，这是两端能互相导入的前提。
 *
 * {
 *   "app": "marvel-checklist",
 *   "kind": "progress",
 *   "version": 1,
 *   "exportedAt": "2026-12-01T10:00:00Z",
 *   "stats": { "works": 297, "done": 12, "streak": 3 },
 *   "lists": { "<storageKey>": { "done": {id: ts}, "sting": {...}, "eps": {...}, "seasons": {...} } }
 * }
 *
 * 三条纪律（都来自 archive.js 踩过的坑）：
 *   ① 只装存档字段，不装缓存与设置 —— 缓存可以重新拉，服务地址换机器本来就该重配。
 *   ② 导入进来的东西是**外部数据**：一律清洗（键长、__proto__、数值范围），不清洗就等于
 *      把别人手改过的 JSON 原样写进本机存储。
 *   ③ 写入失败要能回滚：先拍本机快照，写坏了整份恢复 —— 半份存档比导入失败更糟。
 */
enum Archive {
    static let app = "marvel-checklist"
    static let kind = "progress"
    static let version = 1
    /// 与 storageKey 一一对应；导入时只认这几个键（别的一律忽略）
    static let knownKeys = [
        "mcu_endgame_v1", "mcu_beginner_v1", "mcu_movies_v1", "sw_order_v1",
        "annual25_movie_v1", "annual25_tv_v1", "emmy_v1", "appletv_v1",
    ]

    struct Payload {
        let done: [String: [String: Int]]
        let sting: [String: [String: Int]]
        let eps: [String: [String: [String: Int]]]
        let seasons: [String: [String: [[String: Int]]]]
        /// mcu_movies_v1 的 items（我的片单）。空数组 + itemsPresent=false 表示这份存档没带片单。
        let items: [[String: Any]]
        let itemsPresent: Bool
        let exportedAt: String
        /// 备份时写的去重后已看数（只用于预览，不写进本机）
        let statDone: Int?
        let encoded: Data
    }

    /// 导出的文件名与小程序一致：观影进度备份-20261201.json
    static func fileName(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyyMMdd"
        return "观影进度备份-" + f.string(from: date) + ".json"
    }

    /* ---------- 导出 ---------- */
    static func export(_ progress: ProgressStore, lists: [ListDef]) -> Data? {
        let stats = progress.summarize(lists)
        var listsOut: [String: Any] = [:]
        for list in lists {
            var one: [String: Any] = [:]
            // 我的片单（mcu_movies_v1）的条目来自 WatchlistStore，不是 native-data.json：
            // 小程序那边也是把 state.items 一起写进存档，这里必须同口径，否则互通会丢片单。
            if list.storageKey == WatchlistStore.storageKey {
                let items = WatchlistStore.shared.archiveItems()
                if !items.isEmpty { one["items"] = items }
                if let d = progress.done[list.storageKey], !d.isEmpty { one["done"] = d }
                if let s = progress.sting[list.storageKey], !s.isEmpty { one["sting"] = s }
                if let e = progress.eps[list.storageKey], !e.isEmpty { one["eps"] = e }
                if let ss = progress.seasons[list.storageKey], !ss.isEmpty { one["seasons"] = ss }
                listsOut[list.storageKey] = one
                continue
            }
            // ★ 存档里的键是 storageKey（mcu_endgame_v1），不是清单短键（endgame）——
            //   两端靠这个键对齐，写错了小程序一个清单都认不出来。
            if let d = progress.done[list.storageKey], !d.isEmpty { one["done"] = d }
            if let s = progress.sting[list.storageKey], !s.isEmpty { one["sting"] = s }
            if let e = progress.eps[list.storageKey], !e.isEmpty { one["eps"] = e }
            if let ss = progress.seasons[list.storageKey], !ss.isEmpty { one["seasons"] = ss }
            // 空清单也写一个空对象：小程序那边 applyArchive('replace') 靠「键在不在」决定清不清
            listsOut[list.storageKey] = one
        }
        let iso = ISO8601DateFormatter()
        iso.timeZone = TimeZone(identifier: "UTC")
        let root: [String: Any] = [
            "app": app,
            "kind": kind,
            "version": version,
            "exportedAt": iso.string(from: Date()),
            "stats": ["works": stats.films, "done": stats.done, "streak": progress.streakAll(lists)],
            "lists": listsOut,
        ]
        guard JSONSerialization.isValidJSONObject(root) else { return nil }
        return try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    /* ---------- 导入：解析 + 清洗 ---------- */
    enum ImportError: LocalizedError {
        case notJSON, notArchive, badVersion, noLists, noKnownList, tooLarge

        var errorDescription: String? {
            switch self {
            case .notJSON: return "不是一份 JSON 文件"
            case .notArchive: return "不是「我的片单」的备份文件"
            case .badVersion: return "备份版本无法识别，请先更新 App"
            case .noLists: return "备份里没有清单数据"
            case .noKnownList: return "备份里没有可识别的清单"
            case .tooLarge: return "文件太大，不像是本应用的备份（通常不到 1 MB）"
            }
        }
    }

    static func parse(_ data: Data) throws -> Payload {
        // 与小程序同一道闸：正常备份不到 1 MB，超过 4 MB 一律不认
        guard data.count <= 4 * 1024 * 1024 else { throw ImportError.tooLarge }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ImportError.notJSON
        }
        guard (obj["app"] as? String) == app, (obj["kind"] as? String) == kind else {
            throw ImportError.notArchive
        }
        guard let v = obj["version"] as? Int, v >= 1 else { throw ImportError.badVersion }
        guard v <= version else { throw ImportError.badVersion }
        guard let listsRaw = obj["lists"] as? [String: Any] else { throw ImportError.noLists }

        var done: [String: [String: Int]] = [:]
        var sting: [String: [String: Int]] = [:]
        var eps: [String: [String: [String: Int]]] = [:]
        var seasons: [String: [String: [[String: Int]]]] = [:]
        var items: [[String: Any]] = []
        var itemsPresent = false
        var known = 0

        for (key, value) in listsRaw {
            guard knownKeys.contains(key) else { continue }
            guard let one = value as? [String: Any] else { continue }
            known += 1
            // 空对象也要留键：覆盖导入时「键在但为空」表示「这份清单要清空」
            let d = cleanTsMap(one["done"])
            let s = cleanFlagMap(one["sting"])
            let e = cleanNestedTs(one["eps"])
            let ss = cleanSeasons(one["seasons"])
            done[key] = d
            sting[key] = s
            eps[key] = e
            seasons[key] = ss
            // 自建片单的条目只在 mcu_movies_v1 里出现（archive.js 同样只在 movies 写 items）
            if key == WatchlistStore.storageKey, let raw = one["items"] as? [[String: Any]] {
                itemsPresent = true
                items = cleanItems(raw)
            }
        }
        guard known > 0 else { throw ImportError.noKnownList }

        let stats = obj["stats"] as? [String: Any]
        let encoded = (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]))
            ?? Data()

        return Payload(done: done, sting: sting, eps: eps, seasons: seasons,
                       items: items, itemsPresent: itemsPresent,
                       exportedAt: (obj["exportedAt"] as? String) ?? "",
                       statDone: (stats?["done"] as? NSNumber)?.intValue,
                       encoded: encoded)
    }

    /// 预览文案：与 archive.js 的 previewArchive 同一组数字（勾选 / 彩蛋 / 自建 / 已看）
    static func preview(_ p: Payload) -> [String] {
        var doneN = 0, eggs = 0, items = 0
        for (key, map) in p.done {
            doneN += map.count
            eggs += (p.sting[key] ?? [:]).count
            items += 0
        }
        var lines: [String] = []
        if !p.exportedAt.isEmpty { lines.append("导出时间 " + fmt(p.exportedAt)) }
        lines.append("勾选 \(doneN) 条 · 彩蛋 \(eggs) 条 · 自建片单 \(p.items.count) 条 · 清单 \(p.done.count) 份")
        if let d = p.statDone { lines.append("备份时去重后已看 \(d) 部") }
        return lines
    }

    static func fmt(_ iso: String) -> String {
        let f = ISO8601DateFormatter()
        guard let d = f.date(from: iso) else { return "时间未知" }
        let out = DateFormatter()
        out.calendar = Calendar(identifier: .gregorian)
        out.locale = Locale(identifier: "en_US_POSIX")
        out.timeZone = .current
        out.dateFormat = "yyyy-MM-dd HH:mm"
        return out.string(from: d)
    }

    /// 2100-01-01 的毫秒时间戳；超过就视为坏值，不参与统计/日期计算。
    static let maxTimestampMs = 4_102_444_800_000

    /* ---------- 清洗（对应 archive.js 的 clean* 系列） ---------- */
    private static func safeKey(_ k: String) -> Bool {
        !k.isEmpty && k.count <= 80 && k != "__proto__" && k != "constructor" && k != "prototype"
    }

    /// done / eps 里的值：数字或数字字符串，> 0 才算（true 也认，当 1）
    private static func cleanTsMap(_ raw: Any?) -> [String: Int] {
        var out: [String: Int] = [:]
        guard let m = raw as? [String: Any] else { return out }
        for (k, v) in m where safeKey(k) {
            if let b = v as? Bool, b { out[k] = 1; continue }
            let n: Int?
            if let i = v as? Int { n = i }
            // H-k：Double 1e100 直接 Int(d) 会 trap；只有能精确转成 Int 且在合理时间戳内才收。
            else if let d = v as? Double { n = Int(exactly: d) }
            else if let s = v as? String { n = Int(s) }
            else { n = nil }
            if let n, n > 0, n <= Self.maxTimestampMs { out[k] = n }
        }
        return out
    }

    /// sting：真值 / 数字 / 短字符串都收（与 cleanFlagMap 一致）
    private static func cleanFlagMap(_ raw: Any?) -> [String: Int] {
        var out: [String: Int] = [:]
        guard let m = raw as? [String: Any] else { return out }
        for (k, v) in m where safeKey(k) {
            if let b = v as? Bool { if b { out[k] = 1 }; continue }
            if let i = v as? Int, i > 0 { out[k] = i; continue }
            if let s = v as? String, s.count <= 40 { out[k] = 1 }
        }
        return out
    }

    private static func cleanNestedTs(_ raw: Any?) -> [String: [String: Int]] {
        var out: [String: [String: Int]] = [:]
        guard let m = raw as? [String: Any] else { return out }
        for (id, v) in m where safeKey(id) {
            let inner = cleanTsMap(v)
            if !inner.isEmpty { out[id] = inner }
        }
        return out
    }

    /// 自建单品条目：与 archive.js 的 cleanItems 同一套清洗 ——
    /// 必须有 id / title，键名安全，单值长度有上限，数组不超过 2000 条。
    static func cleanItems(_ raw: [[String: Any]]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for it in raw {
            if out.count >= 2000 { break }
            guard let id = it["id"] as? String, safeKey(id),
                  let title = it["title"] as? String, !title.isEmpty, title.count <= 200 else { continue }
            var copy: [String: Any] = [:]
            for (k, v) in it where safeKey(k) {
                if k == "seasons" {
                    // H-k：条目自带的 seasons 也要过上限，不能原样吃进内存。
                    let ss = cleanItemSeasons(v)
                    if !ss.isEmpty { copy[k] = ss }
                    continue
                }
                if let str = v as? String, str.count > 4000 { continue }
                copy[k] = v
            }
            out.append(copy)
        }
        return out
    }

    /// 单条目的季集清洗：最多 200 季，季号 1...999，集数 0...9999。
    private static func cleanItemSeasons(_ raw: Any?) -> [[String: Int]] {
        guard let arr = raw as? [[String: Any]], !arr.isEmpty else { return [] }
        var out: [[String: Int]] = []
        for x in arr.prefix(200) {
            let n = (x["n"] as? NSNumber)?.intValue ?? 0
            let eps = (x["eps"] as? NSNumber)?.intValue ?? 0
            guard n >= 1, n <= 999 else { continue }
            out.append(["n": n, "eps": (eps >= 0 && eps <= 9999) ? eps : 0])
        }
        return out
    }

    private static func cleanSeasons(_ raw: Any?) -> [String: [[String: Int]]] {
        var out: [String: [[String: Int]]] = [:]
        guard let m = raw as? [String: Any] else { return out }
        for (id, v) in m where safeKey(id) {
            guard let arr = v as? [[String: Any]], !arr.isEmpty, arr.count <= 200 else { continue }
            var ss: [[String: Int]] = []
            for x in arr {
                let n = (x["n"] as? NSNumber)?.intValue ?? 0
                let eps = (x["eps"] as? NSNumber)?.intValue ?? 0
                guard n >= 1, n <= 999 else { continue }
                ss.append(["n": n, "eps": (eps >= 0 && eps <= 9999) ? eps : 0])
            }
            if !ss.isEmpty { out[id] = ss }
        }
        return out
    }
}
