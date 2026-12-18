import Foundation
import CryptoKit

/* JS 规则文件的下载与缓存（PR-B）。
 *
 * 三条口径：
 *   · 规则**不打进安装包**：只在用户导入配置后按 `sites[].ext` 的 URL 现下，存 Caches；
 *   · TTL 6 小时（VodJSLimits.ruleTTL）：过期重新下载；`force` 绕过 TTL；
 *   · 下载失败时若手里有旧缓存，**用旧缓存并在返回值里标 stale**，让界面能如实说明
 *     「规则是上次的」——不静默假装成功，也不因为一次网络抖动把整个源打死。
 *     旧缓存最多再用 7 天（VodJSLimits.ruleStaleTTL），再老就报错，避免拿上古规则。
 *
 * 安全（H2/H3）：
 *   · 规则地址强制 HTTPS，并拒绝 loopback / 私网 / 链路本地主机；
 *   · 下载边读边计数，超过 maxRuleBytes 立即取消，不等下完再判断；
 *   · 同一 URL 的并发下载合并成一个（single-flight），失败结构化返回。
 *
 * 缓存布局：Caches/drpy-rules/<sha256(url)>.js + <sha256(url)>.json（元数据）。
 * 文件名用 sha256 而不是原 URL：URL 里可能有中文/特殊字符，直接当文件名会踩坑。
 * 元数据里带内容 sha256：读回时校验，文件被截断/改写就当没有缓存。
 * 目录最多保留 32 份规则（按 fetchedAt LRU 清理），文件加 completeUntilFirstUserAuthentication 保护。
 * Caches 目录可能被系统清理，清了就等下次重新下载，不影响正确性。
 */
final class VodJSRuleCache {
    static let shared = VodJSRuleCache()

    static let directoryName = "drpy-rules"
    static let maxEntries = 32
    /// 缓存结构版本（修复一，2026-12-18）：旧版本缓存没有版本号，读到就当未命中，
    /// 让升级后第一次运行自动重新下载规则，避免继续用升级前留下的旧文本。
    static let cacheVersion = 2

    private struct Meta: Codable {
        let url: String
        let fetchedAt: Int
        let bytes: Int
        /// 规则文本的 sha256；旧版本缓存没有这个字段，读到时按「无校验」兼容一次。
        let sha256: String?
        /// 缓存结构版本；缺省（旧缓存）按 1 处理，与 cacheVersion 不等时作废。
        let version: Int?
    }

    /// 文件读写串行化：缓存目录很小，不做并发优化。
    private let io = DispatchQueue(label: "com.howe.marvelchecklist.drpy.rulecache")
    private let flightLock = NSLock()
    /// 同一 URL 的下载单飞：并发调用共享同一个 Task。
    private var inflight: [String: Task<String, Error>] = [:]
    /// 哪些源正在用 stale 规则（M1：界面要能如实提示，而不只是打日志）。
    private var staleNames: [String: Date] = [:]
    /// 下载代次：invalidate 后旧代次的写盘结果直接丢弃（M1 失效竞态）。
    private var generations: [String: Int] = [:]

    private init() {}

    // MARK: - 对外

    /// 取规则文本。`force` 为 true 时无视 TTL 重新下载。
    /// - 返回 stale=true 表示：下载失败，返回的是旧缓存。
    func load(ruleURL: String, force: Bool = false) async throws -> (text: String, stale: Bool) {
        let raw = ruleURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw) else {
            throw VodJSError.badRuleURL(raw.isEmpty ? "（空）" : raw)
        }
        if let reason = VodNetGuard.rejection(for: url, requireHTTPS: true) {
            throw VodJSError.badRuleURL(reason)
        }

        let key = Self.key(for: raw)
        let cached = readCache(key: key, url: raw)
        if !force, let cached, Self.age(ofMilliseconds: cached.meta.fetchedAt) < VodJSLimits.ruleTTL {
            return (cached.text, false)
        }

        let generation = currentGeneration(key)
        do {
            let text = try await downloadCoalesced(url: url, key: key)
            writeCache(key: key, url: raw, text: text, generation: generation)
            return (text, false)
        } catch {
            if let cached,
               Self.age(ofMilliseconds: cached.meta.fetchedAt) < VodJSLimits.ruleStaleTTL {
                print("[VodJSRuleCache] 规则下载失败，回退旧缓存：\(error.localizedDescription)")
                return (cached.text, true)
            }
            throw Self.structured(error)
        }
    }

    /// 引擎回退到旧缓存时登记一次（按源名去重）。
    func noteStale(sourceName: String) {
        flightLock.lock()
        staleNames[sourceName] = Date()
        flightLock.unlock()
    }

    /// 取走并清空 stale 提示；点播源页打开时展示一次。
    func takeStaleNotices() -> [String] {
        flightLock.lock()
        defer { flightLock.unlock() }
        let names = staleNames.keys.sorted()
        staleNames.removeAll()
        return names
    }

    /// 配置重新导入时把这批规则强制作废，避免拿着旧规则跑新配置。
    func invalidate(ruleURLs: [String]) {
        let keys = ruleURLs.map { Self.key(for: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        io.sync {
            for key in keys { generations[key, default: 0] += 1 }
            let dir = Self.directory()
            for key in keys {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(key + ".js"))
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(key + ".json"))
            }
        }
    }

    func invalidateAll() {
        io.sync {
            for key in Array(generations.keys) { generations[key, default: 0] += 1 }
            try? FileManager.default.removeItem(at: Self.directory())
        }
    }

    // MARK: - 下载（单飞 + 流式限额）

    private func currentGeneration(_ key: String) -> Int {
        io.sync { generations[key] ?? 0 }
    }

    private func downloadCoalesced(url: URL, key: String) async throws -> String {
        flightLock.lock()
        if let existing = inflight[key] {
            flightLock.unlock()
            return try await existing.value
        }
        // detached：一个调用方取消不应该把共享下载也取消（单飞的生命周期跟下载本身走）。
        let task = Task.detached { try await Self.download(url: url) }
        inflight[key] = task
        flightLock.unlock()

        defer {
            flightLock.lock()
            inflight.removeValue(forKey: key)
            flightLock.unlock()
        }
        return try await task.value
    }

    private static func download(url: URL) async throws -> String {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 "
                     + "(KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                     forHTTPHeaderField: "User-Agent")
        req.setValue("*/*", forHTTPHeaderField: "Accept")

        let resp = try await VodHTTP.fetch(req,
                                           timeout: VodJSLimits.requestTimeout,
                                           maxBytes: VodJSLimits.maxRuleBytes,
                                           requireHTTPS: true)
        guard (200...299).contains(resp.http.statusCode) else {
            throw VodHTTPError.http(resp.http.statusCode)
        }
        guard let text = Self.decode(resp.data) else {
            throw VodJSError.rule("下载到的规则不是文本")
        }
        return text
    }

    /// 把底层错误收敛成可展示的结构化错误，避免把 URLError 原文直接糊到界面。
    private static func structured(_ error: Error) -> Error {
        if let e = error as? VodJSError { return e }
        if let e = error as? VodHTTPError {
            switch e {
            case .tooLarge(let bytes): return VodJSError.ruleTooLarge(bytes)
            case .http(let code): return VodJSError.ruleHTTP(code)
            case .cancelled: return VodJSError.timeout("规则下载已取消")
            case .insecure(let s), .blockedHost(let s): return VodJSError.badRuleURL(s)
            case .transport(let msg): return VodJSError.ruleDownload(msg)
            }
        }
        return VodJSError.ruleDownload(error.localizedDescription)
    }

    // MARK: - 缓存读写

    private func readCache(key: String, url: String) -> (text: String, meta: Meta)? {
        io.sync {
            let dir = Self.directory()
            let jsURL = dir.appendingPathComponent(key + ".js")
            let metaURL = dir.appendingPathComponent(key + ".json")
            guard let metaData = try? Data(contentsOf: metaURL),
                  let meta = try? JSONDecoder().decode(Meta.self, from: metaData),
                  meta.url == url,
                  (meta.version ?? 1) == Self.cacheVersion,
                  let text = try? String(contentsOf: jsURL, encoding: .utf8) else {
                return nil
            }
            // 内容哈希校验：元数据里没有 hash（旧缓存）时兼容一次；有就必须对得上。
            if let expected = meta.sha256, expected != Self.hash(text) {
                print("[VodJSRuleCache] 缓存内容哈希不匹配，按无缓存处理")
                return nil
            }
            return (text, meta)
        }
    }

    private func writeCache(key: String, url: String, text: String, generation: Int) {
        io.sync {
            // 下载期间被 invalidate：这一代结果不写盘，避免「旧下载覆盖新导入」。
            guard (generations[key] ?? 0) == generation else {
                print("[VodJSRuleCache] 下载代次已失效，丢弃写盘：\(url)")
                return
            }
            let dir = Self.directory()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let meta = Meta(url: url,
                            fetchedAt: Int(Date().timeIntervalSince1970 * 1000),
                            bytes: text.utf8.count,
                            sha256: Self.hash(text),
                            version: Self.cacheVersion)
            guard let data = try? JSONEncoder().encode(meta) else { return }
            let jsURL = dir.appendingPathComponent(key + ".js")
            let metaURL = dir.appendingPathComponent(key + ".json")
            try? text.write(to: jsURL, atomically: true, encoding: .utf8)
            try? data.write(to: metaURL, options: .atomic)
            Self.protect(jsURL)
            Self.protect(metaURL)
            Self.pruneLocked(dir: dir)
        }
    }

    /// 只保留最近使用的 maxEntries 份规则（按 meta.fetchedAt 倒序）。
    private static func pruneLocked(dir: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        let metaFiles = names.filter { $0.hasSuffix(".json") }
        guard metaFiles.count > maxEntries else { return }
        var rows: [(key: String, at: Int)] = []
        for name in metaFiles {
            let url = dir.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url),
                  let meta = try? JSONDecoder().decode(Meta.self, from: data) else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            rows.append((String(name.dropLast(5)), meta.fetchedAt))
        }
        rows.sort { $0.at > $1.at }
        for row in rows.dropFirst(maxEntries) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(row.key + ".js"))
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(row.key + ".json"))
        }
    }

    private static func protect(_ url: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path)
    }

    // MARK: - 工具

    static func directory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent(directoryName, isDirectory: true)
    }

    /// 缓存文件名：sha256 十六进制。规则 URL 用它做文件名（URL 里可能有中文），
    /// 引擎侧也用它给规则文本算内容指纹（同 URL 内容变了要重新编译规则）。
    static func key(for url: String) -> String {
        let digest = SHA256.hash(data: Data(url.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func hash(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func age(ofMilliseconds ms: Int) -> TimeInterval {
        Date().timeIntervalSince1970 - Double(ms) / 1000
    }

    private static func decode(_ data: Data) -> String? {
        if let s = String(data: data, encoding: .utf8) { return s }
        let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let s = String(data: data, encoding: String.Encoding(rawValue: gb)) { return s }
        return String(data: data, encoding: .isoLatin1)
    }
}
