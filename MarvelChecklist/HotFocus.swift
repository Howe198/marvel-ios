import Foundation

/* 【已停用 · 第八批第 4 步 2026-12-03】首页不再有「近期热点 · 每周一换」单片区块，
 * 这一份每周选片的代码与本地键 `native_hot_focus_v1` 一并停用：全仓库已无调用点，
 * 不再读也不再写。老版本写过的值留在本机不动（不清、不迁移、不进存档）。
 * 文件保留是为了不碰工程文件引用；将来要复用这套周口径再从这里取。
 *
 * 以下是第六批第 4 步的原始说明，仅作历史记录：
 *
 * 首页「近期热点」的选片（第六批第 4 步，2026-12-03 wan 拍板后的改法）。
 *
 * 规矩：只放**一部**片，取现有热门池里最热的一部；**按周固定**，周内不换 ——
 * 跨周后第一次进首页才重挑，结果落在本地键 `native_hot_focus_v1`（新键，PR 里已声明；
 * 不动任何既有 storageKey，也不进存档互通格式，与打卡/片单数据无关）。
 *
 * 为什么必须缓存：热门池每次刷新都在变，不钉住的话同一屏过几分钟就换一部，
 * 焦点卡来回跳比「和下方重复」更难受。
 *
 * 周口径用 ISO 8601（周一开始），周一 00:00 之后第一次打开就换新的；格式 "2026-W49"。
 */
struct HotFocusPick: Codable, Equatable {
    let week: String
    let id: String
    let title: String
    let rate: String
    let cover: String
    let coverSmall: String
    let kind: String
    let type: String
}

enum HotFocus {
    static let storageKey = "native_hot_focus_v1"

    /// ISO 8601 周，例如 "2026-W49"。跟设备时区走。
    static func weekKey(_ date: Date = Date(), timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = timeZone
        let year = cal.component(.yearForWeekOfYear, from: date)
        let week = cal.component(.weekOfYear, from: date)
        return String(format: "%04d-W%02d", year, week)
    }

    static func load() -> HotFocusPick? {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(HotFocusPick.self, from: data)
    }

    static func save(_ pick: HotFocusPick) {
        guard let data = try? JSONEncoder().encode(pick) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    /// 周内固定：本周已有缓存就直接用；跨周或没缓存才从池子里挑第一条（= 最热）。
    /// 池子空时既不写缓存也不返回（宁可不显示这一块，也不钉一个空壳）。
    static func pick(from pool: [DoubanClient.HotItem], now: Date = Date()) -> HotFocusPick? {
        let wk = weekKey(now)
        if let cached = load(), cached.week == wk { return cached }
        guard let first = pool.first else { return nil }
        let pick = HotFocusPick(week: wk,
                                id: first.id,
                                title: first.title,
                                rate: first.rate,
                                cover: first.cover,
                                coverSmall: first.coverSmall,
                                kind: first.kind,
                                type: first.type)
        save(pick)
        return pick
    }
}
