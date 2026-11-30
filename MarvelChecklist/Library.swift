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
            data = try JSONDecoder().decode(NativeData.self, from: raw)
        } catch {
            loadError = "数据解析失败：\(error.localizedDescription)"
        }
    }

    var lists: [ListDef] { data?.lists ?? [] }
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
 * 用 NSCache 缓存已解码的图，避免长列表来回滚动时反复解码。 */
final class PosterCache {
    static let shared = PosterCache()
    private let cache = NSCache<NSString, UIImage>()
    private var missing: Set<String> = []

    func image(_ name: String) -> UIImage? {
        guard !name.isEmpty else { return nil }
        if let hit = cache.object(forKey: name as NSString) { return hit }
        if missing.contains(name) { return nil }
        let path = Bundle.main.bundlePath + "/AppData/" + name
        guard let img = UIImage(contentsOfFile: path) else {
            missing.insert(name)
            return nil
        }
        cache.setObject(img, forKey: name as NSString)
        return img
    }
}
