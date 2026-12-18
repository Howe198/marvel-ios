import Foundation

/* TVBox 配置导入（下一波任务 1）。
 *
 * 只做「配置文本 → 可导入条目」的纯解析，不碰网络与存储，边界用假域名钉住
 * （tools/check-tvbox.mjs 是同一套规则的镜像）。
 *
 * 口径（2026-12-16 wan 定）：
 *   · type=1 且 api 是 MacCMS 形态 → 普通点播源，走既有导入管线；
 *   · type=3 且 api/ext 指向 .js 规则 → JS 源（PR-B 起直接在 App 内执行，规则按需下载缓存）；
 *   · api 以 csp_ 开头或带 jar → JAR 站点，跳过并计数；
 *   · lives / parses → 跳过并计数；
 *   · 其余 type / Python 规则 → 跳过并计数。
 *
 * 红线：不内置任何源地址或配置链接；本文件只解析用户自己贴进来的文本。
 */
enum VodTVBox {
    /// 一条可导入的 JS 规则源。engine 为 nil 表示规则直接写在 api（本地 .js 形态）。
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
                var ruleRaw = ""
                var engineRaw: String?
                if isJSEndpoint(ext) {
                    // 远程规则形态：ext 指向规则 .js，api 指向 drpy 引擎。
                    // 两者都可能以 .js 结尾，必须先认 ext，否则会把引擎当规则执行。
                    ruleRaw = ext
                    engineRaw = api.isEmpty ? nil : api
                } else if isJSEndpoint(api) {
                    // 本地 .js 规则形态：api 本身就是规则文件。
                    ruleRaw = api
                } else {
                    // .py 或未知脚本：App 不执行，跳过并计数。
                    out.skippedOther += 1
                    continue
                }

                guard let ruleURL = resolve(ruleRaw, base: configBase) else {
                    out.skippedRelative += 1
                    continue
                }
                // M3：ext 已经是有效的 .js 规则时，api（引擎地址）不是 URL 不能阻断导入。
                // 引擎本来就不会被执行（只记录展示），解析不出来就当没有引擎。
                var engine: String?
                if let e = engineRaw {
                    engine = resolve(e, base: configBase)?.absoluteString
                }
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
