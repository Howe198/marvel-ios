import Foundation
import CoreFoundation

/* TVBox 配置导入（下一波任务 1）。
 *
 * 只做「配置文本 → 可导入条目」的纯解析，不碰网络与存储，边界用假域名钉住
 * （tools/check-tvbox.mjs 是同一套规则的镜像）。
 *
 * 口径（2026-12-18 修订）：
 *   · type=1 且 api 是 MacCMS 形态 → 普通点播源，走既有导入管线（http 明文也放行）；
 *   · type=1 但 api 是配置 / 规则 / 页面链接（github、raw、.json）→ 跳过并计数；
 *   · type=3 且 ext 指向 .js 规则 → JS 源；api 只是引擎地址，仅记录不执行；
 *   · type=3 的规则文件必须是 HTTPS；http 规则跳过并计数（远程代码不走明文）；
 *   · type=3 但 ext/api 都不是 .js → 跳过并单独计数；
 *   · api 以 csp_ 开头或带 jar → JAR 站点，跳过并计数；
 *   · lives / parses → 跳过并计数；
 *   · 其余 type / Python 规则 → 跳过并计数。
 *
 * 红线：不内置任何源地址或配置链接；本文件只解析用户自己贴进来的文本。
 */
enum VodTVBox {
    // Shared catalog subscriptions are data, never a MacCMS endpoint or executable rule.
    struct SharedSubscription: Identifiable, Equatable {
        let name: String
        let url: URL
        var id: String { url.absoluteString }
    }

    struct SharedIndex: Equatable {
        let subscriptions: [SharedSubscription]
        let rejected: Int
    }

    struct SharedPreview: Equatable {
        let entries: [VodImport.Entry]
        let skipped: Int
    }

    // Only public DNS-style HTTPS URLs without credentials, fragments, queries or
    // unusual ports. Reject IP literals and non-ASCII labels, including private names.
    // The explicit import is on-device, but this still limits surprising destinations.
    private static func sharedHTTPS(_ raw: String) -> URL? {
        guard raw.count <= 2048,
              raw == raw.trimmingCharacters(in: .whitespacesAndNewlines),
              let parts = URLComponents(string: raw),
              parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil,
              parts.fragment == nil, parts.query == nil,
              parts.port == nil || parts.port == 443,
              let host = parts.host?.lowercased(),
              host.range(of: #"^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?$"#,
                         options: .regularExpression) != nil,
              let url = parts.url,
              VodNetGuard.rejection(for: url, requireHTTPS: true, blockPrivateHosts: true) == nil
        else { return nil }
        return url
    }

    static func isSafeSharedAPI(_ raw: String) -> Bool {
        guard let url = sharedHTTPS(raw) else { return false }
        return isMacCMS(url.path) && !isLinkLike(raw)
    }

    // sources/items remain independent. Empty direct sources never prevents showing
    // valid subscriptions, and the absence of the new field is backwards compatible.
    static func sharedIndex(_ data: Data) -> SharedIndex? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let schema = root["schema"] as? NSNumber,
              CFGetTypeID(schema) != CFBooleanGetTypeID(), schema.doubleValue == 1,
              root["kind"] as? String == "official_web_catalog",
              let sources = root["sources"] as? [Any], sources.count <= 40,
              root["items"] is [Any] else { return nil }
        guard let raw = root["tvbox_subscriptions"] else {
            return SharedIndex(subscriptions: [], rejected: 0)
        }
        guard let rows = raw as? [Any], rows.count <= 10 else { return nil }
        var subscriptions: [SharedSubscription] = []
        var rejected = 0
        var seen = Set<String>()
        for row in rows {
            guard let obj = row as? [String: Any], obj["type"] as? String == "tvbox_config",
                  let name = obj["name"] as? String,
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  name.count <= 100, let rawURL = obj["url"] as? String,
                  let url = sharedHTTPS(rawURL),
                  url.path.lowercased().hasSuffix(".json"),
                  seen.insert(VodImport.normalize(url.absoluteString)).inserted else {
                rejected += 1
                continue
            }
            subscriptions.append(SharedSubscription(name: name, url: url))
        }
        return SharedIndex(subscriptions: subscriptions, rejected: rejected)
    }

    // Only direct, plain-data type=1 rows reach the existing pure parser.
    // No nested warehouse links, csp/JAR, JS, DRPY, live or parse entries are followed.
    // Zero compatible entries is a valid preview, not an instruction to clear anything.
    static func previewSharedConfiguration(_ data: Data) -> SharedPreview? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sites = root["sites"] as? [Any], sites.count <= 500 else { return nil }
        var acceptedRows: [[String: Any]] = []
        for item in sites {
            guard let site = item as? [String: Any],
                  let type = site["type"],
                  (type as? String == "1" || ((type as? NSNumber).map { CFGetTypeID($0) != CFBooleanGetTypeID() && $0.doubleValue == 1 } == true)),
                  let api = site["api"] as? String, isSafeSharedAPI(api),
                  let name = site["name"] as? String, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  name.count <= 100,
                  site["ext"] == nil || (site["ext"] as? String) == "",
                  site["jar"] == nil || (site["jar"] as? String) == "" else { continue }
            acceptedRows.append(["type": 1, "api": api, "name": name])
        }
        guard let safeData = try? JSONSerialization.data(withJSONObject: ["sites": acceptedRows]),
              let text = String(data: safeData, encoding: .utf8) else { return nil }
        let entries = parse(text).maccms
        let skipped = sites.count - entries.count
            + ((root["lives"] as? [Any])?.count ?? 0)
            + ((root["parses"] as? [Any])?.count ?? 0)
        return SharedPreview(entries: entries, skipped: skipped)
    }

    /// 一条可导入的 JS 规则源。engine 为 api 记录的 drpy 引擎地址（可能为 nil），只展示不执行。
    struct JSEntry: Equatable {
        let name: String
        let rule: String
        let engine: String?
    }

    struct Outcome: Equatable {
        var maccms: [VodImport.Entry] = []
        var js: [JSEntry] = []
        /// api 以 csp_ 开头或带 jar 的站点
        var skippedJar = 0
        /// 配置 lives 数组条数
        var skippedLive = 0
        /// 配置 parses 数组条数
        var skippedParse = 0
        /// 其他 type / Python 规则 / 非 MacCMS 的 type=1
        var skippedOther = 0
        /// 与已保存的源重复（旧行为）现在不在解析阶段判断：命中的已有源由调用方
        /// upsertMacCMS / upsertJS 更新渠道并移到 TVBox 列表。这里只对同一份配置内部去重。
        /// type=1 但 api 是配置 / 规则 / 页面链接（github、raw、.json 等），不是 MacCMS 接口
        var skippedLink = 0
        /// type=3 但规则文件是明文 http（规则下载只允许 HTTPS）
        var skippedInsecureRule = 0
        /// type=3 但 ext / api 都不是 .js 规则（.py、未知脚本等）
        var skippedNonJS = 0
        /// 与已存源或配置内部重复
        var skippedDuplicate = 0
        /// 相对路径但没拿到配置链接，无法还原绝对地址
        var skippedRelative = 0
        var error: String?
        /// 配置本身缺少的类别（如实记录，不伪造覆盖）
        var gaps: [String] = []
    }

    /// MacCMS 的既有兼容形态：api.php/provide/vod、apijson.php、/api/maccms 等。
    /// 只认这些标记，避免把任意网页地址当接口导进来。
    static func isMacCMS(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return false }
        return s.contains("api.php")
            || s.contains("apijson.php")
            || s.contains("/api/maccms")
            || s.contains("provide/vod")
            || s.contains("/api/provide/")
    }

    /// 规则地址是否以 .js 结尾（忽略 query / fragment）。
    static func isJSEndpoint(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        let path = t.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0]
            .split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
        return path.lowercased().hasSuffix(".js")
    }

    /// 修复三（2026-12-18）：配置 / 规则 / 页面链接不是 MacCMS 接口。
    /// github、raw.githubusercontent、gist、jsdelivr 这类地址，以及 .json / .js 资源，
    /// 一律不进 MacCMS 源；否则搜片时会把配置文件当接口解析，报「返回格式不对」。
    static func isLinkLike(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let u = URL(string: t), let host = u.host?.lowercased() else { return false }
        let hosts: Set<String> = [
            "github.com", "raw.githubusercontent.com", "gist.github.com",
            "gist.githubusercontent.com", "gitlab.com", "gitee.com",
            "jsdelivr.net", "fastly.jsdelivr.net",
        ]
        if hosts.contains(host) || hosts.contains(where: { host.hasSuffix("." + $0) }) {
            return true
        }
        let path = u.path.lowercased()
        return path.hasSuffix(".json") || path.hasSuffix(".js")
    }

    /// 把配置里的相对地址还原成绝对地址。没有配置链接时返回 nil（由调用方计数）。
    /// 规则路径可能含中文（如 ./js/豆瓣.js）；URL(string:) 不接受时用百分号编码兜底。
    static func resolve(_ raw: String, base: URL?) -> URL? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let encoded = t.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? t

        for candidate in [t, encoded] {
            if let u = URL(string: candidate), let scheme = u.scheme?.lowercased(),
               scheme == "http" || scheme == "https", u.host?.isEmpty == false {
                return u
            }
        }
        guard let base else { return nil }
        for candidate in [t, encoded] {
            guard let u = URL(string: candidate, relativeTo: base)?.absoluteURL,
                  let scheme = u.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  u.host?.isEmpty == false else { continue }
            return u
        }
        return nil
    }

    /// - parameters:
    ///   - configBase: 配置链接本身；粘贴文本时为 nil，相对路径只能跳过并计数。
    static func parse(_ text: String, configBase: URL? = nil) -> Outcome {
        var out = Outcome()
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            out.error = "配置是空的"
            return out
        }
        guard let data = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let root = obj as? [String: Any] else {
            out.error = "JSON 解析失败：需要 TVBox 配置对象（含 sites 数组）"
            return out
        }
        guard let sites = root["sites"] as? [[String: Any]] else {
            out.error = "配置里没有 sites 数组"
            return out
        }

        out.skippedLive = (root["lives"] as? [Any])?.count ?? 0
        out.skippedParse = (root["parses"] as? [Any])?.count ?? 0

        // 与已存源的重复不在解析阶段处理：调用方用 upsertMacCMS 把命中的源更新为 TVBox 渠道，
        // 所以这里只对同一份配置内部的 URL / 规则去重（配置里 A 与 A2 写法不同仍算重复）。
        var seenBase = Set<String>()
        // M2：已存在的 JS 源不在这里当重复丢掉 —— 调用方会用 upsertJS 刷新名称/引擎并作废规则缓存；
        // 这里只对同一份配置内部的规则做去重。
        var seenRule = Set<String>()

        for site in sites {
            let type = intValue(site["type"])
            let api = str(site["api"])
            let ext = str(site["ext"])
            let jar = str(site["jar"])
            let rawName = str(site["name"])

            // JAR / csp_ 站点先判：它们的 api 不是 MacCMS，也不是可执行的 JS 规则。
            if api.lowercased().hasPrefix("csp_")
                || api.lowercased().hasSuffix(".jar")
                || !jar.isEmpty {
                out.skippedJar += 1
                continue
            }

            guard let type else {
                out.skippedOther += 1
                continue
            }

            switch type {
            case 1:
                // 修复三：只有「像 MacCMS 接口」的 http(s) 地址才进 MacCMS 源；
                // 配置 / 规则 / 页面链接（github、raw、.json…）跳过并单独计数。
                if isLinkLike(api) {
                    out.skippedLink += 1
                    continue
                }
                guard isMacCMS(api) else { out.skippedOther += 1; continue }
                let key = VodImport.normalize(api)
                if seenBase.contains(key) {
                    out.skippedDuplicate += 1
                    continue
                }
                seenBase.insert(key)
                out.maccms.append(VodImport.Entry(
                    name: VodImport.defaultName(rawName, url: api),
                    base: api))

            case 3:
                // 修复一：type=3 只有 ext 是规则文件地址；api 是 drpy 引擎（如 drpy2.min.js），
                // 只记录不执行。ext 缺失 / 不是 .js 时跳过并计数 —— 旧实现会回退把 api 当规则，
                // 结果是下载引擎文件、里面没有 rule，所有 JS 源统一报「没有 rule 对象」。
                guard isJSEndpoint(ext) else {
                    out.skippedNonJS += 1
                    continue
                }
                guard let ruleURL = resolve(ext, base: configBase) else {
                    out.skippedRelative += 1
                    continue
                }
                // 远程规则是代码，规则文件下载只走 HTTPS；明文 http 规则跳过并计数。
                if ruleURL.scheme?.lowercased() != "https" {
                    out.skippedInsecureRule += 1
                    continue
                }
                // api（引擎）不是 URL 时不能阻断导入：引擎本来就不会被执行，只用于展示。
                let engine = api.isEmpty ? nil : resolve(api, base: configBase)?.absoluteString
                let rule = ruleURL.absoluteString
                let key = VodImport.normalize(rule)
                if seenRule.contains(key) {
                    out.skippedDuplicate += 1
                    continue
                }
                seenRule.insert(key)
                let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                out.js.append(JSEntry(name: name.isEmpty ? "JS 源" : name,
                                      rule: rule, engine: engine))

            default:
                out.skippedOther += 1
            }
        }

        // 如实记录配置缺了哪一类，验收时不假装覆盖。
        if out.maccms.isEmpty {
            out.gaps.append("没有解析出 type=1 的 MacCMS 站点")
        }
        if out.js.isEmpty {
            out.gaps.append("没有解析出 type=3 的 .js 规则站点")
        }
        if out.skippedJar == 0 {
            out.gaps.append("配置里没有 csp_ / JAR 站点")
        }
        if out.skippedLive == 0 {
            out.gaps.append("配置里没有直播源（lives）")
        }
        if out.skippedParse == 0 {
            out.gaps.append("配置里没有解析接口（parses）")
        }

        if out.maccms.isEmpty && out.js.isEmpty && out.error == nil {
            out.error = "没有解析出可导入的源（MacCMS 或 .js 规则）"
        }
        return out
    }

    private static func str(_ v: Any?) -> String {
        if let s = v as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private static func intValue(_ v: Any?) -> Int? {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }
}
