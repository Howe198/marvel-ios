import Foundation

/* 热门池的本地暂存 + 视图状态。
 *
 * 对应小程序 pages/hot 的 HOT_CACHE_KEY / HOT_CACHE_TTL：
 *   · 冷启动立刻有海报可看（避免「进去空荡荡」），3 天过期
 *   · **失败路径不写缓存**、空池不覆盖旧缓存 —— 否则一次限流就会把「没拉到」钉成
 *     「上次就是这些」，下次冷启动照样是空的，还看不出来是失败
 *
 * 与小程序的一处差别（PR 里说明）：小程序只缓存池子，这里连「上次成功时间」一起存，
 * 冷启动时能显示「上次 12:05」而不是谎报「更新于刚才」。
 */
enum HotCache {
    private static let key = "native_hot_cache_v1"
    private static let ttl: TimeInterval = 3 * 86_400

    struct Payload: Codable {
        let at: Date
        /// "movie:hot" → 条目（与小程序 _hotRaw 的键一致）
        let pools: [String: [DoubanClient.HotItem]]
    }

    static func load() -> Payload? {
        guard let raw = UserDefaults.standard.data(forKey: key),
              let p = try? JSONDecoder().decode(Payload.self, from: raw) else { return nil }
        guard Date().timeIntervalSince(p.at) <= ttl else { return nil }
        return p
    }

    /// 只写非空池子；一条都没有就不覆盖旧缓存。
    /// 与磁盘上现有缓存**合并**：部分板块限流/只切了一个 tab 时，不能把其它板块上次拉到的池子抹掉。
    /// 旧缓存已经过期就不合并 —— 过期数据不该被这次成功顺手「续命」。
    static func save(_ pools: [String: [DoubanClient.HotItem]]) {
        let slim = pools.filter { !$0.value.isEmpty }
        guard !slim.isEmpty else { return }
        var merged = slim
        if let raw = UserDefaults.standard.data(forKey: key),
           let old = try? JSONDecoder().decode(Payload.self, from: raw),
           Date().timeIntervalSince(old.at) <= ttl {
            for (k, v) in old.pools where merged[k] == nil { merged[k] = v }
        }
        let p = Payload(at: Date(), pools: merged)
        guard let raw = try? JSONEncoder().encode(p) else { return }
        UserDefaults.standard.set(raw, forKey: key)
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }

    static func hhmm(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }
}
