import Foundation
import Combine
import UIKit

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
}

final class ProgressStore: ObservableObject {
    static let shared = ProgressStore()

    /// storageKey -> 已勾选的条目 id
    @Published private(set) var done: [String: Set<String>] = [:]

    private let defaultsKey = "native_progress_v1"

    private init() { load() }

    func isDone(_ listKey: String, _ itemId: String) -> Bool {
        done[listKey]?.contains(itemId) ?? false
    }

    func count(_ listKey: String) -> Int {
        done[listKey]?.count ?? 0
    }

    func toggle(_ listKey: String, _ itemId: String) {
        var set = done[listKey] ?? []
        if set.contains(itemId) { set.remove(itemId) } else { set.insert(itemId) }
        done[listKey] = set
        save()
    }

    /// 倒计时天数（漫威主线卡片用）：目标日按**本机日历**算，与小程序同一公式
    /// `Math.ceil((RELEASE - now) / 86400000)`，不过 0。
    static var daysToRelease: Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let target = cal.date(from: DateComponents(year: 2026, month: 12, day: 16)) ?? Date()
        let secs = target.timeIntervalSince(Date())
        return max(0, Int(ceil(secs / 86_400)))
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

    private func load() {
        guard let raw = UserDefaults.standard.data(forKey: defaultsKey) else { return }
        guard let decoded = try? JSONDecoder().decode([String: [String]].self, from: raw) else { return }
        done = decoded.mapValues { Set($0) }
    }

    private func save() {
        let plain = done.mapValues { Array($0) }
        guard let raw = try? JSONEncoder().encode(plain) else { return }
        UserDefaults.standard.set(raw, forKey: defaultsKey)
    }
}

/* 封面读本地文件。501 张图随包发布，不走网络；
 * 用 NSCache 缓存已解码的图，避免长列表来回滚动时反复解码。
 * 封面与专题图标都在 AppData 下（img/ 与 images/），同一个入口。 */
final class PosterCache {
    static let shared = PosterCache()
    private let cache = NSCache<NSString, UIImage>()
    private var missing: Set<String> = []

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
