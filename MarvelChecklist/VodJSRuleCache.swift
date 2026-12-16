import Foundation
import CryptoKit

/* JS 规则文件的下载与缓存（PR-B）。
 *
 * 三条口径：
 *   · 规则**不打进安装包**：只在用户导入配置后按 `sites[].ext` 的 URL 现下，存 Caches；
 *   · TTL 6 小时（VodJSLimits.ruleTTL）：过期重新下载；`force` 绕过 TTL；
 *   · 下载失败时若手里有旧缓存，**用旧缓存并在返回值里标 stale**，让界面能如实说明
 *     「规则是上次的」——不静默假装成功，也不因为一次网络抖动把整个源打死。
 *
 * 缓存布局：Caches/drpy-rules/<sha256(url)>.js + <sha256(url)>.json（元数据）。
 * 文件名用 sha256 而不是原 URL：URL 里可能有中文/特殊字符，直接当文件名会踩坑。
 * Caches 目录可能被系统清理，清了就等下次重新下载，不影响正确性。
 */
final class VodJSRuleCache {
    static let shared = VodJSRuleCache()

    static let directoryName = "drpy-rules"

    private struct Meta: Codable {
        let url: String
        let fetchedAt: Int
        let bytes: Int
    }

    private let session: URLSession
    /// 文件读写串行化：缓存目录很小，不做并发优化。
    private let io = DispatchQueue(label: "com.howe.marvelchecklist.drpy.rulecache")

    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = VodJSLimits.requestTimeout
        cfg.timeoutIntervalForResource = VodJSLimits.maxCallTimeout
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
    }

    // MARK: - 对外

    /// 取规则文本。`force` 为 true 时无视 TTL 重新下载。
    /// - 返回 stale=true 表示：下载失败，返回的是旧缓存。
    func load(ruleURL: String, force: Bool = false) async throws -> (text: String, stale: Bool) {
        let raw = ruleURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host?.isEmpty == false else {
            throw VodJSError.badRuleURL(raw.isEmpty ? "（空）" : raw)
        }

        let key = Self.key(for: raw)
        let cached = readCache(key: key, url: raw)
        if !force, let cached, Self.age(ofMilliseconds: cached.meta.fetchedAt) < VodJSLimits.ruleTTL {
            return (cached.text, false)
        }

        do {
            let text = try await download(url: url)
            writeCache(key: key, url: raw, text: text)
            return (text, false)
        } catch {
            if let cached {
                print("[VodJSRuleCache] 规则下载失败，回退旧缓存：\(error.localizedDescription)")
                return (cached.text, true)
            }
            throw error
        }
    }

    /// 配置重新导入时把这批规则强制作废，避免拿着旧规则跑新配置。
    func invalidate(ruleURLs: [String]) {
        let keys = ruleURLs.map { Self.key(for: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        io.sync {
            let dir = Self.directory()
            for key in keys {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(key + ".js"))
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(key + ".json"))
            }
        }
    }

    func invalidateAll() {
        io.sync {
            try? FileManager.default.removeItem(at: Self.directory())
        }
    }

    // MARK: - 下载

    private func download(url: URL) async throws -> String {
        var req = URLRequest(url: url)
        req.timeoutInterval = VodJSLimits.requestTimeout
        req.httpMethod = "GET"
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 "
                     + "(KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                     forHTTPHeaderField: "User-Agent")
        req.setValue("*/*", forHTTPHeaderField: "Accept")

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw VodJSError.ruleHTTP(-1)
        }
        guard (200...299).contains(http.statusCode) else {
            throw VodJSError.ruleHTTP(http.statusCode)
        }
        guard data.count <= VodJSLimits.maxRuleBytes else {
            throw VodJSError.ruleTooLarge(data.count)
        }
        guard let text = Self.decode(data) else {
            throw VodJSError.rule("下载到的规则不是文本")
        }
        return text
    }

    // MARK: - 缓存读写

    private func readCache(key: String, url: String) -> (text: String, meta: Meta)? {
        let cached: (text: String, meta: Meta)? = io.sync {
            let dir = Self.directory()
            let jsURL = dir.appendingPathComponent(key + ".js")
            let metaURL = dir.appendingPathComponent(key + ".json")
            guard let metaData = try? Data(contentsOf: metaURL),
                  let meta = try? JSONDecoder().decode(Meta.self, from: metaData),
                  meta.url == url,
                  let text = try? String(contentsOf: jsURL, encoding: .utf8) else {
                return nil
            }
            return (text, meta)
        }
        return cached
    }

    private func writeCache(key: String, url: String, text: String) {
        io.sync {
            let dir = Self.directory()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let meta = Meta(url: url,
                            fetchedAt: Int(Date().timeIntervalSince1970 * 1000),
                            bytes: text.utf8.count)
            guard let data = try? JSONEncoder().encode(meta) else { return }
            try? text.write(to: dir.appendingPathComponent(key + ".js"), atomically: true, encoding: .utf8)
            try? data.write(to: dir.appendingPathComponent(key + ".json"), options: .atomic)
        }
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
