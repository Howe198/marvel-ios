import Foundation
import Combine

/* 第七批第 7 步：片单剧集「有新集」提示。
 *
 * wan 2026-12-02 20:59 批准的点子 2。口径（与红线）：
 *   · **只在打开 App 时检查**：`RootView` 的 .task 里跑一次；每次启动最多跑一次，
 *     且距上次检查不足 6 小时就直接用上次结果（不做后台轮询、不做推送）。
 *   · **只比集数**：拿片单里「剧集」的片名去点播源搜，取同名条目的「最新集数」
 *     （线路集数与 vod_remarks 里的数字取大）；比上次记录多，才挂提示。
 *   · **第一次见只记基线**：刚加入片单的剧集不会立刻亮「更新」——否则每部片第一次都算「新集」。
 *   · **源查不到就静默跳过**：没有源、请求失败、名字对不上、集数只有 1，全都不挂红点，
 *     宁可漏报也不挂错（这条写进了 PR）。
 *   · **只存本机**：新键 `native_update_seen_v1`（已知最新集数）、`native_update_pending_v1`
 *     （待提示的条目）、`native_update_check_v1`（上次检查时间）；不进存档格式。
 */
struct UpdateHit: Codable, Identifiable {
    var entryId: String
    var latest: Int          // 源上最新的集数
    var remarks: String      // 源给的 vod_remarks 原文，空串就是没写
    var at: Date
    var id: String { entryId }
}

final class UpdateAlertStore: ObservableObject {
    static let shared = UpdateAlertStore()

    static let seenKey = "native_update_seen_v1"
    static let pendingKey = "native_update_pending_v1"
    static let checkKey = "native_update_check_v1"
    /// 两次检查的最小间隔：6 小时。打开 App 才检查，但不至于每次冷启动都打一圈源站。
    static let cooldown: TimeInterval = 6 * 3600
    /// 每次最多检查 12 部，避免片单很长时打开 App 就卡在联网上。
    static let maxPerRun = 12

    @Published private(set) var pending: [String: UpdateHit] = [:]

    private var ranThisLaunch = false

    private init() { load() }

    func hit(for entryId: String) -> UpdateHit? { pending[entryId] }

    /// 打开 App 时调一次。异步、串行、失败静默。
    func check(entries: [WatchlistStore.Entry], sources: [VodSource]) async {
        if ranThisLaunch { return }
        ranThisLaunch = true
        guard !sources.isEmpty else { return }
        if let t = UserDefaults.standard.object(forKey: Self.checkKey) as? Date,
           Date().timeIntervalSince(t) < Self.cooldown {
            return
        }
        let series = Array(entries.filter { $0.isSeries && !$0.title.isEmpty }.prefix(Self.maxPerRun))
        guard !series.isEmpty else { return }

        /* M11：启动检查是后台附加任务，不能因为 JS 源排队把启动拖住。
         * JS 源最多带 4 个，整体再给 45 秒预算；超出就停，下次启动再来。 */
        let cappedSources = sources.filter { $0.kind == .maccms }
            + Array(sources.filter { $0.kind == .js }.prefix(4))
        let deadline = Date().addingTimeInterval(45)

        var seen = seenMap()
        var next = pending
        var seenChanged = false
        var nextChanged = false

        for e in series {
            if Task.isCancelled || Date() >= deadline { break }
            let results = await VodClient.shared.searchAll(sources: cappedSources, title: e.title)
            let key = MatchKey.norm(e.title)
            var latest = 0
            var remarks = ""
            for r in results {
                for it in r.items where MatchKey.norm(it.name) == key {
                    if it.latestEpisode > latest {
                        latest = it.latestEpisode
                        remarks = it.remarks
                    }
                }
            }
            // 没查到 / 只解析出 1 集：静默跳过，不挂错提醒
            guard latest >= 2 else { continue }
            if let old = seen[e.id] {
                if latest > old {
                    next[e.id] = UpdateHit(entryId: e.id, latest: latest, remarks: remarks, at: Date())
                    nextChanged = true
                }
            } else {
                // 第一次见：只记基线，不亮
                seen[e.id] = latest
                seenChanged = true
            }
        }

        UserDefaults.standard.set(Date(), forKey: Self.checkKey)
        if seenChanged { saveSeen(seen) }
        if nextChanged {
            savePending(next)
            await MainActor.run { self.pending = next }
        }
    }

    /// 用户点掉「更新到第 X 集」= 知道了：把这次的最新集数记成已读，红点消失。
    /// 没做「看完才消」的推断 —— 源上的集数和本地看到的集数未必对得上，不猜。
    func acknowledge(_ entryId: String) {
        guard let h = pending[entryId] else { return }
        var seen = seenMap()
        seen[entryId] = h.latest
        var next = pending
        next.removeValue(forKey: entryId)
        saveSeen(seen)
        savePending(next)
        pending = next
    }

    // MARK: - 本机存储

    private func seenMap() -> [String: Int] {
        /* dictionary(forKey:) 回来的是 [String: Any]（值是 NSNumber），
         * 逐项转一次比整体 as? 稳 —— 少一次桥接的意外。 */
        let raw = UserDefaults.standard.dictionary(forKey: Self.seenKey) ?? [:]
        var out: [String: Int] = [:]
        for (k, v) in raw {
            if let n = v as? Int { out[k] = n }
        }
        return out
    }

    private func saveSeen(_ map: [String: Int]) {
        UserDefaults.standard.set(map, forKey: Self.seenKey)
    }

    private func savePending(_ map: [String: UpdateHit]) {
        guard let data = try? JSONEncoder().encode(map) else { return }
        UserDefaults.standard.set(data, forKey: Self.pendingKey)
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.pendingKey),
              let map = try? JSONDecoder().decode([String: UpdateHit].self, from: data) else { return }
        pending = map
    }
}