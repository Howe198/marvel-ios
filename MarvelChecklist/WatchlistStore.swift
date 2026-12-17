import Foundation
import Combine

/* 「我的片单」（待看清单）—— 条目存在本机 UserDefaults 的 native_watchlist_v1；
 * 存档互通与打卡状态沿用小程序 mcu_movies_v1（storageKey），两者不是同一个键。
 *
 * 为什么存档必须复用而不是新开一个键：
 *   · 小程序的 utils/lists.js 里 movies 就是「用户自建/待看清单」，存档键 mcu_movies_v1；
 *   · archive.js 的 groups() 会把它的 state.items 一并写进存档，两端靠这个键互通；
 *   · 新开键 = 存档里多一份没人认的数据，且「加入片单」在小程序和 iOS 之间无法共享。
 *
 * 数据形状与小程序一致（lists.js 的 itemsOf('movies') 读的就是这些字段）：
 *   { id, title, type, seasons:[{n,eps}], from, added, year, en, min, ratings:{d,r,i},
 *     intro, note, cover, coverSmall }
 * 其中 id 由本端生成（mv + 时间戳 + 随机），小程序那边同样用 mv 前缀，互不冲突。
 *
 * 打卡状态：与其它清单一样存进 ProgressStore 的 done["mcu_movies_v1"]，
 * 所以存档导出/导入、连续打卡、徽章、统计全都自动覆盖到，不需要额外通道。
 */
final class WatchlistStore: ObservableObject {
    static let shared = WatchlistStore()

    /// 小程序 lists.js 里 movies 的存档键。**不要改**：改了存档就不通了。
    static let storageKey = "mcu_movies_v1"

    struct Entry: Identifiable, Codable, Equatable {
        let id: String
        let title: String
        var type: String          // 电影 / 剧集
        var year: String
        var en: String
        var min: Int?
        var d: String             // 豆瓣分
        var intro: String
        var note: String          // 备注（原生端暂无编辑入口，导入的保留）
        var cover: String         // 本地封面文件名（从本地清单条目加入时带过来，AppData/img/ 下）
        var coverRemote: String   // 豆瓣封面地址（m 档，搜索候选加入时用）
        var added: Int            // 加入时间戳(ms)
        var doubanId: String      // 豆瓣 subject id，便于以后补资料
        /// 季集结构（[{n, eps}]）。老存档没有这个键 → nil，逐集面板按取到的详情再补。
        var seasons: [[String: Int]]?

        var isSeries: Bool { type.contains("剧集") }

        init(id: String, title: String, type: String, year: String, en: String,
             min: Int?, d: String, intro: String, note: String, cover: String,
             coverRemote: String, added: Int, doubanId: String, seasons: [[String: Int]]?) {
            self.id = id
            self.title = title
            self.type = type
            self.year = year
            self.en = en
            self.min = min
            self.d = d
            self.intro = intro
            self.note = note
            self.cover = cover
            self.coverRemote = coverRemote
            self.added = added
            self.doubanId = doubanId
            self.seasons = seasons
        }

        /// F1：老/坏存档少字段时不再整条 throw。除 id/title 外全部 decodeIfPresent + 默认值。
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            title = try c.decode(String.self, forKey: .title)
            type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
            year = try c.decodeIfPresent(String.self, forKey: .year) ?? ""
            en = try c.decodeIfPresent(String.self, forKey: .en) ?? ""
            min = try c.decodeIfPresent(Int.self, forKey: .min)
            d = try c.decodeIfPresent(String.self, forKey: .d) ?? ""
            intro = try c.decodeIfPresent(String.self, forKey: .intro) ?? ""
            note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
            cover = try c.decodeIfPresent(String.self, forKey: .cover) ?? ""
            coverRemote = try c.decodeIfPresent(String.self, forKey: .coverRemote) ?? ""
            added = try c.decodeIfPresent(Int.self, forKey: .added) ?? 0
            doubanId = try c.decodeIfPresent(String.self, forKey: .doubanId) ?? ""
            seasons = try c.decodeIfPresent([[String: Int]].self, forKey: .seasons)
        }

        private enum CodingKeys: String, CodingKey {
            case id, title, type, year, en, min, d, intro, note, cover, coverRemote, added, doubanId, seasons
        }
    }

    @Published private(set) var entries: [Entry] = []

    /// F1：坏数据隔离 / 暂停写盘。
    @Published private(set) var loadError: String?
    @Published private(set) var storageBlocked = false

    private let defaultsKey = "native_watchlist_v1"

    private init() { load() }

    func contains(title: String) -> Bool {
        let k = MatchKey.norm(title)
        return entries.contains { MatchKey.norm($0.title) == k }
    }

    func contains(doubanId: String) -> Bool {
        guard !doubanId.isEmpty else { return false }
        return entries.contains { $0.doubanId == doubanId }
    }

    /// 加入（同名去重，与网页版 _addOne 的 normKey 判重同一口径）。
    /// 返回 false 表示已存在。
    @discardableResult
    func add(title: String, type: String, year: String = "", d: String = "",
             cover: String = "", doubanId: String = "", intro: String = "",
             coverLocal: String = "", seasons: [[String: Int]] = []) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        guard !contains(title: t) else { return false }
        let id = "mv" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36)
            + String(UUID().uuidString.prefix(3)).lowercased()
        let e = Entry(id: id, title: t, type: type, year: year, en: "", min: nil,
                      d: d, intro: intro, note: "", cover: coverLocal, coverRemote: cover,
                      added: Int(Date().timeIntervalSince1970 * 1000), doubanId: doubanId,
                      seasons: seasons.isEmpty ? nil : seasons)
        entries.append(e)
        save()
        return true
    }

    func remove(id: String) {
        entries.removeAll { $0.id == id }
        save()
    }

    func remove(title: String) {
        let k = MatchKey.norm(title)
        entries.removeAll { MatchKey.norm($0.title) == k }
        save()
    }

    /// 补全某条自建影片的季集结构：老存档没有 seasons 时，
    /// 打开详情拿到豆瓣集数后回填；用户已有的结构不会被覆盖成空。
    func setSeasons(id: String, seasons: [[String: Int]]) {
        guard !seasons.isEmpty,
              let i = entries.firstIndex(where: { $0.id == id }),
              entries[i].seasons != seasons else { return }
        entries[i].seasons = seasons
        save()
    }

    // MARK: - 持久化

    private func load() {
        guard let raw = UserDefaults.standard.data(forKey: defaultsKey) else { return }
        let decoded = StorageRepair.lossyArray(Entry.self, from: raw)
        if decoded.fatal {
            let backup = StorageRepair.quarantine(key: defaultsKey, raw: raw)
            storageBlocked = true
            loadError = "本机片单数据损坏，已暂停写入以免覆盖。"
                + (backup.map { "原始数据备份在 \($0)。" } ?? "备份失败，请先不要操作。")
            return
        }
        entries = decoded.items
        storageBlocked = false
        if decoded.dropped > 0 {
            // 坏一条丢一条，但原始 raw 留备份；允许继续写，不因一条坏数据锁死整张表。
            _ = StorageRepair.quarantine(key: defaultsKey, raw: raw)
            loadError = "有 \(decoded.dropped) 条片单数据损坏，已跳过；原始数据已隔离备份。"
        } else {
            loadError = nil
        }
    }

    private func save() {
        guard !storageBlocked else { return }
        guard let raw = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(raw, forKey: defaultsKey)
    }

    func retryLoad() {
        storageBlocked = false
        loadError = nil
        load()
    }

    func discardCorruptData() {
        StorageRepair.discardCorrupt(key: defaultsKey)
        entries = []
        storageBlocked = false
        loadError = nil
    }

    /// 局部损坏只是警告（可写）；用户确认后收起提示，不删数据。
    func clearLoadWarning() {
        if !storageBlocked { loadError = nil }
    }

    /// H-n：导入后从磁盘读回比对，不能只比刚写过的内存。
    func persistedMatchesMemory() -> Bool {
        guard let raw = UserDefaults.standard.data(forKey: defaultsKey),
              let back = try? JSONDecoder().decode([Entry].self, from: raw) else { return false }
        return back == entries
    }

    // MARK: - 存档互通用的状态形状

    /// 转成小程序 mcu_movies_v1 的 items 形状 —— 导出存档时由 Archive 调，
    /// 这样 iOS 加的片能在小程序里看到，反之导入时也走同一个反向转换。
    func archiveItems() -> [[String: Any]] {
        entries.map { e in
            var one: [String: Any] = [
                "id": e.id,
                "title": e.title,
                "type": e.type,
                "added": e.added,
                "year": e.year,
                "en": e.en,
                "note": e.note,
                "intro": e.intro,
            ]
            if let m = e.min { one["min"] = m }
            var ratings: [String: Any] = [:]
            if !e.d.isEmpty { ratings["d"] = e.d }
            if !ratings.isEmpty { one["ratings"] = ratings }
            if e.isSeries {
                // 有真实季集就写真实的（与小程序 itemsOf 同形状）；没有才退回旧的 1×1 占位。
                let ss = (e.seasons?.isEmpty == false ? e.seasons : nil) ?? [["n": 1, "eps": 1]]
                one["seasons"] = ss
            }
            if !e.coverRemote.isEmpty { one["cover"] = e.coverRemote }
            return one
        }
    }

    /// 从小程序存档的 items 反向吃进来（导入存档时用）。按 id 去重。
    func ingest(_ items: [[String: Any]]) {
        var have = Set(entries.map { $0.id })
        for it in items {
            guard let id = it["id"] as? String, !id.isEmpty,
                  let title = it["title"] as? String, !title.isEmpty else { continue }
            if have.contains(id) { continue }
            let ratings = it["ratings"] as? [String: Any]
            let dd = (ratings?["d"]).map { String(describing: $0) } ?? ""
            var seasonsOut: [[String: Int]] = []
            if let seasons = it["seasons"] as? [[String: Any]] {
                // H-k：季数/集数都设上限，避免导入 1e9 集把统计与勾选循环拖死。
                for s in seasons.prefix(200) {
                    let n = (s["n"] as? NSNumber)?.intValue ?? 1
                    let eps = (s["eps"] as? NSNumber)?.intValue ?? 0
                    guard n >= 1, n <= 999, eps >= 0, eps <= 9999 else { continue }
                    seasonsOut.append(["n": n, "eps": eps])
                }
            }
            let ep = SeasonMath.total(seasonsOut)
            let type = (it["type"] as? String) ?? (ep > 0 ? "剧集" : "电影")
            let e = Entry(id: id, title: title, type: type,
                          year: (it["year"] as? String) ?? "",
                          en: (it["en"] as? String) ?? "",
                          min: (it["min"] as? NSNumber)?.intValue,
                          d: dd, intro: (it["intro"] as? String) ?? "",
                          note: (it["note"] as? String) ?? "",
                          cover: "", coverRemote: (it["cover"] as? String) ?? "",
                          added: (it["added"] as? NSNumber)?.intValue ?? 0,
                          doubanId: "",
                          seasons: seasonsOut.isEmpty ? nil : seasonsOut)
            entries.append(e)
            have.insert(id)
        }
        save()
    }

    /// 覆盖导入：整份替换
    func replaceAll(_ items: [[String: Any]]) {
        entries = []
        ingest(items)
    }

    /// 导入失败回滚：把内存里的条目整份换回快照。
    /// 走 `entries` 而不是存档形状，避免 cover / doubanId 这类存档不带的字段被清洗掉。
    func restore(_ snapshot: [Entry]) {
        entries = snapshot
        save()
    }
}
