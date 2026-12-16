import Foundation
import JavaScriptCore

/* drpy JS 规则引擎（PR-B 任务 2）：用系统 JavaScriptCore 跑 TVBox 的 drpy2 规则。
 *
 * 引擎组成（全部来自 App Bundle 的 Drpy/ 目录，**不从网络加载**：
 *   Drpy/drpy-core-lite.global.js  MIT，hjdhnx/drpy-webpack b2e91c6，见 LICENSE-drpy-webpack.txt
 *   Drpy/drpy-host.global.js       本仓库的宿主垫片（pdfh/pdfa/pd/joinUrl/内存 local）
 *   Drpy/drpy2.global.js           MIT，同上；导出挂在 globalThis.__DRPY__
 *
 * 安全边界（PR 里同步声明）：
 *   · 只执行 **用户自己导入配置里的** 规则；规则按 URL 下载到 Caches，不打进安装包；
 *   · JSContext 里只有：console / print / log / req / 规则文件本身。
 *     **没有** FileManager、UserDefaults、Archive、Bridge、WKWebView 等任何能力；
 *   · req 只放行 http(s)，默认 15s、上限 20s，响应上限 8MB，ephemeral 会话不落盘；
 *   · 单次调用限时（默认 15s，硬上限 20s）；超时作废并重建整个 JSContext。
 *
 * 一个必须说清的边界：JavaScriptCore **没有公开的强制中断 API**
 * （没有 JSContext 级别的 terminate/interrupt）。所以超时的做法是：
 *   本调用立刻返回错误 + 把这套 JSContext/队列整个丢弃，下次调用重建一套新的；
 *   旧的那条 JS 线程会一直跑到它自己返回（通常被 req 的 20s 上限兜住）再被回收。
 * 也就是说"超时"保护的是调用方（界面不卡）与后续调用（不会被毒化的上下文拖住），
 * 而不是"当场杀掉正在跑的 JS"。不假装能杀线程。
 *
 * 另一条实现口径：drpy2 的 `rule` 是模块级全局单例（init 一次只能服务一个源），
 * 所以所有调用串行化在同一条队列上，换源时重新 init。并发控制在 VodBrowseModel /
 * VodClient 那一层（有界并发 8 / 逐源查询），这一层不再加并发。
 */
final class VodDrpyEngine {
    static let shared = VodDrpyEngine()

    // MARK: - 一套运行实例

    /// 一个 JSContext + 一条专属串行队列。超时后整套作废重建。
    final class Runtime {
        let id: Int
        let queue: DispatchQueue
        let context: JSContext
        /// 三个引擎脚本是否已装载（懒装载：第一次真正要用时才付这个开销）
        var loaded = false
        /// 当前 init 过的规则（source.id#规则URL）；drpy2 的 rule 是全局单例，换源必须重 init
        var boundRuleKey: String?
        /// 规则对象缓存（per-source，按 key 存）
        var ruleObjects: [String: JSValue] = [:]

        init(id: Int, context: JSContext) {
            self.id = id
            self.context = context
            self.queue = DispatchQueue(label: "com.howe.marvelchecklist.drpy.runtime.\(id)")
        }
    }

    /// 跨队列传递结果的盒子（信号量保证可见性）
    private final class Box {
        var result: Result<String, Error>?
    }

    private let stateLock = NSLock()
    private var runtime: Runtime?
    private var runtimeSeq = 0

    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = VodJSLimits.maxCallTimeout
        cfg.timeoutIntervalForResource = VodJSLimits.maxCallTimeout
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
    }

    // MARK: - 对外 API

    /// 检测：规则能下载 + 能 init + home() 能给出分类 JSON（空分类也算可用）。
    func check(source: VodSource) async -> VodStatus {
        let perf = VodPerf.begin("js.check", meta: "source=\(source.name)")
        defer { VodPerf.end(perf) }
        do {
            let json = try await home(source: source)
            _ = try Self.classes(fromJSON: json, source: source)
            return .ok
        } catch let e as VodJSError {
            switch e {
            case .badRuleURL, .rule, .js, .ruleTooLarge:
                return .invalid
            default:
                return .unreachable
            }
        } catch {
            return .unreachable
        }
    }

    /// drpy2 的 home() 返回的是**分类** JSON（`{"class":[...]}`），不是推荐位；
    /// 推荐位是 homeVod()，现有模型没有对应的落点，所以这里保留原始 JSON，由 classes() 映射。
    func home(source: VodSource) async throws -> String {
        try await invoke(source: source, timeout: VodJSLimits.callTimeout, name: "home") { ctx in
            try Self.callDRPY("home", args: [], in: ctx)
        }
    }

    func classes(source: VodSource) async throws -> [VodClass] {
        let json = try await home(source: source)
        return try Self.classes(fromJSON: json, source: source)
    }

    func list(source: VodSource, typeId: String, page: Int) async throws -> [VodItem] {
        let tid = typeId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tid.isEmpty else { throw VodJSError.unsupported("分类 id 是空的") }
        let pg = max(1, page)
        let json = try await invoke(source: source, timeout: VodJSLimits.callTimeout, name: "category") { ctx in
            try Self.callDRPY("category", args: [tid, pg, "", ""], in: ctx)
        }
        return try Self.items(fromJSON: json, source: source)
    }

    /// - parameter timeout: fan-out（逐源查询）传 8 秒，别让一个 JS 源拖满整页。
    func search(source: VodSource, title: String, timeout: TimeInterval? = nil) async throws -> [VodItem] {
        let wd = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wd.isEmpty else { return [] }
        let json = try await invoke(source: source,
                                    timeout: timeout ?? VodJSLimits.callTimeout,
                                    name: "search") { ctx in
            try Self.callDRPY("search", args: [wd, false, 1], in: ctx)
        }
        return try Self.items(fromJSON: json, source: source)
    }

    func detail(source: VodSource, vodId: String) async throws -> VodItem? {
        let vid = vodId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !vid.isEmpty else { return nil }
        let json = try await invoke(source: source, timeout: VodJSLimits.callTimeout, name: "detail") { ctx in
            try Self.callDRPY("detail", args: [vid], in: ctx)
        }
        return try Self.items(fromJSON: json, source: source).first
    }

    // MARK: - 调用边界（规则下载 → 绑定规则 → 执行 → 限时）

    private func invoke(source: VodSource,
                        timeout: TimeInterval,
                        name: String,
                        call: @escaping (JSContext) throws -> String) async throws -> String {
        guard let ruleURL = source.jsRule?.trimmingCharacters(in: .whitespacesAndNewlines),
              !ruleURL.isEmpty else {
            throw VodJSError.badRuleURL("（这个 JS 源没有规则地址）")
        }

        let perf = VodPerf.begin("js.invoke", meta: "source=\(source.name) op=\(name)")
        defer { VodPerf.end(perf) }

        // 规则下载在 JS 之外：失败也要在这里就报出去（有旧缓存时会拿到 stale 的文本）
        let rule = try await VodJSRuleCache.shared.load(ruleURL: ruleURL)
        if rule.stale {
            print("[VodDrpyEngine] 用的是旧缓存规则：\(source.name)")
        }

        // 规则对象缓存的 key 用**内容**哈希而不是 URL：TTL 到期重新下载后若规则文件变了，
        // 同一 URL 也要重新编译，不能拿旧的 rule 对象继续跑。
        let key = source.id + "#" + VodJSRuleCache.key(for: rule.text)
        let rt = currentRuntime()
        let limit = min(max(1, timeout), VodJSLimits.maxCallTimeout)

        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
            let box = Box()
            let started = DispatchSemaphore(value: 0)
            let done = DispatchSemaphore(value: 0)

            rt.queue.async {
                started.signal()
                do {
                    try self.prepare(rt, ruleText: rule.text, key: key)
                    box.result = .success(try call(rt.context))
                } catch {
                    box.result = .failure(error)
                }
                done.signal()
            }

            // 在后台等，避免占住调用方（通常是 MainActor 上的 async 上下文）。
            // 注意：JSContext 由所有 JS 源串行共享，先等排队（有硬上限），
            // 真正执行后 limit 才重新计时；否则并发搜索时后面的源会"还没跑就超时"。
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                if started.wait(timeout: .now() + VodJSLimits.maxCallTimeout) == .timedOut {
                    print("[VodDrpyEngine] 排队超时（\(Int(VodJSLimits.maxCallTimeout))s）：\(source.name) op=\(name)")
                    cont.resume(throwing: VodJSError.timeout(
                        "JS 引擎排队超过 \(Int(VodJSLimits.maxCallTimeout)) 秒（\(source.name)）"))
                    return
                }
                if done.wait(timeout: .now() + limit) == .timedOut {
                    self?.discard(rt)
                    print("[VodDrpyEngine] 单次调用超时（\(Int(limit))s），已作废这套 JSContext：\(source.name) op=\(name)")
                    cont.resume(throwing: VodJSError.timeout(
                        "JS 规则执行超过 \(Int(limit)) 秒（\(source.name)）"))
                    return
                }
                if let result = box.result {
                    cont.resume(with: result)
                } else {
                    cont.resume(throwing: VodJSError.js("规则执行没有返回结果"))
                }
            }
        }
    }

    private func currentRuntime() -> Runtime {
        stateLock.lock()
        defer { stateLock.unlock() }
        if let runtime { return runtime }
        runtimeSeq += 1
        let context = JSContext()!
        context.exceptionHandler = { _, exception in
            // 兜底：JS 抛出的未捕获异常统一在这里留痕（真正的错误转换在 evaluate 后检查 context.exception）
            print("[VodDrpyEngine] JS 未捕获异常：\(exception?.toString() ?? "unknown")")
        }
        let rt = Runtime(id: runtimeSeq, context: context)
        runtime = rt
        return rt
    }

    /// 作废一套运行实例。只作废"当前这套"，已经换新的不受影响。
    private func discard(_ rt: Runtime) {
        stateLock.lock()
        if runtime === rt {
            runtime = nil
        }
        stateLock.unlock()
    }

    // MARK: - 上下文装配（只在 rt.queue 上调用）

    private func prepare(_ rt: Runtime, ruleText: String, key: String) throws {
        try loadEngine(rt)
        if rt.boundRuleKey == key { return }

        let rule = try ruleObject(rt, ruleText: ruleText, key: key)
        let drpy = rt.context.objectForKeyedSubscript("__DRPY__")
        guard let initFn = drpy?.objectForKeyedSubscript("init"), initFn.isObject else {
            throw VodJSError.engine("__DRPY__.init 不存在")
        }
        rt.context.exception = nil
        initFn.call(withArguments: [rule])
        if let ex = rt.context.exception {
            rt.context.exception = nil
            throw VodJSError.rule("init 失败：\(ex.toString() ?? "未知异常")")
        }
        rt.boundRuleKey = key
    }

    /// 规则源码 → rule 对象。按 per-source 缓存，同一个源反复调用不重复编译。
    private func ruleObject(_ rt: Runtime, ruleText: String, key: String) throws -> JSValue {
        if let cached = rt.ruleObjects[key] { return cached }
        // 规则文件的常见写法是 `var rule = {...}`；包一层函数取出来，不走 drpy2 的 eval 分支。
        let script = "(function(){\n" + ruleText + "\n;return typeof rule===\"undefined\"?null:rule;\n})()"
        let value = try evaluate(rt, script, name: "rule")
        guard value.isObject else {
            throw VodJSError.rule("规则文件没有给出 rule 对象")
        }
        rt.ruleObjects[key] = value
        return value
    }

    private func loadEngine(_ rt: Runtime) throws {
        if rt.loaded { return }
        installHost(rt)

        guard let core = Self.bundleScript("drpy-core-lite.global"),
              let host = Self.bundleScript("drpy-host.global"),
              let drpy2 = Self.bundleScript("drpy2.global") else {
            throw VodJSError.engine("Bundle 里缺少 Drpy/drpy-core-lite.global.js 等引擎文件")
        }
        _ = try evaluate(rt, core, name: "core-lite")
        _ = try evaluate(rt, host, name: "host")
        _ = try evaluate(rt, drpy2, name: "drpy2")

        guard rt.context.objectForKeyedSubscript("__DRPY__")?.isObject == true else {
            throw VodJSError.engine("drpy2 没有导出 __DRPY__")
        }
        rt.loaded = true
    }

    /// 注入宿主能力。**只注入这几个**，其它一律不给（安全边界见文件头）。
    private func installHost(_ rt: Runtime) {
        let context = rt.context

        // 日志：只走 print（Console.app 可见），不写文件
        let log: @convention(block) (String, String) -> Void = { level, message in
            print("[drpy][\(level)] \(message)")
        }
        context.setObject(log, forKeyedSubscript: "__hostLog" as NSString)

        // req(url, opts) → {content, headers, statusCode}
        // drpy2 的 request() 读 res.content / res.headers，所以形态必须是这三个字段。
        let req: @convention(block) (String, JSValue?) -> JSValue = { [weak self] url, opts in
            let ctx = JSContext.current()!
            let payload = self?.performRequest(url: url, options: opts)
                ?? ["content": "", "headers": [String: String](), "statusCode": 0]
            if let value = JSValue(object: payload, in: ctx) { return value }
            return JSValue(undefinedIn: ctx)
        }
        context.setObject(req, forKeyedSubscript: "req" as NSString)

        // console / print / log 的 JS 侧包装：把任意参数拼成一行交给 __hostLog。
        // 注意 drpy2 里写了 `var print; var log;`（无初值），全局已存在时不会被清空。
        let bootstrap = """
        (function(g){
          function text(v){
            if (v === null) return 'null';
            if (v === undefined) return 'undefined';
            if (typeof v === 'object') { try { return JSON.stringify(v); } catch (e) { return String(v); } }
            return String(v);
          }
          function emit(level, args){
            var parts = [];
            for (var i = 0; i < args.length; i++) parts.push(text(args[i]));
            g.__hostLog(level, parts.join(' '));
          }
          g.console = {
            log: function(){ emit('log', arguments); },
            warn: function(){ emit('warn', arguments); },
            error: function(){ emit('error', arguments); },
            info: function(){ emit('log', arguments); },
            debug: function(){ emit('log', arguments); }
          };
          g.print = function(){ emit('print', arguments); };
          g.log = function(){ emit('log', arguments); };
        })(globalThis);
        """
        _ = try? evaluate(rt, bootstrap, name: "host-bootstrap")
    }

    private func evaluate(_ rt: Runtime, _ script: String, name: String) throws -> JSValue {
        let context = rt.context
        context.exception = nil
        let value = context.evaluateScript(script, withSourceURL: URL(string: "drpy://" + name))
        if let ex = context.exception {
            context.exception = nil
            throw VodJSError.js("\(name)：\(ex.toString() ?? "未知异常")")
        }
        guard let value else {
            throw VodJSError.js("\(name)：没有返回值")
        }
        return value
    }

    /// 调 __DRPY__ 上的方法，返回 JSON 字符串。
    private static func callDRPY(_ name: String, args: [Any], in context: JSContext) throws -> String {
        guard let fn = context.objectForKeyedSubscript("__DRPY__")?.objectForKeyedSubscript(name),
              fn.isObject else {
            throw VodJSError.engine("__DRPY__.\(name) 不存在")
        }
        context.exception = nil
        let value = fn.call(withArguments: args)
        if let ex = context.exception {
            context.exception = nil
            throw VodJSError.js("\(name)：\(ex.toString() ?? "未知异常")")
        }
        guard let value, !value.isUndefined, !value.isNull else { return "" }
        return value.toString() ?? ""
    }

    private static func bundleScript(_ name: String) -> String? {
        // Bundle 里是 folder reference：Drpy/xxx.global.js
        guard let url = Bundle.main.url(forResource: name, withExtension: "js", subdirectory: "Drpy") else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    // MARK: - JSON → 现有模型

    static func classes(fromJSON text: String, source: VodSource) throws -> [VodClass] {
        guard !text.isEmpty else { return [] }
        return try VodParser.parseClasses(Data(text.utf8), source: source)
    }

    static func items(fromJSON text: String, source: VodSource) throws -> [VodItem] {
        guard !text.isEmpty else { return [] }
        let items = try VodParser.parseList(Data(text.utf8), source: source)
        // drpy2 在没有数据时会塞一条兜底占位："无数据,防无限请求"（vod_id=no_data，图片指向上游仓库）。
        // 那不是内容，直接丢掉，避免点播 tab 里冒出一张假卡片。
        return items.filter { $0.vodId != "no_data" && $0.name != "无数据,防无限请求" }
    }

    // MARK: - 宿主 req（同步阻塞：drpy2 的 request() 本身就是同步的）

    private func performRequest(url urlString: String, options: JSValue?) -> [String: Any] {
        let raw = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host?.isEmpty == false else {
            return Self.requestFailure("只允许 http(s)：\(raw.prefix(80))")
        }

        var opts: [String: Any] = [:]
        if let options, options.isObject, let dict = options.toDictionary() as? [String: Any] {
            opts = dict
        }

        var req = URLRequest(url: url)
        // drpy 的 timeout 单位是毫秒（rule.timeout 默认 5000）
        let rawTimeout = (opts["timeout"] as? NSNumber)?.doubleValue ?? 0
        let timeout = min(max(rawTimeout > 0 ? rawTimeout / 1000 : VodJSLimits.requestTimeout, 1),
                          VodJSLimits.maxCallTimeout)
        req.timeoutInterval = timeout
        req.httpMethod = ((opts["method"] as? String) ?? "GET").uppercased()

        var headers: [String: String] = [:]
        if let given = opts["headers"] as? [String: Any] {
            for (k, v) in given { headers[k] = "\(v)" }
        }

        // drpy 把对象体放在 data 里（request() 会把 body 对象搬成 data）
        if let data = opts["data"], JSONSerialization.isValidJSONObject(data),
           let body = try? JSONSerialization.data(withJSONObject: data) {
            req.httpBody = body
            if !headers.keys.contains(where: { $0.lowercased() == "content-type" }) {
                headers["Content-Type"] = "application/json; charset=utf-8"
            }
        } else if let body = opts["body"] as? String, !body.isEmpty {
            req.httpBody = Data(body.utf8)
            if !headers.keys.contains(where: { $0.lowercased() == "content-type" }) {
                headers["Content-Type"] = "application/x-www-form-urlencoded; charset=utf-8"
            }
        }

        if !headers.keys.contains(where: { $0.lowercased() == "user-agent" }) {
            headers["User-Agent"] = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
                + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        let box = ResponseBox()
        let done = DispatchSemaphore(value: 0)
        let task = session.dataTask(with: req) { data, resp, error in
            defer { done.signal() }
            if let error {
                box.payload = Self.requestFailure("请求失败：\(error.localizedDescription)")
                return
            }
            guard let http = resp as? HTTPURLResponse else {
                box.payload = Self.requestFailure("没有收到 HTTP 响应")
                return
            }
            let body = data ?? Data()
            guard body.count <= VodJSLimits.maxResponseBytes else {
                box.payload = Self.requestFailure("响应超过 \(VodJSLimits.maxResponseBytes / 1024 / 1024) MB")
                return
            }
            var outHeaders: [String: String] = [:]
            for (k, v) in http.allHeaderFields { outHeaders["\(k)"] = "\(v)" }
            box.payload = [
                "content": Self.decodeText(body),
                "headers": outHeaders,
                "statusCode": http.statusCode,
                "url": http.url?.absoluteString ?? url.absoluteString,
            ]
        }
        task.resume()

        // 上限再多给 2 秒：别让 req 自己拖到外层超时才收尾（外层超时会作废整个 JSContext）
        if done.wait(timeout: .now() + timeout + 2) == .timedOut {
            task.cancel()
            return Self.requestFailure("请求超时（\(Int(timeout)) 秒）")
        }
        return box.payload
    }

    private final class ResponseBox {
        var payload: [String: Any] = [:]
    }

    /// 失败的响应：drpy2 的 request() 会把 content 当空串、headers 当空对象继续往下走，
    /// 所以这里保持同一形态，只多一个 error 字段方便日志排查。
    private static func requestFailure(_ reason: String) -> [String: Any] {
        return ["content": "", "headers": [String: String](), "statusCode": 0, "error": reason]
    }

    private static func decodeText(_ data: Data) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let s = String(data: data, encoding: String.Encoding(rawValue: gb)) { return s }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }
}
