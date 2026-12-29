import Foundation

/* 第七批第 6 步：记住「每集看到哪儿」（继续观看 / 最近观看）。
 *
 * 三条边界（红线与 wan 的要求）：
 *   · **只存本机**：新键 `native_play_marks_v1`，不进存档格式（Archive 导出不认它），
 *     也不写任何播放地址 —— 位置按 (清单 key, 条目 id, 季, 集) 认，续播时重新查源拿地址，
 *     所以本地不落地任何源站 URL（红线：不出现真实源地址）。
 *   · **不改打卡口径**：这里只记「看到第几秒」，与第五批 90% 弹确认、点「标记」才写打卡
 *     完全无关；看过 95% 也只把这条记成「已看完」用来隐藏「继续」入口，不写打卡。
 *   · **不猜**：时长未知（直播 / 拿不到 duration）就只记位置、不显示「还剩多少分钟」；
 *     位置太靠前（< 20 秒）不记，免得「继续观看」里全是刚点开的片。
 */
struct PlayMark: Codable, Identifiable, Equatable {
    var id: String { "\(key)|\(itemId)|\(season)|\(episode)|\(lineName)" }
    var key: String          // 清单 key（我的片单是 mcu_movies_v1）
    var itemId: String       // 条目 id
    var title: String        // 展示用片名（条目以后被删也不至于这行变成空白）
    var cover: String        // 展示用封面（本地文件名或豆瓣地址，与详情页同一条取图逻辑）
    var season: Int          // 0 = 电影 / 没有季集
    var episode: Int         // 0 = 电影
    var episodeIndex: Int    // 线路里的第几个播放项（1 起），续播按它找同一集
    var episodeName: String  // 线路给的集名（「第03集」这类）
    var lineName: String     // 线路名，续播优先找同名线路
    var lineCount: Int       // 这条线路几集（换了线路、集数对不上时降级用同序号）
    var position: Double     // 秒
    var duration: Double     // 秒；0 = 不知道
    var updated: Date
    var finished: Bool       // 看到 ≥95%（只用于隐藏「继续」，不是打卡）
    /// 来源渠道：常规 / TVBox。旧记录没有这个字段（nil）→ 按老口径在两个渠道里找；
    /// 有记录时续播优先回原渠道。只存本机，不进存档。
    var channel: VodChannel?

    /// 「第 3 集」/「第 2 季第 3 集」/ 电影返回空串
    var episodeText: String {
        guard episode > 0 else { return "" }
        return season > 1 ? "第 \(season) 季第 \(episode) 集" : "第 \(episode) 集"
    }

    /// 「还剩 23 分钟」；时长未知时说「已看到 12:34」（不编剩余时间）
    var remainText: String {
        if duration > 1 {
            let left = max(0, duration - position)
            let min = Int((left / 60).rounded(.up))
            if min <= 0 { return "还剩不到 1 分钟" }
            if min < 60 { return "还剩 \(min) 分钟" }
            let h = min / 60, m = min % 60
            return m == 0 ? "还剩 \(h) 小时" : "还剩 \(h) 小时 \(m) 分"
        }
        return "已看到 \(PlayMark.clock(position))"
    }

    /// 「第 3 集 · 还剩 23 分钟」/「电影 · 还剩 41 分钟」
    var lineText: String {
        let head = episodeText.isEmpty ? "电影" : episodeText
        return head + " · " + remainText
    }

    static func clock(_ seconds: Double) -> String {
        let t = max(0, Int(seconds.rounded()))
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

extension PlayMark {
    /// 向后兼容解码：旧记录没有 channel 字段，decodeIfPresent → nil（不 throw）。
    /// 放在 extension 里，保留结构体的 memberwise init（现有构造调用不用改）。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        itemId = try c.decode(String.self, forKey: .itemId)
        title = try c.decode(String.self, forKey: .title)
        cover = try c.decode(String.self, forKey: .cover)
        season = try c.decode(Int.self, forKey: .season)
        episode = try c.decode(Int.self, forKey: .episode)
        episodeIndex = try c.decode(Int.self, forKey: .episodeIndex)
        episodeName = try c.decode(String.self, forKey: .episodeName)
        lineName = try c.decode(String.self, forKey: .lineName)
        lineCount = try c.decode(Int.self, forKey: .lineCount)
        position = try c.decode(Double.self, forKey: .position)
        duration = try c.decode(Double.self, forKey: .duration)
        updated = try c.decode(Date.self, forKey: .updated)
        finished = try c.decode(Bool.self, forKey: .finished)
        channel = try c.decodeIfPresent(VodChannel.self, forKey: .channel)
    }

    /// 显式编码（与上面的解码成对，不依赖编译器合成）。
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
        try c.encode(itemId, forKey: .itemId)
        try c.encode(title, forKey: .title)
        try c.encode(cover, forKey: .cover)
        try c.encode(season, forKey: .season)
        try c.encode(episode, forKey: .episode)
        try c.encode(episodeIndex, forKey: .episodeIndex)
        try c.encode(episodeName, forKey: .episodeName)
        try c.encode(lineName, forKey: .lineName)
        try c.encode(lineCount, forKey: .lineCount)
        try c.encode(position, forKey: .position)
        try c.encode(duration, forKey: .duration)
        try c.encode(updated, forKey: .updated)
        try c.encode(finished, forKey: .finished)
        try c.encodeIfPresent(channel, forKey: .channel)
    }

    enum CodingKeys: String, CodingKey {
        case key, itemId, title, cover, season, episode, episodeIndex, episodeName
        case lineName, lineCount, position, duration, updated, finished, channel
    }
}

/// 本地播放位置表。只在本机 UserDefaults，不进存档。
final class PlayProgressStore: ObservableObject {
    static let shared = PlayProgressStore()

    /// 新键声明（PR 里同步写了）：`native_play_marks_v1` = [PlayMark] 的 JSON。
    static let storageKey = "native_play_marks_v1"
    /// 只留最近 20 条，免得越长越大；我的片单/清单里大部分片不会同时在看。
    static let maxCount = 20
    /// 位置低于这个秒数不记（刚点开就退的不算「在看」）
    static let minPosition: Double = 20
    /// 剩余低于这个秒数算看完（隐藏「继续」，但不写打卡）
    static let endMargin: Double = 30

    @Published private(set) var marks: [PlayMark] = []

    private let defaultsKey = storageKey

    private init() { load() }

    /// 某部片最新的一条「还没看完」的记录（首页/详情页「继续」入口用）。
    func latest(key: String, itemId: String) -> PlayMark? {
        marks.first { $0.key == key && $0.itemId == itemId && !$0.finished }
    }

    /// 「最近观看」行：最近 5 条没看完的，按时间倒序。
    func recent(_ limit: Int = 5) -> [PlayMark] {
        Array(marks.filter { !$0.finished }.prefix(limit))
    }

    /// 播放器每秒报一次，这里做节流后的落盘。规则集中在 record 里，调用方不用判断。
    func record(_ mark: PlayMark) {
        guard mark.duration > 0 || mark.position > Self.minPosition else { return }
        var m = mark
        if m.position < Self.minPosition && !m.finished { return }
        if m.duration > 1 {
            m.finished = m.position / m.duration >= 0.95
            if m.duration - m.position <= Self.endMargin { m.finished = true }
        }
        marks.removeAll { $0.id == m.id }
        marks.insert(m, at: 0)
        marks = Array(marks.prefix(Self.maxCount))
        save()
    }

    // 设备备份独立于小程序存档；只合并较新的位置，不清除本机记录。
    func mergeDeviceBackup(_ incoming: [PlayMark]) -> Bool {
        if let data = defaults.data(forKey: defaultsKey),
           (try? JSONDecoder().decode([PlayMark].self, from: data)) == nil { return false }
        var merged = [String: PlayMark]()
        for mark in marks + incoming {
            if let old = merged[mark.id], old.updated >= mark.updated { continue }
            merged[mark.id] = mark
        }
        let next = Array(merged.values.sorted { $0.updated > $1.updated }.prefix(Self.maxCount))
        guard let data = try? JSONEncoder().encode(next) else { return false }
        let old = defaults.data(forKey: defaultsKey)
        defaults.set(data, forKey: defaultsKey)
        guard let raw = defaults.data(forKey: defaultsKey),
              (try? JSONDecoder().decode([PlayMark].self, from: raw)) == next else {
            if let old { defaults.set(old, forKey: defaultsKey) }
            else { defaults.removeObject(forKey: defaultsKey) }
            return false
        }
        marks = next
        return true
    }

    func clearAll() {
        marks = []
        defaults.removeObject(forKey: defaultsKey)
    }

    private func load() {
        guard let data = defaults.data(forKey: defaultsKey),
              let list = try? JSONDecoder().decode([PlayMark].self, from: data) else { return }
        marks = list.sorted { $0.updated > $1.updated }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(marks) else { return }
        defaults.set(data, forKey: defaultsKey)
    }

    private let defaults = UserDefaults.standard
}