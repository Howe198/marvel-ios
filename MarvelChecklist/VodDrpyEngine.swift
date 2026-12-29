import Foundation
import JavaScriptCore

/* drpy JS 规则引擎（PR-B 任务 2）：用系统 JavaScriptCore 跑 TVBox 的 drpy2 规则。
 *
 * 引擎组成（全部来自 App Bundle 的 Drpy/ 目录，**不从网络加载**）：
 *   Drpy/drpy-core-lite.global.js  MIT，hjdhnx/drpy-webpack b2e91c6，见 LICENSE-drpy-webpack.txt
 *   Drpy/drpy-host.global.js       本仓库的宿主垫片（pdfh/pdfa/pd/joinUrl/内存 local）
 *   Drpy/drpy2.global.js           MIT，同上；导出挂在 globalThis.__DRPY__
 *
 * 安全边界（PR 里同步声明）：
 *   · 只执行 **用户自己导入配置里的** 规则；规则按 HTTPS 下载到 Caches，不打进安装包；
 *   · JSContext 里只有：console / print / log / req / 规则文件本身。
 *     **没有** FileManager、UserDefaults、Archive、Bridge、WKWebView 等任何能力；
 *   · req 只放行 http(s)，拦截 loopback / 私网 / 链路本地；重定向逐跳校验；
 *     方法只允许 GET / POST / HEAD；响应边读边计数，超过 8MB 立即取消；
 *   · 单次调用限时（默认 15s，硬上限 20s）；超时作废该源的 JSContext 并重建。
 *
 * 一个必须说清的边界（H1）：JavaScriptCore **没有公开的强制中断 API**。
 * 所以超时的做法是：
 *   本调用立刻返回错误；已作废但仍运行的实例继续占用配额，直到自己结束才可重建；
 *   旧的那条 JS 线程会一直跑到它自己返回（被 req 的截止时间 / 网络超时兜住）再被回收。
 * 也就是说"超时"保护的是调用方（界面不卡）与后续调用（不会被毒化的上下文拖住），
 * 而不是"当场杀掉正在跑的 JS"。纯 JS 死循环（while(true)）仍然无法终止。
 * 评估过 WKWebView 独立进程方案：drpy2 的 request() 是同步的，WKWebView 没有同步宿主桥；
 * 用本地回环 HTTP 服务器做同步桥会引入 ATS 例外与更大的攻击面，且本环境无法验证，
 * 因此不做，只保留可验证的降级（见 README「Drpy 限制」）。
 *
 * 上下文隔离（H7）：drpy2 的 `rule` 是模块级全局单例（init 一次只能服务一个源）。
 * 这里 **按源分配 Runtime**（独立 JSContext + 串行队列），同一个源串行、不同源互不污染；
 * 最多保留 3 套（LRU），超时/删源时作废对应实例。规则对象按内容哈希缓存，单源上限 8 个。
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
        /// 当前 init 过的规则（source.id#规则内容哈希）
        var boundRuleKey: String?
        /// 规则对象缓存（per-source，按 key 存，LRU 上限 VodJSLimits.maxRuleObjects）
        var ruleObjects: [String: JSValue] = [:]
        var ruleOrder: [String] = []
        /// 当前这次调用的绝对截止时间；req 每次发起前检查，过期直接失败。
        var deadline: Date?
        /// 正在该队列上执行的调用数（0 = 空闲，可被 LRU 淘汰）。
        var busy = 0
        /// 已被淘汰 / 作废：执行完当前调用后不再复用。
        var retired = false

        init(id: Int, context: JSContext) {
            self.id = id
            self.context = context
            self.queue = DispatchQueue(label: "com.howe.marvelchecklist.drpy.runtime.\(id)")
        }

        func touchRule(_ key: String) {
            if let i = ruleOrder.firstIndex(of: key) { ruleOrder.remove(at: i) }
            ruleOrder.append(key)
            while ruleOrder.count > VodJSLimits.maxRuleObjects {
                let old = ruleOrder.removeFirst()
                ruleObjects.removeValue(forKey: old)
            }
        }
    }

    /// 跨队列传递结果的盒子（信号量保证可见性）
    private final class Box {
        var result: Result<String, Error>?
    }

    /// 一次调用的取消/超时/完成三态，保证 continuation 只 resume 一次。
    private final class Invocation {
        let box = Box()
        let started = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var cancelled = false
        private var resumed = false
        private var continuation: CheckedContinuation<String, Error>?

        func attach(_ cont: CheckedContinuation<String, Error>) {
            lock.lock()
            continuation = cont
            lock.unlock()
        }

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
            done.signal()
        }

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func resume(_ result: Result<String, Error>) {
            lock.lock()
            guard !resumed, let cont = continuation else {
                lock.unlock()
                return
            }
            resumed = true
            continuation = nil
            lock.unlock()
            cont.resume(with: result)
        }
    }

    private let stateLock = NSLock()
    /// sourceId → Runtime（按源隔离，H7）
    private var runtimes: [String: Runtime] = [:]
    /// LRU：最久未用的在数组头
    private var runtimeOrder: [String] = []
    private var runtimeSeq = 0

    private init() {}

    deinit {
        for rt in runtimes.values { rt.retired = true }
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
            case .badRuleURL, .rule, .ruleMissing, .js, .ruleTooLarge:
                return .invalid
            default:
                // .ruleDownload / .ruleHTTP / .timeout 属于网络与耗时问题，不判成规则写坏。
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
    ///   排队等待也按这个预算算：等待超过 timeout 直接返回超时，不占用调用方的 fan-out 预算（H5）。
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

    /// B2：列表接口给的 vod_id 常常只是详情页地址，选集前必须走一次 detail()。
    func detail(source: VodSource, vodId: String) async throws -> VodItem? {
        let vid = vodId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !vid.isEmpty else { return nil }
        let json = try await invoke(source: source, timeout: VodJSLimits.callTimeout, name: "detail") { ctx in
            try Self.callDRPY("detail", args: [vid], in: ctx)
        }
        return try Self.items(fromJSON: json, source: source).first
    }

    /// B2：detail 里的集地址可能还需要 play() 才能变成直链。
    /// 返回 drpy2 的 JSON：`{"parse":1,"url":"https://…/1.m3u8","flag":"线路"}`。
    func play(source: VodSource, flag: String, id: String, flags: [String] = []) async throws -> String {
        let rawId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawId.isEmpty else { throw VodJSError.unsupported("播放地址是空的") }
        return try await invoke(source: source, timeout: VodJSLimits.callTimeout, name: "play") { ctx in
            try Self.callDRPY("play", args: [flag, rawId, flags], in: ctx)
        }
    }

    /// 删源 / 改规则后清理对应上下文，避免旧规则继续占内存或返回旧数据（H7）。
    func forget(sourceId: String) {
        stateLock.lock()
        if let rt = runtimes[sourceId] { retireLocked(rt, sourceId: sourceId) }
        stateLock.unlock()
    }

    func forgetAll() {
        stateLock.lock()
        for (sourceId, rt) in Array(runtimes) { retireLocked(rt, sourceId: sourceId) }
        stateLock.unlock()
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
            VodJSRuleCache.shared.noteStale(sourceName: source.name)
        }

        // 规则对象缓存的 key 用**内容**哈希而不是 URL：TTL 到期重新下载后若规则文件变了，
        // 同一 URL 也要重新编译，不能拿旧的 rule 对象继续跑。
        let key = source.id + "#" + VodJSRuleCache.key(for: rule.text)
        let rt = try runtime(for: source.id)
        let limit = min(max(1, timeout), VodJSLimits.maxCallTimeout)
        let inv = Invocation()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
                inv.attach(cont)
                start(rt: rt,
                      inv: inv,
                      ruleText: rule.text,
                      key: key,
                      limit: limit,
                      source: source,
                      name: name,
                      call: call)
            }
        } onCancel: {
            // H8：取消要传到等待者，并作废这个源的上下文，避免后台继续跑旧调用。
            inv.cancel()
            self.discard(rt, sourceId: source.id)
        }
    }

    /// 启一次执行 + 启一个看门狗。看门狗只做三件事：取消、排队超时、执行超时。
    private func start(rt: Runtime,
                       inv: Invocation,
                       ruleText: String,
                       key: String,
                       limit: TimeInterval,
                       source: VodSource,
                       name: String,
                       call: @escaping (JSContext) throws -> String) {
        stateLock.lock()
        guard !rt.retired, runtimes[source.id] === rt else {
            stateLock.unlock()
            inv.resume(.failure(VodJSError.engine("规则运行环境已作废，请重试")))
            return
        }
        rt.busy += 1
        stateLock.unlock()

        rt.queue.async {
            inv.started.signal()
            defer {
                self.stateLock.lock()
                rt.busy = max(0, rt.busy - 1)
                // H-a：已被作废的 runtime 保留「已过期」的 deadline，
                // 不能让僵尸 JS 在 defer 后重新拿到放行资格。
                if !rt.retired { rt.deadline = nil }
                self.stateLock.unlock()
                inv.done.signal()
            }
            guard !inv.isCancelled else {
                inv.box.result = .failure(CancellationError())
                return
            }
            self.stateLock.lock()
            guard !rt.retired else {
                self.stateLock.unlock()
                inv.box.result = .failure(VodJSError.engine("规则运行环境已作废"))
                return
            }
            rt.deadline = Date().addingTimeInterval(limit)
            self.stateLock.unlock()
            do {
                try self.prepare(rt, ruleText: ruleText, key: key)
                if inv.isCancelled {
                    inv.box.result = .failure(CancellationError())
                    return
                }
                inv.box.result = .success(try call(rt.context))
            } catch {
                inv.box.result = .failure(error)
            }
        }

        // 在后台等，避免占住调用方（通常是 MainActor 上的 async 上下文）。
        // 排队与执行各给 limit；排队超过调用方预算直接超时（H5）。
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let queueDeadline = Date().addingTimeInterval(limit)
            var started = false
            while !started {
                if inv.isCancelled {
                    inv.resume(.failure(CancellationError()))
                    return
                }
                if inv.started.wait(timeout: .now() + 0.05) == .success {
                    started = true
                    break
                }
                if Date() >= queueDeadline {
                    print("[VodDrpyEngine] 排队超过 \(Int(limit))s：\(source.name) op=\(name)")
                    // 排队超时也要作废并取消：否则排到队之后还会真的执行一次。
                    self?.discard(rt, sourceId: source.id)
                    inv.resume(.failure(VodJSError.timeout(
                        "JS 引擎排队超过 \(Int(limit)) 秒（\(source.name)）")))
                    inv.cancel()
                    return
                }
            }

            let execDeadline = Date().addingTimeInterval(limit)
            while true {
                if inv.isCancelled {
                    inv.resume(.failure(CancellationError()))
                    return
                }
                if inv.done.wait(timeout: .now() + 0.05) == .success {
                    if inv.isCancelled {
                        inv.resume(.failure(CancellationError()))
                    } else if let result = inv.box.result {
                        inv.resume(result)
                    } else {
                        inv.resume(.failure(VodJSError.js("规则执行没有返回结果")))
                    }
                    return
                }
                if Date() >= execDeadline {
                    self?.discard(rt, sourceId: source.id)
                    print("[VodDrpyEngine] 单次调用超时（\(Int(limit))s），已作废该源的 JSContext：\(source.name) op=\(name)")
                    inv.resume(.failure(VodJSError.timeout(
                        "JS 规则执行超过 \(Int(limit)) 秒（\(source.name)）")))
                    return
                }
            }
        }
    }

    // MARK: - Runtime 池（H7）

    private func runtime(for sourceId: String) throws -> Runtime {
        stateLock.lock()
        defer { stateLock.unlock() }
        if let rt = runtimes[sourceId] {
            if rt.retired {
                guard rt.busy == 0 else {
                    throw VodJSError.engine("旧规则仍在执行；已阻止重复启动，请稍后或重启 App")
                }
                retireLocked(rt, sourceId: sourceId)
            } else {
                runtimeOrder.removeAll { $0 == sourceId }
                runtimeOrder.append(sourceId)
                return rt
            }
        }

        // 只淘汰空闲实例，忙碌（含超时未返回）的实例仍占配额。
        while runtimes.count >= VodJSLimits.maxRuntimes {
            guard let victim = runtimeOrder.first(where: { runtimes[$0]?.busy == 0 }),
                  let rt = runtimes[victim] else {
                throw VodJSError.engine("JS 引擎繁忙；已限制执行实例数量，请稍后重试")
            }
            retireLocked(rt, sourceId: victim)
        }

        guard let context = JSContext() else {
            throw VodJSError.engine("无法创建 JSContext")
        }
        context.exceptionHandler = { _, exception in
            // 兜底：JS 抛出的未捕获异常统一在这里留痕（真正的错误转换在 evaluate 后检查 context.exception）
            print("[VodDrpyEngine] JS 未捕获异常：\(exception?.toString() ?? "unknown")")
        }
        runtimeSeq += 1
        let rt = Runtime(id: runtimeSeq, context: context)
        runtimes[sourceId] = rt
        runtimeOrder.append(sourceId)
        return rt
    }

    /// 作废某个源的一套运行实例。只作废"当前这套"，已经换新的不受影响。
    private func discard(_ rt: Runtime, sourceId: String) {
        stateLock.lock()
        retireLocked(rt, sourceId: sourceId)
        stateLock.unlock()
    }

    // 已作废但仍运行的实例必须占用配额；否则死循环可无限叠加线程。
    private func retireLocked(_ rt: Runtime, sourceId: String) {
        if runtimes[sourceId] === rt && rt.busy == 0 {
            runtimes.removeValue(forKey: sourceId)
            runtimeOrder.removeAll { $0 == sourceId }
        }
        rt.retired = true
        // H-a：设成过去时间而不是 nil。performRequest 对过期 deadline 一律拒绝，
        // 这样超时/取消后旧 JS 再调 req() 不会继续发请求。
        rt.deadline = .distantPast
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
            // H7：init 失败不能留下"已绑定旧规则"的假状态，下一次必须重新 init。
            rt.boundRuleKey = nil
            rt.ruleObjects.removeValue(forKey: key)
            rt.ruleOrder.removeAll { $0 == key }
            throw VodJSError.rule("init 失败：\(ex.toString() ?? "未知异常")")
        }
        rt.boundRuleKey = key
    }

    /// 规则源码 → rule 对象。按内容哈希缓存，同一个源反复调用不重复编译。
    ///
    /// 修复一（2026-12-18）根因说明：
    ///   · 旧实现把规则包进 `(function(){ <规则源码>; return rule; })()`。**这不是**根因 ——
    ///     JS 的 var/let/const 在同一个函数作用域里对后面的 return 是可见的，实测能取到。
    ///   · 真正的问题是 type=3 的兜底分支会把 `api`（drpy2 引擎，如 drpy2.min.js）当规则下载，
    ///     引擎文件里没有 rule，于是所有源统一报「规则文件没有给出 rule 对象」；
    ///     解析侧已改为只认 ext（见 VodTVBox），这里把求值失败拆成四类可区分的错误。
    ///   · 也不能**直接**在全局求值 `<规则源码>`：drpy2.global.js 顶层有 `let rule = {}`，
    ///     全局再声明 `var rule` 会抛 "Identifier 'rule' has already been declared"
    ///     （tools/check-drpy.mjs 有回归用例钉住）。所以保留函数作用域，
    ///     但先把上一次的 rule 清空，再同时支持 var/let/const、裸赋值与 globalThis.rule 四种写法。
    private func ruleObject(_ rt: Runtime, ruleText: String, key: String) throws -> JSValue {
        if let cached = rt.ruleObjects[key] {
            rt.touchRule(key)
            return cached
        }
        let context = rt.context
        // 1) 清掉上一次的 rule（全局词法绑定 + globalThis 属性）：
        //    规则文件如果没有给出 rule，不能把上一次的规则对象当成这次的结果。
        context.exception = nil
        _ = context.evaluateScript("try { rule = undefined; } catch (e) {}\n"
                                   + "try { globalThis.rule = undefined; } catch (e) {}",
                                   withSourceURL: URL(string: "drpy://rule-reset"))
        if let ex = context.exception {
            context.exception = nil
            throw VodJSError.js("规则求值前清理出错：\(ex.toString() ?? "未知异常")")
        }

        // 2) 在函数作用域里执行规则源码，再按「局部绑定 → globalThis.rule」的顺序取。
        let script = """
        (function(){
        \(ruleText)
        ;if (typeof rule !== "undefined" && rule !== null) return rule;
        var g = (typeof globalThis !== "undefined") ? globalThis : this;
        if (typeof g.rule !== "undefined" && g.rule !== null) return g.rule;
        return null;
        })()
        """
        let value = try evaluate(rt, script, name: "rule")
        guard value.isObject else {
            throw VodJSError.ruleMissing("需要 var rule = {...} 或 globalThis.rule = {...}")
        }
        rt.ruleObjects[key] = value
        rt.touchRule(key)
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
        // L1：不碰 JSContext.current()（返回可选，强解包会崩）；直接返回 NSDictionary 交给桥接。
        let req: @convention(block) (String, JSValue?) -> NSDictionary = { [weak self, weak rt] url, opts in
            let payload = self?.performRequest(rt: rt, url: url, options: opts)
                ?? Self.requestFailure("宿主 req 不可用")
            return payload as NSDictionary
        }
        context.setObject(req, forKeyedSubscript: "req" as NSString)

        // console / print / log 的 JS 侧包装：把任意参数拼成一行交给 __hostLog。
        // 注意 drpy2 里写了 `var print; var log;`（无初值），全局已存在时不会被清空。
        // 没有 setTimeout / setInterval：JavaScriptCore 没有事件循环，明确不提供（L4）。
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

    private func performRequest(rt: Runtime?, url urlString: String, options: JSValue?) -> [String: Any] {
        let raw = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw) else {
            return Self.requestFailure("地址不合法：\(raw.prefix(80))")
        }
        if let reason = VodNetGuard.rejection(for: url, requireHTTPS: false) {
            return Self.requestFailure(reason)
        }
        // H-a：没有活动 runtime、已作废、或 deadline 已过，一律拒绝。
        // 旧实现 rt/deadline 为 nil 时直接放行，僵尸 JS 会无限发请求。
        guard let rt else {
            return Self.requestFailure("规则上下文已失效")
        }
        stateLock.lock()
        let retired = rt.retired
        let deadline = rt.deadline
        stateLock.unlock()
        guard !retired, let deadline, Date() < deadline else {
            return Self.requestFailure("规则上下文已失效或执行已超时")
        }
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0.05 else {
            return Self.requestFailure("规则执行已到截止时间")
        }

        var opts: [String: Any] = [:]
        if let options, options.isObject, let dict = options.toDictionary() as? [String: Any] {
            opts = dict
        }

        // H2：方法只允许 GET / POST / HEAD，别的一律拒绝。
        let method = ((opts["method"] as? String) ?? "GET").uppercased()
        guard ["GET", "POST", "HEAD"].contains(method) else {
            return Self.requestFailure("不允许的请求方法：\(method)")
        }

        var req = URLRequest(url: url)
        // drpy 的 timeout 单位是毫秒（rule.timeout 默认 5000）
        let rawTimeout = (opts["timeout"] as? NSNumber)?.doubleValue ?? 0
        let configured = min(max(rawTimeout > 0 ? rawTimeout / 1000 : VodJSLimits.requestTimeout, 1),
                             VodJSLimits.maxCallTimeout)
        // H-a：请求超时不能超过本次 JS 调用剩余预算，否则外层已判超时、底层还在拉。
        let timeout = min(configured, max(0.2, remaining))
        req.httpMethod = method

        // H2：限制头数量与长度，并剔掉由 URLSession 自己管理的头。
        var headers: [String: String] = [:]
        if let given = opts["headers"] as? [String: Any] {
            let blocked: Set<String> = ["host", "content-length", "transfer-encoding", "connection"]
            for (k, v) in given {
                guard headers.count < 32 else { break }
                let key = k.trimmingCharacters(in: .whitespacesAndNewlines)
                let value = "\(v)"
                guard !key.isEmpty, key.count <= 128, value.count <= 4096 else { continue }
                guard !blocked.contains(key.lowercased()) else { continue }
                headers[key] = value
            }
        }

        // drpy 把对象体放在 data 里（request() 会把 body 对象搬成 data）
        if let data = opts["data"], JSONSerialization.isValidJSONObject(data),
           let body = try? JSONSerialization.data(withJSONObject: data),
           body.count <= 1024 * 1024 {
            req.httpBody = body
            if !headers.keys.contains(where: { $0.lowercased() == "content-type" }) {
                headers["Content-Type"] = "application/json; charset=utf-8"
            }
        } else if let body = opts["body"] as? String, !body.isEmpty, body.utf8.count <= 1024 * 1024 {
            req.httpBody = Data(body.utf8)
            if !headers.keys.contains(where: { $0.lowercased() == "content-type" }) {
                headers["Content-Type"] = "application/x-www-form-urlencoded; charset=utf-8"
            }
        }

        if method != "GET", req.httpBody == nil, headers["Content-Type"] == nil {
            headers["Content-Type"] = "application/x-www-form-urlencoded; charset=utf-8"
        }
        if !headers.keys.contains(where: { $0.lowercased() == "user-agent" }) {
            headers["User-Agent"] = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
                + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        let box = ResponseBox()
        let done = DispatchSemaphore(value: 0)
        let fetchTask = Task.detached {
            do {
                let resp = try await VodHTTP.fetch(req,
                                                   timeout: timeout,
                                                   maxBytes: VodJSLimits.maxResponseBytes,
                                                   requireHTTPS: false)
                var outHeaders: [String: String] = [:]
                for (k, v) in resp.http.allHeaderFields { outHeaders["\(k)"] = "\(v)" }
                box.payload = [
                    "content": Self.decodeText(resp.data),
                    "headers": outHeaders,
                    "statusCode": resp.http.statusCode,
                    "url": resp.http.url?.absoluteString ?? url.absoluteString,
                ]
            } catch let e as VodHTTPError {
                switch e {
                case .tooLarge(let bytes):
                    box.payload = Self.requestFailure("响应超过 \(bytes / 1024 / 1024) MB")
                case .cancelled:
                    box.payload = Self.requestFailure("请求已取消")
                default:
                    box.payload = Self.requestFailure(e.localizedDescription)
                }
            } catch {
                box.payload = Self.requestFailure("请求失败：\(error.localizedDescription)")
            }
            done.signal()
        }

        // 上限再多给 2 秒：别让 req 自己拖到外层超时才收尾（外层超时会作废整个 JSContext）。
        // 等待超时要把底层 fetch 一起取消，否则僵尸 JS 的请求还会继续跑。
        if done.wait(timeout: .now() + timeout + 2) == .timedOut {
            fetchTask.cancel()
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
