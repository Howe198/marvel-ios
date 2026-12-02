import Foundation

/* 点播源批量导入（第六批第 1 步）。
 *
 * 只做「文本 → 源列表」的纯解析，不碰网络与存储，方便用假数据把边界钉住
 * （tools/check-vod-import.mjs 是同一套规则的镜像）。
 *
 * 支持的清单格式（从宽）：
 *   · 纯文本，每行一个：「名称 | 接口地址」「名称,接口地址」「只有地址」；
 *   · JSON 数组：[{"name":"…","url":"…"}]（也认 base；数组元素是字符串时只当地址）；
 *   · `#` 开头的注释行与空行跳过；
 *   · 只接受 http(s)，名称缺省用域名；
 *   · 按**归一化 URL** 去重：与已保存的源、以及清单内部都去重。
 *
 * 红线：只增不减 —— 这里只产出「待添加」的条目，调用方永远不删已有源。
 */
enum VodImport {
    struct Entry: Equatable {
        let name: String
        let base: String
    }

    struct Outcome: Equatable {
        var entries: [Entry] = []
        /// 跳过的行数：格式不对（非 http(s)、没有域名）或重复
        var skipped: Int = 0
        /// 整份清单都不可用时的原因；有 entries 时通常为 nil
        var error: String?
    }

    /// 归一化只用于比较：scheme/host 小写、去掉默认端口、去掉末尾 `/`。
    /// path 保持原样（大小写可能是有意义的）。
    static func normalize(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var c = URLComponents(string: t) else { return t.lowercased() }
        c.scheme = c.scheme?.lowercased()
        c.host = c.host?.lowercased()
        if let p = c.port {
            if (c.scheme == "http" && p == 80) || (c.scheme == "https" && p == 443) {
                c.port = nil
            }
        }
        var s = c.string ?? t
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    static func isValid(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = URLComponents(string: t),
              let scheme = c.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = c.host, !host.isEmpty else { return false }
        return true
    }

    static func parse(_ text: String, existing: [String] = []) -> Outcome {
        var out = Outcome()
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            out.error = "清单是空的"
            return out
        }

        var seen = Set(existing.map { normalize($0) })
        var rows: [(name: String, url: String)] = []

        if body.hasPrefix("[") {
            guard let data = body.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) else {
                out.error = "JSON 解析失败：需要 [{\"name\":\"…\",\"url\":\"…\"}] 形式的数组"
                return out
            }
            guard let arr = obj as? [Any] else {
                out.error = "JSON 顶层不是数组"
                return out
            }
            for el in arr {
                if let s = el as? String {
                    rows.append(("", s))
                    continue
                }
                guard let o = el as? [String: Any] else { out.skipped += 1; continue }
                let url = Self.str(o["url"]).isEmpty ? Self.str(o["base"]) : Self.str(o["url"])
                guard !url.isEmpty else { out.skipped += 1; continue }
                rows.append((Self.str(o["name"]), url))
            }
        } else {
            for line in body.components(separatedBy: .newlines) {
                let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if s.isEmpty || s.hasPrefix("#") { continue }
                rows.append(splitLine(s))
            }
        }

        for row in rows {
            let url = row.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isValid(url) else { out.skipped += 1; continue }
            let key = normalize(url)
            if seen.contains(key) { out.skipped += 1; continue }
            seen.insert(key)
            out.entries.append(Entry(name: defaultName(row.name, url: url), base: url))
        }

        if out.entries.isEmpty && out.error == nil {
            out.error = "没有解析出可用的源（只接受 http/https 地址）"
        }
        return out
    }

    /// 一行拆成「名称 + 地址」：先认 `|`（含全角），再认 `,`/`，`。
    /// 拆出来的右半不是地址时，整行当地址处理（名称里带逗号也不会被切坏）。
    static func splitLine(_ s: String) -> (name: String, url: String) {
        for sep in ["|", "｜"] {
            if let r = s.range(of: sep) {
                return (trim(String(s[..<r.lowerBound])), trim(String(s[r.upperBound...])))
            }
        }
        for sep in [",", "，"] {
            if let r = s.range(of: sep) {
                let left = trim(String(s[..<r.lowerBound]))
                let right = trim(String(s[r.upperBound...]))
                if isValid(right) || right.lowercased().hasPrefix("http") {
                    return (left, right)
                }
            }
        }
        return ("", s)
    }

    static func defaultName(_ raw: String, url: String) -> String {
        let n = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { return n }
        if let host = URLComponents(string: url)?.host, !host.isEmpty { return host }
        return "未命名源"
    }

    private static func trim(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func str(_ v: Any?) -> String {
        if let s = v as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }
}