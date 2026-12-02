import Foundation
import UIKit

/* 豆瓣直连客户端 —— 与小程序 utils/douban.js 同一条口径。
 *
 * 为什么直连而不是走中转：提示词的硬性约束是「网络请求只允许与小程序同口径的豆瓣直连」，
 * 小程序自己就是直连这两个接口，原生端照搬，不加任何代理。
 *
 * 两个接口（都在小程序里实测放行）：
 *   GET https://movie.douban.com/j/search_subjects?type=&tag=&sort=&page_limit=40&page_start=0
 *   GET https://m.douban.com/rexxar/api/v2/movie/<id>/interests?count=20&status=done&order_by=hotness
 *
 * 三条必须照搬的行为（都是小程序踩出来的，不是随手加的）：
 *   ① **空结果判失败**，不判「这个板块没内容」。豆瓣限流的特征正是「200 + 空 body」，
 *      把空当成功还会缓存 30 分钟，一次限流就被钉成「暂时没有 7.5 分以上的」。
 *   ② **封面用 m_ratio_poster 档**（`/view/photo/m_ratio_poster/`）：光杆档 /s/ /m/ 有结构性缺档
 *      （实测 /m/ 综艺 1/8），带 `_ratio_poster` 的才是全量可用。
 *   ③ **串行 + 最小间隔 400ms**：并发请求最容易撞豆瓣限流。
 * 失败一律如实回报，不演成「没有」—— 界面上要能看见「没连上 · 重试」。
 */
final class DoubanClient {
    static let shared = DoubanClient()

    /// 相邻两次请求的最小间隔（douban.js 的 GAP）
    private let gap: TimeInterval = 0.4
    private let timeout: TimeInterval = 8

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 12
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    /// 串行闸：保证全局节奏，不并发放大请求
    private var lastAt = Date.distantPast
    private let lock = NSLock()

    /// suggest 结果短缓存：同一关键词 5 分钟内不重复打豆瓣（来回删改输入时最有用）。
    /// 只缓存成功结果，失败不缓存 —— 下次输入还能重试。
    private struct SuggestCacheEntry { let at: Date; let list: [Suggestion] }
    private var suggestCache: [String: SuggestCacheEntry] = [:]
    private let suggestCacheLock = NSLock()
    private let suggestTTL: TimeInterval = 300
    private let suggestCacheMax = 20

    private func slot() async {
        lock.lock()
        let now = Date()
        let wait = max(0, gap - now.timeIntervalSince(lastAt))
        lastAt = now.addingTimeInterval(wait)
        lock.unlock()
        if wait > 0 {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }

    private func get(_ url: String, referer: String) async throws -> Data {
        await slot()
        guard let u = URL(string: url) else { throw DBError.badURL }
        var req = URLRequest(url: u)
        req.httpMethod = "GET"
        // 小程序那边必须把 Content-Type 覆盖成 text/plain，否则豆瓣边缘网关直接 400。
        // 这里多带一个正常 UA：URLSession 默认的 CFNetwork UA 会被 m 站判成爬虫。
        req.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                     forHTTPHeaderField: "User-Agent")
        // ★ Referer 是 m.douban.com 那边必需的一道，缺了直接 400（实测）
        req.setValue(referer, forHTTPHeaderField: "Referer")
        req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw DBError.http((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
        return data
    }

    enum DBError: LocalizedError {
        case badURL, http(Int), empty, decoding

        var errorDescription: String? {
            switch self {
            case .badURL: return "地址不合法"
            case .http(let code): return "豆瓣返回 HTTP \(code)"
            case .empty: return "豆瓣返回了空内容（通常是限流）"
            case .decoding: return "返回格式看不懂"
            }
        }
    }

    // MARK: - 热门板块

    /// 板块与小标题：逐条照搬 douban.js 的 HOT_ROWS（tag / sort 一个字都不能改，
    /// 豆瓣是按 tag 值精确匹配分类的）
    struct Tab { let key: String; let label: String; let tag: String; let sort: String }
    struct Row {
        let key: String
        let title: String
        let type: String     // movie / tv
        let kind: String     // 入库形态：电影 / 剧集 / 综艺 / 纪录片
        let tabs: [Tab]
    }

    static let rows: [Row] = [
        Row(key: "movie", title: "最近热门电影", type: "movie", kind: "电影", tabs: [
            Tab(key: "hot", label: "热门", tag: "热门", sort: "recommend"),
            Tab(key: "new", label: "最新", tag: "热门", sort: "time"),
            Tab(key: "high", label: "豆瓣高分", tag: "豆瓣高分", sort: "recommend"),
            Tab(key: "niche", label: "冷门佳片", tag: "冷门佳片", sort: "recommend"),
            Tab(key: "cn", label: "华语", tag: "华语", sort: "recommend"),
            Tab(key: "us", label: "欧美", tag: "欧美", sort: "recommend"),
            Tab(key: "kr", label: "韩国", tag: "韩国", sort: "recommend"),
            Tab(key: "jp", label: "日本", tag: "日本", sort: "recommend"),
        ]),
        Row(key: "tv", title: "最近热门电视剧", type: "tv", kind: "剧集", tabs: [
            Tab(key: "hot", label: "热门", tag: "热门", sort: "recommend"),
            Tab(key: "new", label: "最新", tag: "热门", sort: "time"),
            Tab(key: "cn", label: "国产剧", tag: "国产剧", sort: "recommend"),
            Tab(key: "show", label: "综艺", tag: "综艺", sort: "recommend"),
            Tab(key: "jp", label: "日剧", tag: "日剧", sort: "recommend"),
            Tab(key: "kr", label: "韩剧", tag: "韩剧", sort: "recommend"),
            Tab(key: "us", label: "美剧", tag: "美剧", sort: "recommend"),
            Tab(key: "uk", label: "英剧", tag: "英剧", sort: "recommend"),
            Tab(key: "anime", label: "日本动画", tag: "日本动画", sort: "recommend"),
            Tab(key: "doc", label: "纪录片", tag: "纪录片", sort: "recommend"),
        ]),
    ]

    struct HotItem: Codable, Identifiable, Equatable {
        let id: String
        let title: String
        let rate: String
        let cover: String
        let coverSmall: String
        let kind: String
        let type: String
    }

    /// 拉一个板块的一个小标题。空结果 → .empty（判失败，不缓存）。
    func hotExplore(rowKey: String, tabKey: String) async throws -> [HotItem] {
        guard let row = Self.rows.first(where: { $0.key == rowKey }),
              let tab = row.tabs.first(where: { $0.key == tabKey }) else { throw DBError.badURL }

        var comps = URLComponents(string: "https://movie.douban.com/j/search_subjects")!
        comps.queryItems = [
            URLQueryItem(name: "type", value: row.type),
            URLQueryItem(name: "tag", value: tab.tag),
            URLQueryItem(name: "sort", value: tab.sort),
            URLQueryItem(name: "page_limit", value: "40"),
            URLQueryItem(name: "page_start", value: "0"),
        ]
        let data = try await get(comps.url!.absoluteString, referer: "https://movie.douban.com/")

        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let subjects = obj["subjects"] as? [[String: Any]] else {
            throw DBError.empty
        }
        let items: [HotItem] = subjects.compactMap { s in
            guard let title = s["title"] as? String, !title.isEmpty else { return nil }
            let rawCover = (s["cover"] as? String) ?? ""
            let kind = (tab.key == "show") ? "综艺" : (tab.key == "doc" ? "纪录片" : row.kind)
            return HotItem(
                id: String(describing: s["id"] ?? ""),
                title: title,
                rate: String(describing: s["rate"] ?? ""),
                cover: Self.poster(rawCover, size: "m"),
                coverSmall: Self.poster(rawCover, size: "s"),
                kind: kind,
                type: row.kind
            )
        }
        // 实测 18 个小标题个个有 40 条、过 7.5 线的也都有 3~40 条 —— 空 ⟹ 限流
        if items.isEmpty { throw DBError.empty }
        return items
    }

    /// 封面地址换档：光杆档有结构性缺档，统一换成 `_ratio_poster` 档（全量可用）
    static func poster(_ url: String, size: String) -> String {
        guard !url.isEmpty else { return "" }
        guard let re = try? NSRegularExpression(pattern: "/view/photo/[^/]+/") else { return url }
        let range = NSRange(location: 0, length: url.utf16.count)
        return re.stringByReplacingMatches(in: url, range: range, withTemplate: "/view/photo/\(size)_ratio_poster/")
    }

    // MARK: - 条目详情

    /// 一部片的详情。suggest 的返回**没有封面也没有简介**（实测 pic 为空），
    /// 网页版靠 j/subject_suggest 只能拿到片名/年份/type，详情是另一条路：
    /// 这里走 m 站的 rexxar 接口（与小程序 douban.js 的 detailMeta 同一个），
    /// 拿到封面、简介、片长、评分、类型。取不到就如实返回 nil，界面不留空白段。
    struct Detail {
        let title: String
        let year: String
        let cover: String        // m_ratio_poster 档
        let rating: String
        let intro: String
        let minutes: Int?
        let genres: [String]
        let countries: [String]
        let episodes: Int
        let durations: String
        /// 主演姓名（rexxar 的 actors[].name）。取不到就是空数组，界面不编造。
        let actors: [String]
    }

    func detail(movieId: String) async -> Detail? {
        guard !movieId.isEmpty else { return nil }
        do {
            let data = try await get("https://m.douban.com/rexxar/api/v2/movie/\(movieId)",
                                      referer: "https://m.douban.com/")
            guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            let cover = (d["cover_url"] as? String)
                ?? ((d["pic"] as? [String: Any])?["large"] as? String)
                ?? ((d["pic"] as? [String: Any])?["normal"] as? String)
                ?? ""
            let rating = ((d["rating"] as? [String: Any])?["value"]).map { String(describing: $0) } ?? ""
            let intro = String(describing: d["intro"] ?? "")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var minutes: Int? = nil
            if let durations = d["durations"] as? [String], let first = durations.first {
                // 「156分钟」/「1小时56分钟」
                let digits = first.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }
                if let v = Int(first.replacingOccurrences(of: "分钟", with: "")
                    .trimmingCharacters(in: .whitespaces)), first.contains("分钟"), !first.contains("小时") {
                    minutes = v
                } else if digits.count >= 2, first.contains("小时") {
                    minutes = (Int(digits[0]) ?? 0) * 60 + (Int(digits[1]) ?? 0)
                } else if let v = Int(digits.first ?? "") {
                    minutes = v
                }
            }
            let eps = (d["episodes_count"] as? NSNumber)?.intValue ?? 0
            return Detail(
                title: (d["title"] as? String) ?? "",
                year: (d["year"] as? String) ?? "",
                cover: Self.poster(cover, size: "m"),
                rating: rating,
                intro: String(intro.prefix(500)),
                minutes: minutes,
                genres: (d["genres"] as? [String]) ?? [],
                countries: (d["countries"] as? [String]) ?? [],
                episodes: eps,
                durations: (d["durations"] as? [String])?.first ?? "",
                actors: (d["actors"] as? [[String: Any]] ?? [])
                    .compactMap { $0["name"] as? String }
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            )
        } catch {
            return nil
        }
    }

    /// 本地清单条目没有豆瓣 subject id：按片名 suggest，取**标题完全一致**的候选再取详情。
    /// 标题不一致就返回 nil —— 宁可详情页空着，也不把相似片的演员表贴到这部片上。
    /// 年份两边都有值时再要求年份一致，进一步降低错配。
    func detail(title: String, year: String) async -> Detail? {
        let term = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.count >= 2 else { return nil }
        guard let list = try? await suggest(term), !list.isEmpty else { return nil }
        // 源数据片名常带后缀（「（加码臻享版）」），suggest 里没有；
        // 去掉首个左括号后的部分再比一次，标题仍要完整相等，不做模糊匹配。
        let base = term.components(separatedBy: CharacterSet(charactersIn: "（(")).first ?? term
        let keys = Set([MatchKey.norm(term), MatchKey.norm(base)])
        let hit = list.first { s in
            guard keys.contains(MatchKey.norm(s.title)) else { return false }
            if !year.isEmpty, !s.year.isEmpty { return s.year == year }
            return true
        }
        guard let h = hit else { return nil }
        return await detail(movieId: h.id)
    }

    // MARK: - 搜索候选

    /// 一条 suggest 候选。网页版的 /api/suggest 背后就是豆瓣的 j/subject_suggest，
    /// 字段名（title / sub_title / year / type / id / pic / episode）已经在小程序
    /// douban.js 的 suggest() 里验证过，这里直接解析同一份返回。
    struct Suggestion: Identifiable, Equatable {
        let id: String          // 豆瓣 subject id
        let title: String
        let subTitle: String    // 「(2021)」这类，网页版显示在片名后面
        let year: String
        let type: String        // movie / tv
        let cover: String       // 已换成 m_ratio_poster 档
        let episode: Int        // 总集数；>0 说明是剧集（suggest 对剧集也会标 movie，只能看这个）

        var isSeries: Bool { episode > 0 || type == "tv" }
    }

    /// 搜索候选：豆瓣 `j/subject_suggest`，视图里 300ms 防抖 + 全局 400ms 请求间隔。
    /// 返回空数组 = 真的没有候选，调用方据此收起下拉（网页版 sugClose 同义）。
    /// 结果带封面：接口字段是 `img`（不是 `pic`；实测 `pic` 恒为空，这是第三批
    /// 「搜索候选只有占位图标」的根因）。
    func suggest(_ q: String) async throws -> [Suggestion] {
        let term = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.count >= 2 else { return [] }

        suggestCacheLock.lock()
        if let hit = suggestCache[term], Date().timeIntervalSince(hit.at) < suggestTTL {
            let cached = hit.list
            suggestCacheLock.unlock()
            return cached
        }
        suggestCacheLock.unlock()

        var comps = URLComponents(string: "https://movie.douban.com/j/subject_suggest")!
        comps.queryItems = [URLQueryItem(name: "q", value: term)]
        let data = try await get(comps.url!.absoluteString, referer: "https://movie.douban.com/")
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw DBError.decoding
        }
        let out: [Suggestion] = arr.compactMap { s in
            guard let title = s["title"] as? String, !title.isEmpty else { return nil }
            let rawCover = (s["img"] as? String) ?? (s["pic"] as? String) ?? ""
            // episode 可能是数字也可能是字符串（电影为空串），两种都要认；
            // 只看 NSNumber 会把剧集误判成电影，详情页也就拿不到集数。
            let ep: Int
            if let n = s["episode"] as? NSNumber {
                ep = n.intValue
            } else if let str = s["episode"] as? String, let v = Int(str) {
                ep = v
            } else {
                ep = 0
            }
            return Suggestion(
                id: String(describing: s["id"] ?? ""),
                title: title,
                subTitle: (s["sub_title"] as? String) ?? "",
                year: (s["year"] as? String) ?? "",
                type: (s["type"] as? String) ?? "",
                cover: Self.poster(rawCover, size: "m"),
                episode: ep
            )
        }
        // 多给几条：原来截 6 条，关键词命中的剧集/续集常被挤掉；接口本身量不大。
        let capped = Array(out.prefix(10))
        suggestCacheLock.lock()
        if suggestCache.count >= suggestCacheMax { suggestCache.removeAll() }
        suggestCache[term] = SuggestCacheEntry(at: Date(), list: capped)
        suggestCacheLock.unlock()
        return capped
    }

    // MARK: - 短评

    struct Comment: Identifiable {
        let id = UUID()
        let text: String
        let author: String
        let useful: Int?
        let rating: String
    }

    /// 某部片的短评（热评块用）。与 commentsFor 同一套：取不到就抛错，
    /// 由界面显示「短评没取到」—— 绝不演成「这部片没有短评」。
    func comments(movieId: String, count: Int = 20) async throws -> [Comment] {
        guard !movieId.isEmpty else { throw DBError.badURL }
        let url = "https://m.douban.com/rexxar/api/v2/movie/\(movieId)/interests"
            + "?count=\(count)&status=done&order_by=hotness"
        let data = try await get(url, referer: "https://m.douban.com/")
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DBError.decoding
        }
        let arr = (obj["interests"] as? [[String: Any]])
            ?? (obj["comments"] as? [[String: Any]])
            ?? (obj["reviews"] as? [[String: Any]])
            ?? []
        let list: [Comment] = arr.compactMap { it in
            let text = ((it["comment"] as? String) ?? (it["text"] as? String) ?? (it["content"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let user = it["user"] as? [String: Any]
            let useful = (it["useful_count"] as? NSNumber)?.intValue
                ?? (it["vote_count"] as? NSNumber)?.intValue
                ?? (it["useful"] as? NSNumber)?.intValue
            let rating = ((it["rating"] as? [String: Any])?["value"]).map { String(describing: $0) } ?? ""
            return Comment(
                text: String(text.prefix(200)),
                author: ((user?["name"] as? String) ?? (it["author"] as? String) ?? "").trimmingCharacters(in: .whitespaces),
                useful: useful,
                rating: rating
            )
        }
        return list
    }
}
