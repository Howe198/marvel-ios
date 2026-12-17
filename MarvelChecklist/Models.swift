import Foundation

/* 与 tools/export-data.mjs 的产物一一对应。
 * 字段全部非可选（导出时已归一化成字符串/整型），避免原生端到处解包；
 * 只有 min 允许为空——源数据里本来就有取不到片长的条目。 */
/* 评分文案统一成一位小数（第七批第 3 步）。
 * 起因：豆瓣接口的 rating.value 是 Double，直接 String(describing:) 会把二进制尾数
 * 抖出来（截图「豆瓣 9.1999999999999999」），详情 chip、清单行、热门卡都会中招。
 * 口径：能解析成数字就 %.1f（"9.1999…" → "9.2"、"8" → "8.0"）；
 * 解析不了的原样返回（"—"、"88%"、空串一律不动，不硬编、不补 .0）。
 * Locale 固定 en_US_POSIX，避免小数点在别的地区变成逗号。 */
enum RateText {
    static func one(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let v = Double(t) else { return t }
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), v)
    }
}

struct NativeData: Codable {
    let generatedAt: String
    let source: String
    let release: String
    let listCount: Int
    let itemCount: Int
    let lists: [ListDef]
    /// 专题（2026-12-01 起导出）。为空说明数据是旧版导出的，专题 tab 会提示重新导出。
    let topics: [TopicDef]?
    let topicCount: Int?
    let topicItemCount: Int?
}

/// 一个专题 = 专题目录页的一张卡 + （多子清单时）二级页上的若干入口。
/// 对应小程序 utils/topics.js 的 TOPICS[key]，数据来自 tools/export-data.mjs。
struct TopicDef: Codable, Identifiable {
    let key: String
    let navTitle: String
    /// 二级页顶部那句说明。单子清单的专题为空 —— 那一层根本不会渲染（见 TopicListView）。
    let tip: String
    let icon: String
    let title: String
    let cls: String
    /// 该专题的全部条目 id，**与清单条目是同一批 id**（专题不重复拥有条目）。
    let itemIds: [String]
    let itemCount: Int
    let entries: [TopicEntry]

    var id: String { key }

    /// 单子清单专题不做二级页：目录页点卡片直接进那份清单（小程序 topics.onGo 同一判据）。
    var singleEntry: TopicEntry? { entries.count == 1 ? entries[0] : nil }
}

/// 专题下的一个子清单入口。
struct TopicEntry: Codable, Identifiable {
    let list: String
    let title: String
    let sub: String
    let tone: String
    let icon: String
    /// 插画图标（漫威那两张抠好的 PNG 仍在用），优先于 icon 字符。
    let img: String
    let must: Bool
    let countdown: Bool
    let meta: String
    let storageKey: String
    let count: Int

    var id: String { list }
}

struct Hero: Codable {
    let h1: String
    let sub: String
    let date: String
    let note: String
}

struct TierLabels: Codable {
    let must: String
    let opt: String
}

/// 清单上的一枚徽章（小程序 lists.js 的 badges，规则在 stats.js 的 evalBadges）。
struct BadgeDef: Codable, Identifiable {
    let icon: String
    let name: String
    let kind: String
    let need: Int?

    enum CodingKeys: String, CodingKey {
        case icon = "i"
        case name = "n"
        case kind
        case need
    }
    var id: String { name }
}

struct ListDef: Codable, Identifiable {
    let key: String
    let storageKey: String
    let title: String
    let short: String
    let sub: String
    let tiers: Bool
    let tierLabels: TierLabels
    let flatTitle: String
    let addable: Bool
    let hero: Hero
    /// 底部那句来源说明（清单页脚），「我的」页不显示，留给清单详情
    let foot: String?
    /// 徽章（「我的」页成就墙用；清单详情暂不显示）
    let badges: [BadgeDef]
    let count: Int
    let items: [Item]

    var id: String { key }
}

struct Item: Codable, Identifiable {
    let id: String
    let title: String
    let en: String
    let year: String
    let type: String
    let tier: String
    let tierLabel: String
    let order: Int
    let why: String
    /// 简介。源数据里绝大多数条目没有（小程序那批只有 why），为空时详情页不留空白段。
    let intro: String?
    /// 片尾彩蛋数：nil = 不知道（不显示），0 = 明确无彩蛋。与小程序 stinger 同一口径。
    let stinger: Int?
    let d: String
    let r: String
    let i: String
    let min: Int?
    let seasonsText: String
    let cover: String
    /// 季集结构 [{n, eps}]，逐集进度与「在看」统计要用；电影为空数组
    let seasonList: [[String: Int]]
    /// 豆瓣封面远程地址（只在「我的片单」里用：用户加的片没有本地图）。
    /// 必须放在最后：Item 用的是合成的 memberwise init，参数顺序就是这里的声明顺序，
    /// 而且 native-data.json 里没有这个键，Optional 让 decodeIfPresent 兜住。
    let coverRemote: String?
    /// 主演（豆瓣 rexxar 的 actors[].name，最多 8 个）。
    /// 第八批第 1 步起由导出脚本一次性补全；老数据没有这个键就是 nil，界面不显示。
    /// 用 var（而不是 let + 默认值）：let 带初值会被 Codable 合成跳过，永远解不出来。
    var cast: [String]? = nil
    /// 类型（豆瓣 genres，如「科幻 / 冒险」）。同上，缺了不显示。
    var genres: [String]? = nil

    /// 卡片第二行去掉季集的部分：年份 · 形态 · 片长。
    /// 第五批第 3 步：季集改由 ItemRowView 单独一行显示 —— 挤在同一条里会被
    /// 「2021/2023/2024 · 动画剧集 · 854 分钟」推到行尾，截成「3 季 · 2…」。
    var metaBase: String {
        var parts: [String] = []
        if !year.isEmpty { parts.append(year) }
        if !type.isEmpty { parts.append(type) }
        if let m = min { parts.append("\(m) 分钟") }
        return parts.joined(separator: " · ")
    }

    /// 卡片第二行：年份 · 形态 · 片长/季集。空字段直接跳过，不留「·  ·」。
    var meta: String {
        var parts: [String] = []
        if !metaBase.isEmpty { parts.append(metaBase) }
        if !seasonsText.isEmpty { parts.append(seasonsText) }
        return parts.joined(separator: " · ")
    }

    var douban: String { d.isEmpty ? "—" : d }

    /// 剧集判定与小程序 Resolve.isSeriesType 同一条：type 里含「剧集」。
    /// 不要按 seasons 是否为空判 —— 有的电影也有「季」字段，会把电影算成剧集。
    var isSeries: Bool { type.contains("剧集") }

    /// 片名匹配键：去标点空格、去年份、小写。
    /// 热门条目没有本地 id，只能按片名对应 —— 与小程序 Resolve.normKey 同一套规则。
    var matchKey: String { MatchKey.norm(title) }
}

/* 季/集口径：与小程序 utils/resolve.js 的 epKey / normSeasons / epTotal / epStats
 * 同一套（键是「季-集」，如 "2-7"）。这里只做归一化与统计，不碰任何存储。
 * 逐集状态在 ProgressStore.eps[listKey][itemId][epKey] = 完成时间戳(ms)。 */
enum SeasonMath {
    static func norm(_ raw: [[String: Int]]) -> [(n: Int, eps: Int)] {
        let out: [(n: Int, eps: Int)] = raw.enumerated().compactMap { idx, s in
            let n = s["n"] ?? (idx + 1)
            let eps = s["eps"] ?? 0
            guard n >= 1, eps >= 0 else { return nil }
            return (n: n, eps: eps)
        }
        return out.sorted { $0.n < $1.n }
    }

    /// H-k：饱和加法。坏数据里的 eps 再大也不会把 Int 加溢出崩掉。
    static func total(_ raw: [[String: Int]]) -> Int {
        var sum = 0
        for s in norm(raw) {
            let (next, overflow) = sum.addingReportingOverflow(max(0, s.eps))
            if overflow { return Int.max / 2 }
            sum = next
        }
        return sum
    }

    static func seasonEps(_ raw: [[String: Int]], _ season: Int) -> Int {
        norm(raw).first { $0.n == season }?.eps ?? 0
    }

    static func epKey(_ season: Int, _ ep: Int) -> String { "\(season)-\(ep)" }

    /// 「1 季 · 9 集」/「3 季 · 26 集」，与小程序 seasonsText 同一口径。
    static func label(_ raw: [[String: Int]]) -> String {
        let ss = norm(raw)
        guard !ss.isEmpty else { return "" }
        let count = total(raw)
        return ss.count == 1 ? "1 季 · \(count) 集" : "\(ss.count) 季 · \(count) 集"
    }

    /// H-k：按 map 的键计数，不逐集循环。坏 seasons 写 9999 集也不会卡住主线程。
    static func stats(_ raw: [[String: Int]], _ map: [String: Int]) -> (total: Int, bySeason: [Int: Int]) {
        let seasons = norm(raw)
        var bySeason: [Int: Int] = [:]
        var epsBySeason: [Int: Int] = [:]
        for s in seasons {
            bySeason[s.n] = 0
            epsBySeason[s.n] = s.eps
        }
        var total = 0
        for (key, _) in map {
            let parts = key.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let s = Int(parts[0]), let e = Int(parts[1]),
                  let limit = epsBySeason[s], e >= 1, e <= limit else { continue }
            bySeason[s, default: 0] += 1
            total += 1
        }
        return (total, bySeason)
    }
}

enum MatchKey {
    static func norm(_ raw: String) -> String {
        // 去标点空格、去年份、小写。全角空格（U+3000）也算空白：片名里偶尔混进来。
        var t = raw.replacingOccurrences(of: "\u{3000}", with: " ")
        let junk = CharacterSet(charactersIn: " -_—–~～·・:：;；,，.。!！?？'\"“”‘’`()（）[]【】〈〉《》<>「」『』|/\\+*#@&")
        t = t.components(separatedBy: junk).joined()
        if let re = try? NSRegularExpression(pattern: "[（(]\\d{4}[)）]|\\d{4}年") {
            t = re.stringByReplacingMatches(in: t, range: NSRange(location: 0, length: t.utf16.count), withTemplate: "")
        }
        return t.lowercased().trimmingCharacters(in: .whitespaces)
    }
}
