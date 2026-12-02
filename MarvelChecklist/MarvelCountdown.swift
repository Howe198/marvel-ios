import Foundation

/* 首页倒计时（第六批第 4 步）。
 *
 * 只有一个目标、一个日期，且必须与网页版同源：
 *   小程序 utils/lists.js：const RELEASE = new Date(2026, 11, 16, 0, 0, 0).getTime();
 *   即《复仇者联盟 5：毁灭之日》2026-12-16 00:00（本地时区）。
 *   tools/check-countdown.mjs --mp <小程序目录> 会拿本文件的年月日去比对那个 RELEASE，
 *   两边不一致就报错 —— 免得 App 和网页各写各的。
 *
 * 「上映过后自动指向下一部或隐藏」：这里选**隐藏**。小程序里只有这一部带明确上映日，
 * 下一部没有可核实的定档日期；编一个日期比不显示更糟。规则写在 PR 里。
 *
 * 另记一笔：小程序 pages/home/home.js 那份倒计时抄的是 2026-12-18
 * （`new Date(2026, 11, 18)`），与 utils/lists.js 的 RELEASE（12-16）不一致。
 * 以 RELEASE 为准（列表页 / 专题页都用它），App 不复制那处抄错的日期。
 */
enum MarvelCountdown {
    static let title = "复仇者联盟 5：毁灭之日"
    static let releaseText = "2026-12-16 上映"

    /// 定档时刻。DateComponents + 当前日历，跟着设备时区走（与小程序 new Date(y, m, d) 同口径）。
    static func releaseDate(calendar: Calendar = .current) -> Date? {
        var c = DateComponents()
        c.year = 2026
        c.month = 12
        c.day = 16
        c.hour = 0
        c.minute = 0
        c.second = 0
        return calendar.date(from: c)
    }

    /// 剩余时间：天 / 时 / 分 / 秒。已到点或已过 → nil，调用方整块隐藏（不显示 0，也不显示负数）。
    static func remaining(now: Date = Date()) -> (days: Int, hours: Int, minutes: Int, seconds: Int)? {
        guard let target = releaseDate(), target > now else { return nil }
        let total = Int(target.timeIntervalSince(now).rounded(.down))
        guard total > 0 else { return nil }
        return (total / 86400, (total % 86400) / 3600, (total % 3600) / 60, total % 60)
    }
}
