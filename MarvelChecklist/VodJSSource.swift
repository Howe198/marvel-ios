import Foundation

/* drpy JS 规则源的常量与错误类型（PR-B）。
 *
 * 口径：
 *   · 引擎本身（drpy-core-lite + drpy2）只从 App Bundle 的 Drpy/ 目录读，**不联网加载引擎**；
 *   · 规则文件（TVBox 配置 sites[].ext 指向的 .js）才按 URL 下载并缓存到 Caches；
 *   · 配置里的 `jsEngine`（type=3 的 api）只记录展示，不执行远端引擎 —— 这是有意的安全选择，
 *     否则等于让配置随时把任意"引擎"塞进 App 执行。
 */

enum VodJSError: LocalizedError, Equatable {
    /// 规则地址不合法（不是 http(s) / 没有域名 / 空）
    case badRuleURL(String)
    /// 下载规则失败（网络层错误，区别于「HTTP 非 200」）
    case ruleDownload(String)
    /// 规则文件返回非 2xx
    case ruleHTTP(Int)
    /// 规则文件过大
    case ruleTooLarge(Int)
    /// 引擎资源缺失或结构不对（Bundle 里的 Drpy/*.global.js）
    case engine(String)
    /// 规则文件能下载也能执行，但没有导出 rule 对象
    case ruleMissing(String)
    /// 规则文件本身不合规（init 失败等）
    case rule(String)
    /// 规则执行抛异常（含 JSContext 未捕获异常）
    case js(String)
    /// 单次调用超时（JavaScriptCore 没有公开的强制中断 API，只能作废整个 JSContext 重建）
    case timeout(String)
    /// 其它不支持的情况
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .badRuleURL(let s):
            return "规则地址不合法：\(s)"
        case .ruleDownload(let msg):
            return "规则文件下载失败：\(msg)"
        case .ruleHTTP(let code):
            return "规则文件返回 HTTP \(code)"
        case .ruleTooLarge(let bytes):
            return "规则文件超过上限（\(bytes / 1024) KB）"
        case .engine(let msg):
            return "JS 引擎不可用：\(msg)"
        case .ruleMissing(let msg):
            return "规则文件没有导出 rule 对象：\(msg)"
        case .rule(let msg):
            return "规则不可用：\(msg)"
        case .js(let msg):
            return "规则执行出错：\(msg)"
        case .timeout(let msg):
            return msg
        case .unsupported(let msg):
            return msg
        }
    }
}

// MARK: - 找源失败分类（任务四）

/// 找源失败的中文分类：界面只展示这些短标签，不把系统英文报错原文铺满屏幕。
enum VodFailureKind: String, CaseIterable {
    case timeout
    case notFound
    case certificate
    case insecure
    case rule
    case format
    case other

    var text: String {
        switch self {
        case .timeout: return "超时"
        case .notFound: return "源站 404"
        case .certificate: return "证书问题"
        case .insecure: return "明文被拦"
        case .rule: return "规则不可用"
        case .format: return "返回格式不对"
        case .other: return "其他失败"
        }
    }

    /// 只按错误文案做保守归类：认不出的一律「其他失败」，不猜成资源问题。
    static func classify(_ message: String) -> VodFailureKind {
        let s = message.lowercased()
        if s.contains("404") { return .notFound }
        if s.contains("超时") || s.contains("timed out") || s.contains("timeout")
            || s.contains("已取消") || s.contains("取消") {
            return .timeout
        }
        if s.contains("证书") || s.contains("ssl") || s.contains("tls")
            || s.contains("secure connection") || s.contains("certificate") {
            return .certificate
        }
        if s.contains("明文") || s.contains("ats") || s.contains("app transport security")
            || s.contains("not permitted") || s.contains("cleartext") {
            return .insecure
        }
        if s.contains("规则") || s.contains("rule") || s.contains("drpy") {
            return .rule
        }
        if s.contains("返回格式") || s.contains("解码") || s.contains("decoding")
            || s.contains("json") || s.contains("格式") {
            return .format
        }
        return .other
    }
}

/// 失败源汇总：一行总数 + 各分类计数；明细由界面按需展开。
struct VodFailureSummary {
    struct Row: Identifiable {
        let id: String
        let name: String
        let kind: VodFailureKind
    }

    let rows: [Row]

    init(_ failures: [(id: String, name: String, message: String)]) {
        rows = failures.map {
            Row(id: $0.id, name: $0.name, kind: VodFailureKind.classify($0.message))
        }
    }

    /// 例：「23 个源失败：超时 8 · 明文被拦 6 · 规则不可用 9」。
    var headline: String {
        guard !rows.isEmpty else { return "" }
        var counts: [VodFailureKind: Int] = [:]
        for row in rows { counts[row.kind, default: 0] += 1 }
        let ordered = VodFailureKind.allCases
            .compactMap { kind -> (VodFailureKind, Int)? in
                guard let n = counts[kind], n > 0 else { return nil }
                return (kind, n)
            }
            .sorted { $0.1 > $1.1 }
        let parts = ordered.map { "\($0.0.text) \($0.1)" }
        return "\(rows.count) 个源失败：" + parts.joined(separator: " · ")
    }
}

/// 引擎的固定边界值。改这里之前先想清楚：单次调用超时会作废整个 JSContext。
enum VodJSLimits {
    /// 规则缓存有效期（6 小时）。过期后重新下载；下载失败时退回旧缓存并标 stale。
    static let ruleTTL: TimeInterval = 6 * 3600
    /// 旧缓存最多还能用多久（7 天）。超过这个年龄的 stale 缓存不再拿来跑，避免拿上古规则。
    static let ruleStaleTTL: TimeInterval = 7 * 24 * 3600
    /// 规则文件上限（规则是脚本，几百 KB 已很夸张）
    static let maxRuleBytes = 2 * 1024 * 1024
    /// 单次宿主 req() 响应上限
    static let maxResponseBytes = 8 * 1024 * 1024
    /// MacCMS / 清单下载的响应上限（与点播页面数据同量级）
    static let maxFeedBytes = 8 * 1024 * 1024
    /// 单次规则调用默认限时（秒）
    static let callTimeout: TimeInterval = 15
    /// 单次规则调用硬上限（秒）
    static let maxCallTimeout: TimeInterval = 20
    /// 宿主 req() 默认超时（秒）
    static let requestTimeout: TimeInterval = 15
    /// 同时执行的 JS 调用上限（每个源有独立 JSContext，这里限总量，防止 fan-out 把 CPU 打满）
    static let maxConcurrentCalls = 4
    /// 每个源保留的规则对象数量上限（LRU）
    static let maxRuleObjects = 8
    /// 同时保留的 JSContext 数量上限（按源 LRU）；超时/删源会作废对应实例
    static let maxRuntimes = 3
}

// MARK: - 主机安全护栏（H2）

/// 统一的主机地址校验：规则下载强制 HTTPS；JS 宿主 req 拦截 loopback / 私网 / 链路本地，
/// 重定向逐跳校验。**不解析 DNS**：域名解析到私网地址的情况这里拦不住（限制写在 README）。
enum VodNetGuard {
    /// 返回 nil = 放行；否则是拒绝原因（可直接展示/记录）。
    /// - parameter blockPrivateHosts: JS 规则 / 宿主 req 传 true；用户自己填的 MacCMS/清单源传 false
    ///   （否则用户自建的局域网源会被误杀）。
    static func rejection(for url: URL?, requireHTTPS: Bool, blockPrivateHosts: Bool = true) -> String? {
        guard let url else { return "地址为空" }
        guard let scheme = url.scheme?.lowercased() else { return "地址没有 scheme" }
        guard scheme == "http" || scheme == "https" else { return "只允许 http(s)" }
        if requireHTTPS && scheme != "https" {
            return "规则下载必须使用 HTTPS（拒绝明文 http）"
        }
        guard let host = url.host, !host.isEmpty else { return "地址没有主机名" }
        if url.user != nil || url.password != nil {
            return "地址里不允许带用户名/密码"
        }
        if blockPrivateHosts && isPrivateHost(host) {
            return "拒绝访问本机 / 私网 / 链路本地地址：\(host)"
        }
        return nil
    }

    static func isPrivateHost(_ raw: String) -> Bool {
        var host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host.hasSuffix(".") { host = String(host.dropLast()) }
        if host.isEmpty { return true }
        if host == "localhost" || host.hasSuffix(".localhost")
            || host.hasSuffix(".local") || host.hasSuffix(".internal")
            || host.hasSuffix(".lan") || host.hasSuffix(".home") {
            return true
        }
        if isPrivateIPv4(host) { return true }
        return isPrivateIPv6(host)
    }

    private static func isPrivateIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        var nums: [Int] = []
        for p in parts {
            guard let n = Int(p), (0...255).contains(n) else { return false }
            nums.append(n)
        }
        let a = nums[0], b = nums[1], c = nums[2]
        if a == 0 || a == 10 || a == 127 { return true }
        if a == 100 && (64...127).contains(b) { return true }          // CGNAT
        if a == 169 && b == 254 { return true }                        // 链路本地 / 云 metadata
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 192 && b == 0 && (c == 0 || c == 2) { return true }
        if a == 198 && (b == 18 || b == 19) { return true }            // 基准测试网段
        if a == 198 && b == 51 && c == 100 { return true }             // TEST-NET-2
        if a == 203 && b == 0 && c == 113 { return true }              // TEST-NET-3
        if a >= 224 { return true }                                    // 组播 / 保留 / 广播
        return false
    }

    private static func isPrivateIPv6(_ host: String) -> Bool {
        let h = host.lowercased()
        guard h.contains(":") else { return false }
        if h == "::" || h == "::1" { return true }
        if h.hasPrefix("fe8") || h.hasPrefix("fe9") || h.hasPrefix("fea") || h.hasPrefix("feb") {
            return true // fe80::/10 链路本地
        }
        if h.hasPrefix("fc") || h.hasPrefix("fd") { return true } // fc00::/7 唯一本地
        if h.hasPrefix("::ffff:") {
            return isPrivateIPv4(String(h.dropFirst("::ffff:".count)))
        }
        return false
    }
}

// MARK: - 流式下载（H3）

enum VodHTTPError: LocalizedError, Equatable {
    case insecure(String)
    case blockedHost(String)
    case http(Int)
    case tooLarge(Int)
    case cancelled
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .insecure(let s): return "地址不安全：\(s)"
        case .blockedHost(let s): return "地址被拦截：\(s)"
        case .http(let code): return "返回 HTTP \(code)"
        case .tooLarge(let bytes): return "响应超过上限（\(bytes / 1024) KB）"
        case .cancelled: return "请求已取消"
        case .transport(let msg): return "请求失败：\(msg)"
        }
    }
}

struct VodHTTPResponse {
    let data: Data
    let http: HTTPURLResponse
}

/// 边下边计数：超过 maxBytes 立即取消任务，不等下载完再判断（H3）。
/// 重定向逐跳校验（H2）：任何一跳不满足 scheme / 主机规则就取消。
enum VodHTTP {
    static func fetch(_ request: URLRequest,
                      timeout: TimeInterval,
                      maxBytes: Int,
                      requireHTTPS: Bool,
                      blockPrivateHosts: Bool = true,
                      allowRedirects: Bool = true) async throws -> VodHTTPResponse {
        if let reason = VodNetGuard.rejection(for: request.url,
                                              requireHTTPS: requireHTTPS,
                                              blockPrivateHosts: blockPrivateHosts) {
            if reason.contains("HTTPS") { throw VodHTTPError.insecure(reason) }
            throw VodHTTPError.blockedHost(reason)
        }

        var req = request
        req.timeoutInterval = timeout

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        let collector = Collector(maxBytes: maxBytes,
                                  requireHTTPS: requireHTTPS,
                                  blockPrivateHosts: blockPrivateHosts,
                                  allowRedirects: allowRedirects)
        let session = URLSession(configuration: cfg, delegate: collector, delegateQueue: nil)
        collector.session = session
        let task = session.dataTask(with: req)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<VodHTTPResponse, Error>) in
                collector.begin(cont, task: task)
            }
        } onCancel: {
            task.cancel()
        }
    }

    private final class Collector: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate {
        private let maxBytes: Int
        private let requireHTTPS: Bool
        private let blockPrivateHosts: Bool
        private let allowRedirects: Bool
        private let lock = NSLock()
        private var buffer = Data()
        private var response: HTTPURLResponse?
        private var failure: Error?
        private var continuation: CheckedContinuation<VodHTTPResponse, Error>?
        private var finished = false
        weak var session: URLSession?

        init(maxBytes: Int, requireHTTPS: Bool, blockPrivateHosts: Bool, allowRedirects: Bool) {
            self.maxBytes = maxBytes
            self.requireHTTPS = requireHTTPS
            self.blockPrivateHosts = blockPrivateHosts
            self.allowRedirects = allowRedirects
        }

        func begin(_ cont: CheckedContinuation<VodHTTPResponse, Error>, task: URLSessionDataTask) {
            lock.lock()
            continuation = cont
            lock.unlock()
            task.resume()
        }

        func urlSession(_ session: URLSession,
                        task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            guard allowRedirects else {
                record(failure: VodHTTPError.blockedHost("统一订阅不跟随重定向"))
                completionHandler(nil)
                task.cancel()
                return
            }
            if let reason = VodNetGuard.rejection(for: request.url,
                                                  requireHTTPS: requireHTTPS,
                                                  blockPrivateHosts: blockPrivateHosts) {
                record(failure: VodHTTPError.blockedHost(reason))
                completionHandler(nil)
                task.cancel()
                return
            }
            var next = request
            // Do not forward application credentials/signatures to a redirected host or path.
            if response.url?.host?.lowercased() != request.url?.host?.lowercased()
                || response.url?.port != request.url?.port
                || response.url?.path != request.url?.path {
                for field in ["X-AppId", "X-Signature", "X-Timestamp", "X-AppSecret", "Authorization"] {
                    next.setValue(nil, forHTTPHeaderField: field)
                }
            }
            completionHandler(next)
        }

        func urlSession(_ session: URLSession,
                        dataTask: URLSessionDataTask,
                        didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            if let http = response as? HTTPURLResponse { self.response = http }
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            lock.lock()
            let overflow = buffer.count + data.count > maxBytes
            if !overflow { buffer.append(data) }
            if overflow { failure = VodHTTPError.tooLarge(maxBytes) }
            lock.unlock()
            if overflow { dataTask.cancel() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            finish(error: error)
        }

        private func record(failure newError: Error) {
            lock.lock()
            if failure == nil { failure = newError }
            lock.unlock()
        }

        private func finish(error: Error?) {
            lock.lock()
            guard !finished else { lock.unlock(); return }
            finished = true
            let cont = continuation
            continuation = nil
            let failure = self.failure
            let data = buffer
            let response = self.response
            lock.unlock()

            defer {
                session?.invalidateAndCancel()
                session = nil
            }
            guard let cont else { return }
            if let failure {
                cont.resume(throwing: failure)
                return
            }
            if let error {
                if (error as? URLError)?.code == .cancelled {
                    cont.resume(throwing: VodHTTPError.cancelled)
                } else {
                    cont.resume(throwing: VodHTTPError.transport(error.localizedDescription))
                }
                return
            }
            guard let response else {
                cont.resume(throwing: VodHTTPError.transport("没有收到 HTTP 响应"))
                return
            }
            cont.resume(returning: VodHTTPResponse(data: data, http: response))
        }
    }
}
