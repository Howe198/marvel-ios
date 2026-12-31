import Foundation
import Combine

/* 点播源（MacCMS 标准接口）客户端与本地源配置。
 *
 * 版权与来源口径（第四批硬约束）：
 *   · App **不内置任何源地址、源名单**；源由用户自己在「我的 → 点播源」里添加。
 *   · 代码、示例、测试数据里只出现假域名（example.test / invalid），不出现真实源。
 *   · 源配置只存本机 UserDefaults，键 `native_vod_sources_v1`；**不进存档导出/导入**。
 */

// MARK: - 源配置

enum VodStatus: String, Codable {
    case unknown, checking, ok, unreachable, invalid

    /// F1：未知 rawValue 不 throw，降级为 .unknown，避免一个新状态把整份配置判死。
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = VodStatus(rawValue: raw) ?? .unknown
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    var text: String {
        switch self {
        case .unknown: return "未检测"
        case .checking: return "检测中"
        case .ok: return "可用"
        case .unreachable: return "连不上"
        case .invalid: return "格式不对"
        }
    }
}

enum VodSourceOrigin: String, Codable {
    case manual
    case subscription

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = VodSourceOrigin(rawValue: raw) ?? .manual
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    var text: String { self == .subscription ? "订阅" : "手动" }
}

/// 源类型：MacCMS JSON 接口 / TVBox type=3 的 .js 规则源。
/// JS 源由 VodDrpyEngine（PR-B）在本机 JavaScriptCore 里执行规则，口径见该文件头注释。
enum VodSourceKind: String, Codable {
    case maccms
    case js

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = VodSourceKind(rawValue: raw) ?? .maccms
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    var text: String { self == .js ? "JS 源" : "MacCMS" }
}

/// 点播渠道：常规 / TVBox。两个渠道的源、影片与播放线路完全隔离，不串、不合并。
/// 分类口径（全 App 共用这一套）：
///   · 常规 = 手动添加（+）、源清单导入、订阅同步进来的源；
///   · TVBox = TVBox 配置导入进来的源（type=1 MacCMS 与 type=3 JS 规则源）。
/// 缺省 .regular：旧 JSON 没有这个字段也能解出来，旧源一律按常规归类，不猜、不删。
enum VodChannel: String, Codable, CaseIterable, Identifiable {
    case regular
    case tvbox

    var id: String { rawValue }
    var title: String { self == .tvbox ? "TVBox" : "常规" }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = VodChannel(rawValue: raw) ?? .regular
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

struct VodSource: Identifiable, Codable, Equatable {
    let id: String
    var name: String
    /// 接口基地址：通常是 .../api.php/provide/vod/ 或 .../apijson.php
    var base: String
    var status: VodStatus
    /// 上次检测时间（ms）；未检测为 nil
    var checkedAt: Int?
    /// 来源：手动添加 / 订阅同步。缺省 .manual（旧 JSON 没有这个字段也能解出来）。
    var origin: VodSourceOrigin
    /// 来源渠道：常规 / TVBox。缺省 .regular（旧 JSON 没有这个字段也能解出来）。
    var channel: VodChannel
    /// 是否启用。缺省 true。停用只影响查询与计数，不删除源。
    var isEnabled: Bool
    /// 停用原因（例如「清单已移除」）；启用时为 nil。
    var disabledReason: String?
    /// 源类型。缺省 .maccms（旧 JSON 没有这个字段也能解出来）。
    var kind: VodSourceKind
    /// JS 规则地址（.js）；MacCMS 源为 nil。
    var jsRule: String?
    /// JS 引擎地址（TVBox 的 api 指向 drpy 引擎时才有）；本地 .js 规则形态为 nil。
    var jsEngine: String?

    init(id: String = UUID().uuidString, name: String, base: String,
         status: VodStatus = .unknown, checkedAt: Int? = nil,
         origin: VodSourceOrigin = .manual, channel: VodChannel = .regular,
         isEnabled: Bool = true,
         disabledReason: String? = nil, kind: VodSourceKind = .maccms,
         jsRule: String? = nil, jsEngine: String? = nil) {
        self.id = id
        self.name = name
        self.base = base
        self.status = status
        self.checkedAt = checkedAt
        self.origin = origin
        self.channel = channel
        self.isEnabled = isEnabled
        self.disabledReason = disabledReason
        self.kind = kind
        self.jsRule = jsRule
        self.jsEngine = jsEngine
    }

    /// 向后兼容：旧 JSON 只有 id / name / base / status / checkedAt，
    /// 新增字段一律 decodeIfPresent + 缺省值，不靠换 storageKey 做迁移。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        base = try c.decode(String.self, forKey: .base)
        status = try c.decodeIfPresent(VodStatus.self, forKey: .status) ?? .unknown
        checkedAt = try c.decodeIfPresent(Int.self, forKey: .checkedAt)
        origin = try c.decodeIfPresent(VodSourceOrigin.self, forKey: .origin) ?? .manual
        // 旧数据没有渠道字段 → 常规（不猜、不删）。
        channel = try c.decodeIfPresent(VodChannel.self, forKey: .channel) ?? .regular
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        disabledReason = try c.decodeIfPresent(String.self, forKey: .disabledReason)
        kind = try c.decodeIfPresent(VodSourceKind.self, forKey: .kind) ?? .maccms
        jsRule = try c.decodeIfPresent(String.self, forKey: .jsRule)
        jsEngine = try c.decodeIfPresent(String.self, forKey: .jsEngine)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, base, status, checkedAt, origin, channel, isEnabled, disabledReason
        case kind, jsRule, jsEngine
    }
}

/// 源配置的本地存储。**不要**把这个键加进 Archive：源不进存档互通。
/// M4：UI 只在主线程读写；写盘失败回滚内存并给 lastWriteError，界面如实提示。
@MainActor
final class VodSourceStore: ObservableObject {
    static let shared = VodSourceStore()
    static let storageKey = "native_vod_sources_v1"

    @Published private(set) var sources: [VodSource] = []
    /// 最近一次写盘失败的提示；成功后清空。
    @Published private(set) var lastWriteError: String?
    /// F1：配置损坏时暂停写盘并报错。
    @Published private(set) var loadError: String?
    @Published private(set) var storageBlocked = false

    // 设备备份：不恢复旧订阅依赖、不覆盖现有同地址源、不检测或执行规则。
    func mergeDeviceBackup(_ incoming: [VodSource]) -> Bool {
        guard !storageBlocked else { return false }
        let old = sources
        for source in incoming {
            let key = VodImport.normalize(source.base)
            guard !sources.contains(where: { VodImport.normalize($0.base) == key }) else { continue }
            let id = sources.contains(where: { $0.id == source.id }) ? UUID().uuidString : source.id
            sources.append(VodSource(id: id, name: source.name, base: source.base,
                                     origin: .manual, channel: source.channel,
                                     isEnabled: source.isEnabled, disabledReason: source.disabledReason,
                                     kind: source.kind, jsRule: source.jsRule, jsEngine: source.jsEngine))
        }
        guard saveVerified() else { sources = old; return false }
        didMutate(id: nil)
        return true
    }

    /// 查询与计数只认启用的源；管理列表仍用全量 sources（要能看到被停用的源）。
    var activeSources: [VodSource] { sources.filter { $0.isEnabled } }

    /// 管理列表按渠道过滤（含停用源）。
    func sources(in channel: VodChannel) -> [VodSource] {
        sources.filter { $0.channel == channel }
    }

    /// 查询按渠道过滤（只认启用的源）。点播页/详情/搜索必须先过这一层，
    /// 绝不把两个渠道的源放进同一次合并或搜索。
    func activeSources(in channel: VodChannel) -> [VodSource] {
        sources.filter { $0.channel == channel && $0.isEnabled }
    }

    private init() { load() }

    /// Import explicit shared TVBox preview only as disabled manual drafts.
    /// No probe, no network, no changes to existing sources, atomic save/rollback.
    func importSharedTVBoxDrafts(_ entries: [VodImport.Entry]) -> (added: Int, duplicate: Int)? {
        guard !storageBlocked, entries.count <= 500,
              entries.allSatisfy({ VodTVBox.isSafeSharedAPI($0.base)
                && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && $0.name.count <= 100 }) else { return nil }
        let snapshot = sources
        var seen = Set(sources.map { VodImport.normalize($0.base) })
        for source in sources {
            if let rule = source.jsRule { seen.insert(VodImport.normalize(rule)) }
        }
        var added = 0
        var duplicate = 0
        for entry in entries {
            guard seen.insert(VodImport.normalize(entry.base)).inserted else {
                duplicate += 1
                continue
            }
            sources.append(VodSource(name: entry.name, base: entry.base, origin: .manual,
                                     channel: .tvbox, isEnabled: false,
                                     disabledReason: "统一订阅待手动启用"))
            added += 1
        }
        if added == 0 { return (0, duplicate) }
        guard saveVerified() else {
            sources = snapshot
            lastWriteError = "TVBox 草稿保存失败，已回滚"
            return nil
        }
        lastWriteError = nil
        didMutate(id: nil)
        return (added, duplicate)
    }

    func source(id: String) -> VodSource? {
        sources.first { $0.id == id }
    }

    @discardableResult
    func add(name: String, base: String, channel: VodChannel = .regular) -> VodSource {
        let s = VodSource(name: name, base: base, channel: channel)
        let snapshot = sources
        sources.append(s)
        guard saveVerified() else {
            sources = snapshot
            lastWriteError = "新增源保存失败，已回滚"
            return s
        }
        lastWriteError = nil
        didMutate(id: nil)
        return s
    }

    /// 导入 TVBox 的 .js 规则源：PR-B 起直接启用（引擎已接入）。渠道固定 TVBox。
    /// 只增不减；去重由调用方（VodTVBox）按 jsRule 完成。
    @discardableResult
    func addJS(name: String, engine: String?, rule: String) -> VodSource {
        let s = VodSource(name: name, base: rule, status: .unknown,
                          origin: .manual, channel: .tvbox, isEnabled: true,
                          disabledReason: nil, kind: .js,
                          jsRule: rule, jsEngine: engine)
        let snapshot = sources
        sources.append(s)
        guard saveVerified() else {
            sources = snapshot
            lastWriteError = "新增 JS 源保存失败，已回滚"
            return s
        }
        lastWriteError = nil
        didMutate(id: nil)
        return s
    }

    /// M2：重新导入同一份 TVBox 配置时，已存在的 JS 源要刷新名称 / 引擎 / 状态，
    /// 而不是当成重复跳过（规则缓存由调用方 invalidate）。渠道一律归 TVBox。
    /// 而不是当成重复跳过（规则缓存由调用方 invalidate）。
    /// 修复一（存量数据）：旧版本可能把 api（引擎地址）当规则地址存进 jsRule；
    /// 重新导入时按「规则地址相同」或「同名 + 存的地址就是引擎地址」命中并补正 ext，
    /// 不产生重复源，也不删用户手动源。
    @discardableResult
    func upsertJS(name: String, engine: String?, rule: String) -> (source: VodSource, added: Bool) {
        let key = VodImport.normalize(rule)
        var hit = sources.firstIndex(where: {
            $0.kind == .js && VodImport.normalize($0.jsRule ?? $0.base) == key
        })
        if hit == nil, let engine, !engine.isEmpty {
            let engineKey = VodImport.normalize(engine)
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            hit = sources.firstIndex(where: { s in
                guard s.kind == .js else { return false }
                guard s.name.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedName else {
                    return false
                }
                let stored = VodImport.normalize(s.jsRule ?? s.base)
                return stored == engineKey || VodImport.normalize(s.base) == engineKey
            })
        }
        if let i = hit {
            let snapshot = sources
            if !name.isEmpty { sources[i].name = name }
            sources[i].base = rule
            sources[i].jsRule = rule
            sources[i].jsEngine = engine
            sources[i].channel = .tvbox
            sources[i].status = .unknown
            sources[i].checkedAt = nil
            guard saveVerified() else {
                sources = snapshot
                lastWriteError = "更新 JS 源保存失败，已回滚"
                return (sources[i], false)
            }
            lastWriteError = nil
            let id = sources[i].id
            didMutate(id: id)
            return (sources[i], false)
        }
        return (addJS(name: name, engine: engine, rule: rule), true)
    }

    /// MacCMS 源导入的统一入口（源清单 / 订阅 / TVBox 共用）。
    /// - 命中已有源（归一化 URL 相同，或同名）时只改渠道归属（移到对应列表），
    ///   不改地址、不改状态 —— 旧源一个不丢，也不拿新配置覆盖用户已有的地址。
    /// - 未命中才新增。
    /// - channel 由调用方决定：TVBox 配置导入 → .tvbox；源清单 / 订阅 → .regular。
    @discardableResult
    func upsertMacCMS(name: String, base: String,
                      channel: VodChannel) -> (source: VodSource, added: Bool) {
        let key = VodImport.normalize(base)
        let nameKey = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let i = sources.firstIndex(where: { s in
            if VodImport.normalize(s.base) == key { return true }
            // JS 源的规则地址也是它的地址；源清单里出现同一条规则时同样归到对应渠道。
            if let rule = s.jsRule, VodImport.normalize(rule) == key { return true }
            guard !nameKey.isEmpty else { return false }
            return s.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == nameKey
        }) {
            guard sources[i].channel != channel else { return (sources[i], false) }
            let snapshot = sources
            sources[i].channel = channel
            guard saveVerified() else {
                sources = snapshot
                lastWriteError = "更新源渠道保存失败，已回滚"
                return (sources[i], false)
            }
            lastWriteError = nil
            didMutate(id: nil)
            return (sources[i], false)
        }
        return (add(name: name, base: base, channel: channel), true)
    }

    func update(id: String, name: String, base: String) {
        guard let i = sources.firstIndex(where: { $0.id == id }) else { return }
        let snapshot = sources
        let oldRule = sources[i].jsRule
        sources[i].name = name
        sources[i].base = base
        // M5：JS 源也允许编辑；编辑的就是规则地址，base 与 jsRule 必须同步。
        if sources[i].kind == .js { sources[i].jsRule = base }
        // 地址变了，旧状态不再可信；由调用方重新检测
        sources[i].status = .unknown
        sources[i].checkedAt = nil
        guard saveVerified() else {
            sources = snapshot
            lastWriteError = "编辑源保存失败，已回滚"
            return
        }
        lastWriteError = nil
        if sources[i].kind == .js {
            var rules: [String] = [base]
            if let oldRule, oldRule != base { rules.append(oldRule) }
            VodJSRuleCache.shared.invalidate(ruleURLs: rules)
        }
        didMutate(id: id)
    }

    func remove(id: String) {
        let snapshot = sources
        let rule = sources.first(where: { $0.id == id })?.jsRule
        sources.removeAll { $0.id == id }
        guard saveVerified() else {
            sources = snapshot
            lastWriteError = "删除源失败，已回滚"
            return
        }
        lastWriteError = nil
        // L3：删源时把对应规则缓存一起清掉，避免 Caches 里留下孤儿文件。
        if let rule, !rule.isEmpty {
            VodJSRuleCache.shared.invalidate(ruleURLs: [rule])
        }
        didMutate(id: id)
    }

    /// 由订阅同步来的源数量（含被「清单已移除」停用的）。
    /// 清空订阅 / 一键删除的确认文案都用这个数，和实际会删的集合保持一致。
    var subscriptionSourceCount: Int { sources.filter { $0.origin == .subscription }.count }

    /// 一键删除全部订阅源：只删 origin == .subscription。
    /// 手动源、已转手动的源、TVBox 渠道源一律不动（它们的 origin 都是 .manual）。
    /// 走 saveVerified() 的保存路径；失败整体回滚，绝不删一半。
    /// - 返回 nil 表示保存失败并已回滚；否则返回实际删除的数量。
    @discardableResult
    func deleteSubscriptionSources() -> Int? {
        let targets = sources.filter { $0.origin == .subscription }
        guard !targets.isEmpty else { return 0 }
        let snapshot = sources
        sources.removeAll { $0.origin == .subscription }
        guard saveVerified() else {
            sources = snapshot
            lastWriteError = "删除订阅源保存失败，已回滚"
            return nil
        }
        lastWriteError = nil
        // 与 remove(id:) 一致：清掉这些源的规则缓存和 JSContext，别在 Caches / 内存里留孤儿。
        let rules = targets.compactMap { $0.jsRule }.filter { !$0.isEmpty }
        if !rules.isEmpty { VodJSRuleCache.shared.invalidate(ruleURLs: rules) }
        for s in targets { VodDrpyEngine.shared.forget(sourceId: s.id) }
        didMutate(id: nil)
        return targets.count
    }

    /// 源变化后：清跨源结果缓存（M6），并作废这个源的 JSContext / 规则对象（H7）。
    private func didMutate(id: String?) {
        VodClient.shared.invalidateSourceCaches()
        if let id { VodDrpyEngine.shared.forget(sourceId: id) }
    }

    /// 修复三（存量数据）：重新导入配置时，把明显是「配置 / 规则 / 页面链接」的 MacCMS 源
    /// 标记为无效并停用（不是删除）。只动 github / raw / .json / .js 这类地址，
    /// 不碰用户手动添加的正常接口源。
    static let misimportReason = "导入分类错误（配置文件 / 规则 / 页面链接，不是点播接口）"

    @discardableResult
    func disableMisimportedLinks() -> Int {
        var changed = 0
        let snapshot = sources
        for i in sources.indices where sources[i].kind == .maccms {
            guard VodTVBox.isLinkLike(sources[i].base) else { continue }
            if sources[i].isEnabled || sources[i].disabledReason != Self.misimportReason {
                sources[i].isEnabled = false
                sources[i].disabledReason = Self.misimportReason
                sources[i].status = .invalid
                changed += 1
            }
        }
        guard changed > 0 else { return 0 }
        guard saveVerified() else {
            sources = snapshot
            lastWriteError = "标记误导入源失败，已回滚"
            return 0
        }
        lastWriteError = nil
        didMutate(id: nil)
        return changed
    }

    func setStatus(id: String, status: VodStatus) {
        guard let i = sources.firstIndex(where: { $0.id == id }) else { return }
        let snapshot = sources
        sources[i].status = status
        if status != .checking {
            sources[i].checkedAt = Int(Date().timeIntervalSince1970 * 1000)
        }
        if !saveVerified() {
            sources = snapshot
            lastWriteError = "保存检测状态失败，已回滚"
        } else {
            lastWriteError = nil
        }
    }

    /// 启停一个源。停用不删除；恢复启用时清空停用原因。
    func setEnabled(id: String, enabled: Bool, reason: String? = nil) {
        guard let i = sources.firstIndex(where: { $0.id == id }) else { return }
        let snapshot = sources
        sources[i].isEnabled = enabled
        sources[i].disabledReason = enabled ? nil : reason
        guard saveVerified() else {
            sources = snapshot
            lastWriteError = "启停源保存失败，已回滚"
            return
        }
        lastWriteError = nil
        didMutate(id: id)
    }

    /// 把订阅源转为手动源：此后清单同步再也管不到它（mergeSubscription 只动订阅源）。
    /// 被「清单已移除」停用的源同时恢复启用——否则转完还是灰的，等于没转。
    /// name / base / status / checkedAt 一律不动，走 saveVerified() 写盘后读回校验。
    func convertToManual(id: String) {
        guard let i = sources.firstIndex(where: { $0.id == id }) else { return }
        guard sources[i].origin == .subscription else { return }
        let snapshot = sources
        sources[i].origin = .manual
        if sources[i].disabledReason == "清单已移除" {
            sources[i].isEnabled = true
            sources[i].disabledReason = nil
        }
        guard saveVerified() else {
            sources = snapshot
            lastWriteError = "转为手动源保存失败，已回滚"
            return
        }
        lastWriteError = nil
        didMutate(id: id)
    }

    /// 订阅合并：只增、只停用，永不删除。
    /// 幂等：同一份清单连跑两次，源集合与字段完全一致。
    /// - 返回 nil 表示落盘校验失败并已回滚（调用方据此记 lastError）。
    @discardableResult
    func mergeSubscription(entries: [VodImport.Entry]) -> (added: Int, updated: Int, disabled: Int)? {
        let snapshot = sources
        var merged = sources

        var indexByKey: [String: Int] = [:]
        for (i, s) in merged.enumerated() {
            let k = VodImport.normalize(s.base)
            if indexByKey[k] == nil { indexByKey[k] = i }
        }

        var seen = Set<String>()
        var added = 0
        var updated = 0
        for e in entries {
            let k = VodImport.normalize(e.base)
            seen.insert(k)
            if let i = indexByKey[k] {
                // 清单同步命中的源一律归「常规」渠道（含此前由 TVBox 导入的同地址源）。
                merged[i].channel = .regular
                // 手动源永远不动；订阅源以清单为准。
                guard merged[i].origin == .subscription else { continue }
                if merged[i].name != e.name { merged[i].name = e.name }
                if !merged[i].isEnabled || merged[i].disabledReason != nil {
                    merged[i].isEnabled = true
                    merged[i].disabledReason = nil
                    updated += 1
                }
            } else {
                merged.append(VodSource(name: e.name, base: e.base,
                                        status: .unknown, checkedAt: nil,
                                        origin: .subscription, channel: .regular,
                                        isEnabled: true))
                indexByKey[k] = merged.count - 1
                added += 1
            }
        }

        // 清单里没有的订阅源：停用不删，状态不动。
        var disabled = 0
        for i in merged.indices where merged[i].origin == .subscription {
            let k = VodImport.normalize(merged[i].base)
            if !seen.contains(k) && merged[i].isEnabled {
                merged[i].isEnabled = false
                merged[i].disabledReason = "清单已移除"
                disabled += 1
            }
        }

        sources = merged
        guard saveVerified() else {
            sources = snapshot
            lastWriteError = "订阅合并保存失败，已回滚"
            return nil
        }
        lastWriteError = nil
        didMutate(id: nil)
        return (added, updated, disabled)
    }

    private func load() {
        guard let raw = UserDefaults.standard.data(forKey: Self.storageKey) else { return }
        let decoded = StorageRepair.lossyArray(VodSource.self, from: raw)
        if decoded.fatal {
            let backup = StorageRepair.quarantine(key: Self.storageKey, raw: raw)
            storageBlocked = true
            loadError = "本机点播源配置损坏，已暂停写入以免覆盖。"
                + (backup.map { "原始数据备份在 \($0)。" } ?? "备份失败，请先不要操作。")
            return
        }
        let list = decoded.items
        storageBlocked = false
        if decoded.dropped > 0 {
            _ = StorageRepair.quarantine(key: Self.storageKey, raw: raw)
            loadError = "有 \(decoded.dropped) 个点播源损坏，已跳过；原始数据已隔离备份。"
        } else {
            loadError = nil
        }
        // 上次退出时卡在「检测中」的，重启后复位为未检测，避免永远转圈。
        var migrated = false
        sources = list.map { s in
            var c = s
            if c.status == .checking { c.status = .unknown }
            // 修复一（存量数据）：JS 源的 base 与 jsRule 必须是同一个规则地址。
            // 旧数据可能只存了 base（jsRule 为 nil），这里补齐；两边不一致时以 jsRule 为准。
            if c.kind == .js {
                let rule = (c.jsRule ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if rule.isEmpty, !c.base.isEmpty {
                    c.jsRule = c.base
                    migrated = true
                } else if !rule.isEmpty, c.base != rule {
                    c.base = rule
                    migrated = true
                }
            }
            // PR-B 一次性迁移：PR-A 把 JS 源导入成「JS 引擎待接入」停用态，
            // 引擎接入后自动启用并清空原因，用户不用重新导入配置。
            if c.kind == .js && c.disabledReason == "JS 引擎待接入" {
                c.isEnabled = true
                c.disabledReason = nil
                migrated = true
            }
            return c
        }
        if migrated {
            saveVerified()
            print("[VodSourceStore] 已启用 PR-A 导入的 JS 规则源（引擎已接入）")
        }
    }

    private func save() {
        guard !storageBlocked else { return }
        saveVerified()
    }

    func retryLoad() {
        storageBlocked = false
        loadError = nil
        load()
    }

    func discardCorruptData() {
        StorageRepair.discardCorrupt(key: Self.storageKey)
        sources = []
        storageBlocked = false
        loadError = nil
        lastWriteError = nil
    }

    /// 局部损坏只是警告（可写）；用户确认后收起提示，不删数据。
    func clearLoadWarning() {
        if !storageBlocked { loadError = nil }
    }

    /// 写盘后读回校验：重读 UserDefaults 与内存逐项比对，不一致就回滚到写前快照。
    @discardableResult
    private func saveVerified() -> Bool {
        // F1：损坏数据未处理前，任何路径都不许写盘。
        guard !storageBlocked else { return false }
        guard let raw = try? JSONEncoder().encode(sources) else { return false }
        let old = UserDefaults.standard.data(forKey: Self.storageKey)
        UserDefaults.standard.set(raw, forKey: Self.storageKey)
        guard let back = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([VodSource].self, from: back),
              decoded == sources else {
            if let old {
                UserDefaults.standard.set(old, forKey: Self.storageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.storageKey)
            }
            print("[VodSourceStore] 落盘校验失败，已回滚到写前快照")
            return false
        }
        return true
    }
}

// MARK: - 订阅设置与同步

struct VodSubscriptionSettings: Codable, Equatable {
    var url: String
    var etag: String?
    var lastModified: String?
    var lastSyncedAt: Int?
    var lastError: String?

    init(url: String, etag: String?, lastModified: String?,
         lastSyncedAt: Int?, lastError: String?) {
        self.url = url
        self.etag = etag
        self.lastModified = lastModified
        self.lastSyncedAt = lastSyncedAt
        self.lastError = lastError
    }

    /// F1：字段缺省不 throw，避免以后加字段把旧设置整份判损坏。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        etag = try c.decodeIfPresent(String.self, forKey: .etag)
        lastModified = try c.decodeIfPresent(String.self, forKey: .lastModified)
        lastSyncedAt = try c.decodeIfPresent(Int.self, forKey: .lastSyncedAt)
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(url, forKey: .url)
        try c.encodeIfPresent(etag, forKey: .etag)
        try c.encodeIfPresent(lastModified, forKey: .lastModified)
        try c.encodeIfPresent(lastSyncedAt, forKey: .lastSyncedAt)
        try c.encodeIfPresent(lastError, forKey: .lastError)
    }

    private enum CodingKeys: String, CodingKey {
        case url, etag, lastModified, lastSyncedAt, lastError
    }
}

/* 订阅链接指向的清单由用户自己维护；App 只按链接同步，不内置任何源地址。
 * 同步（mergeSubscription）只增、只停用，永不删除；手动源永远不被覆盖或停用。
 * 例外是用户主动「清空订阅」或「删除全部订阅源」：会删除 origin == .subscription 的源，
 * 手动源 / 已转手动 / TVBox 渠道源仍一律不动（见 VodSourceStore.deleteSubscriptionSources）。
 * 只发生在用户打开「点播源」页时（外加页面上的「立即同步」按钮），没有后台任务。 */
final class VodSubscriptionStore: ObservableObject {
    static let sharedCatalogURL = "https://raw.githubusercontent.com/Howe198/open-cinema-catalog/main/catalog.json"
    static let shared = VodSubscriptionStore()
    static let storageKey = "native_vod_subscription_v1"

    @Published private(set) var settings: VodSubscriptionSettings
    @Published private(set) var syncing = false
    /// F1：订阅设置损坏时暂停写盘并报错。
    @Published private(set) var loadError: String?
    @Published private(set) var storageBlocked = false

    private enum SyncOutcome {
        case ok(added: Int, updated: Int, disabled: Int, etag: String?, lastModified: String?)
        case notModified
        case failed(String)
    }

    private init() {
        settings = VodSubscriptionSettings(url: "", etag: nil, lastModified: nil,
                                           lastSyncedAt: nil, lastError: nil)
        load()
    }

    // MARK: 设置

    func setURL(_ raw: String) {
        settings.url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.etag = nil
        settings.lastModified = nil
        settings.lastError = nil
        save()
    }

    /// 清空 = 关闭订阅：清链接 + 删除全部由订阅同步的源（origin == .subscription）。
    /// 删除先走 VodSourceStore.deleteSubscriptionSources() 的 saveVerified 保存路径，
    /// 失败时源与链接都不动，只把错误返回给 UI；成功才把订阅设置清空。
    /// - 返回 nil 表示成功；返回字符串表示失败原因（UI 用来给状态提示）。
    @discardableResult
    @MainActor
    func clear() -> String? {
        let removed = VodSourceStore.shared.deleteSubscriptionSources()
        guard let removed else {
            return VodSourceStore.shared.lastWriteError ?? "删除订阅源失败"
        }
        settings = VodSubscriptionSettings(url: "", etag: nil, lastModified: nil, lastSyncedAt: nil, lastError: nil)
        save()
        print("[VodSubscription] 清空订阅：已删除 \(removed) 个订阅源")
        return nil
    }

    // MARK: 同步

    /// 返回 nil 表示成功（含未设置订阅链接）；返回字符串表示失败原因（不弹窗，只给状态行）。
    @MainActor
    func sync() async -> String? {
        let raw = settings.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        guard !syncing else { return nil }

        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "https",
              url.host?.isEmpty == false else {
            let msg = "远程订阅要求 HTTPS；也可以直接导入本地 JSON"
            settings.lastError = msg
            save()
            return msg
        }

        let perf = VodPerf.begin("subscription.sync", meta: "host=\(url.host ?? "-")")
        defer { VodPerf.end(perf) }
        syncing = true
        let etag = settings.etag
        let modified = settings.lastModified

        let outcome = await fetch(url: url, conditional: true,
                                  etag: etag, lastModified: modified)

        syncing = false
        switch outcome {
        case .ok(let a, let u, let d, let newTag, let newModified):
            settings.lastSyncedAt = Int(Date().timeIntervalSince1970 * 1000)
            settings.lastError = nil
            settings.url = raw
            settings.etag = newTag
            settings.lastModified = newModified
            save()
            print("[VodSubscription] 同步完成：新增 \(a) / 恢复 \(u) / 停用 \(d)")
        case .notModified:
            settings.lastSyncedAt = Int(Date().timeIntervalSince1970 * 1000)
            settings.lastError = nil
            save()
        case .failed(let msg):
            settings.lastError = msg
            save()
        }

        if case .failed(let msg) = outcome { return msg }
        return nil
    }

    @MainActor
    private func fetch(url: URL, conditional: Bool, etag: String?, lastModified: String?) async -> SyncOutcome {
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue("text/plain, application/json, */*", forHTTPHeaderField: "Accept")
        if conditional {
            if let etag, !etag.isEmpty { req.setValue(etag, forHTTPHeaderField: "If-None-Match") }
            if let lastModified, !lastModified.isEmpty { req.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since") }
        }

        do {
            // H3：边下边计数，超过 8MB 立即取消。
            let resp = try await VodHTTP.fetch(req,
                                               timeout: 20,
                                               maxBytes: VodJSLimits.maxFeedBytes,
                                               requireHTTPS: true,
                                               blockPrivateHosts: false)
            let http = resp.http
            if http.statusCode == 304 { return .notModified }
            guard (200...299).contains(http.statusCode) else {
                return .failed("清单链接返回 HTTP \(http.statusCode)")
            }
            guard let body = String(data: resp.data, encoding: .utf8)
                    ?? String(data: resp.data, encoding: .isoLatin1) else {
                return .failed("下载到的内容不是文本")
            }

            // 解析复用 VodImport，不另写解析器；同步过程不做任何网络探测。
            var importBody = body
            if url.absoluteString == Self.sharedCatalogURL {
                guard let obj = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any],
                      obj["schema"] as? Int == 1, obj["kind"] as? String == "official_web_catalog",
                      let sources = obj["sources"] as? [[String: Any]], sources.count <= 40 else {
                    return .failed("统一清单格式异常，保留现有源")
                }
                guard !sources.isEmpty else {
                    return .failed("统一清单目前无已核验授权直连点播源；原本地源保留。TVBox 订阅请在导入页查看统一索引。")
                }
                guard sources.allSatisfy({ item in
                    guard let name = item["name"] as? String, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          name.count <= 100, let raw = item["url"] as? String,
                          let u = URL(string: raw), u.scheme == "https",
                          u.host?.isEmpty == false, u.user == nil, u.password == nil, u.fragment == nil else { return false }
                    return true
                }), let data = try? JSONSerialization.data(withJSONObject: sources),
                      let text = String(data: data, encoding: .utf8) else {
                    return .failed("统一清单包含无效源，保留现有源")
                }
                importBody = text
            }
            let parsed = VodImport.parse(importBody, existing: [])
            if let err = parsed.error { return .failed(err) }
            if parsed.entries.isEmpty { return .failed("清单解析结果为空") }
            if parsed.entries.count > 200 { return .failed("清单超过 200 条，按异常处理") }

            let merged = VodSourceStore.shared.mergeSubscription(entries: parsed.entries)
            guard let merged else { return .failed("合并后落盘校验失败") }
            return .ok(added: merged.added, updated: merged.updated, disabled: merged.disabled,
                       etag: http.value(forHTTPHeaderField: "ETag"),
                       lastModified: http.value(forHTTPHeaderField: "Last-Modified"))
        } catch {
            return .failed("链接打不开：\(error.localizedDescription)")
        }
    }

    // MARK: 落盘

    private func load() {
        guard let raw = UserDefaults.standard.data(forKey: Self.storageKey) else {
            // 首次使用必须由用户自己填清单链接：App 不内置任何默认订阅地址。
            return
        }
        guard let decoded = try? JSONDecoder().decode(VodSubscriptionSettings.self, from: raw) else {
            let backup = StorageRepair.quarantine(key: Self.storageKey, raw: raw)
            storageBlocked = true
            loadError = "本机订阅设置损坏，已暂停写入以免覆盖。"
                + (backup.map { "原始数据备份在 \($0)。" } ?? "备份失败，请先不要操作。")
            return
        }
        settings = decoded
        storageBlocked = false
        loadError = nil
    }

    func retryLoad() {
        storageBlocked = false
        loadError = nil
        load()
    }

    func discardCorruptData() {
        StorageRepair.discardCorrupt(key: Self.storageKey)
        settings = VodSubscriptionSettings(url: "", etag: nil, lastModified: nil,
                                           lastSyncedAt: nil, lastError: nil)
        storageBlocked = false
        loadError = nil
    }

    private func save() {
        guard !storageBlocked else { return }
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }
}

// MARK: - 解析后的点播数据

struct VodEpisode: Identifiable, Equatable {
    let name: String
    let url: String
    var id: String { name + "|" + url }
}

struct VodLine: Identifiable, Equatable {
    /// 线路名（vod_play_from 的一段）
    let name: String
    let episodes: [VodEpisode]
    var id: String { name }
}

struct VodItem: Identifiable, Equatable {
    let sourceId: String
    let sourceName: String
    let vodId: String
    let name: String
    let year: String
    let pic: String
    let lines: [VodLine]
    /// `vod_remarks` 原文（「更新至 12 集」「全 24 集」「HD」这类）。第七批第 7 步新增，
    /// 只用于「片单剧集有新集」的提示；解析不出数字就当没更新，不猜。
    var remarks: String = ""
    /// `type_name` 原文（「电影」「连续剧」这类）。第八批第 3 步新增，只用于网格卡片那一行小字；
    /// 不少源在列表接口里不回这个字段，取不到就空着、不猜。
    var typeName: String = ""
    var id: String { sourceId + ":" + vodId }

    /// 从 `vod_remarks` 里取「第几集」：只认第一个连续数字（「更新至12集」→12、「全24集」→24）。
    /// 取不到返回 nil。
    var remarksEpisode: Int? {
        guard !remarks.isEmpty,
              let re = try? NSRegularExpression(pattern: "\\d{1,4}") else { return nil }
        let ns = remarks as NSString
        guard let m = re.firstMatch(in: remarks,
                                    range: NSRange(location: 0, length: ns.length)) else { return nil }
        return Int(ns.substring(with: m.range))
    }

    /// 这条结果「最新到第几集」：线路集数与 remarks 数字取大（源站两种写法不一致，取大才不漏）。
    var latestEpisode: Int {
        var n = lines.map { $0.episodes.count }.max() ?? 0
        if let r = remarksEpisode, r > n { n = r }
        return n
    }
}

/// 一个源的一个分类（`ac=list` 的 class 项）。
/// 同名分类跨源合并成 chip 后，靠 (sourceId, typeId) 找回各源自己的分类 id。
struct VodClass: Identifiable, Equatable {
    let sourceId: String
    let typeId: String
    let name: String
    var id: String { sourceId + ":" + typeId }
}

/// 多源查询里一个源的结果：单源失败不抛给上层，带 error 让界面如实标注。
struct VodSourceResult {
    let source: VodSource
    let items: [VodItem]
    let error: String?
}

// MARK: - 客户端

final class VodClient {
    static let shared = VodClient()

    enum VodError: LocalizedError {
        case badURL, http(Int), decoding, unsupported(String)

        var errorDescription: String? {
            switch self {
            case .badURL: return "地址不合法"
            case .http(let code): return "源站返回 HTTP \(code)"
            case .decoding: return "返回格式不对"
            case .unsupported(let msg): return msg
            }
        }
    }

    /// 间隔：与 DoubanClient 同一思路，不把源站打爆。
    /// 2026-12-11 提速：由「全局串行」改为「按 host 各 0.4s」——同源仍限速，异源可并行。
    private let gap: TimeInterval = 0.4
    private let timeout: TimeInterval = 15
    /// fan-out（searchAll）单源超时上限：死源不再按 15s 拖整排。
    private let fanoutTimeout: TimeInterval = 8
    /// 一轮 fan-out 的总墙钟预算（秒）。
    /// 51 个源、并发 8、单源 8s 时最坏要 ~51s；这里封顶 20s，
    /// 预算用尽就把还没回来的源按「超时」记进失败汇总，不再继续排队打源站。
    private let fanoutBudget: TimeInterval = 20
    /// 同时进行的源查询上限（与单源 8s 搭配：8 路并发能把 51 源压到 7 轮以内）。
    private let fanoutConcurrency = 8
    private var lastAtByHost: [String: Date] = [:]
    /// searchAll 结果缓存（5 分钟 TTL）：同一剧重复进详情不再重查全源。
    private var fanoutCache: [String: (at: Date, results: [VodSourceResult])] = [:]
    /// 失败源冷却（10 分钟）：冷却期内复用上次失败结果、不发请求，避免死源每轮拖满超时。
    /// force=true（详情页强制刷新）绕过冷却与缓存。
    private var coolUntil: [String: (until: Date, last: VodSourceResult)] = [:]
    private let lock = NSLock()

    private init() {}

    /// 拼接请求：保留基地址已有 query，再补 ac/wd/ids/at 等参数。
    /// 兼容 .../api.php/provide/vod/ 与 .../apijson.php 两种入口。
    static func makeURL(base: String, params: [String: String]) -> URL? {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = comps.host, !host.isEmpty else { return nil }
        var items = comps.queryItems ?? []
        for (k, v) in params {
            items.removeAll { $0.name == k }
            items.append(URLQueryItem(name: k, value: v))
        }
        comps.queryItems = items
        return comps.url
    }

    private func slot(host: String) async throws {
        lock.lock()
        let now = Date()
        let last = lastAtByHost[host] ?? Date.distantPast
        let wait = max(0, gap - now.timeIntervalSince(last))
        lastAtByHost[host] = now.addingTimeInterval(wait)
        lock.unlock()
        if wait > 0 {
            // H8：这里不能吞取消，否则页面退出后任务还会继续排队打源站。
            try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }

    private func get(_ url: URL, timeout override: TimeInterval? = nil) async throws -> Data {
        try Task.checkCancellation()
        try await slot(host: url.host ?? "_")
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = override ?? timeout
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                     forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        // H3：边下边计数，超过上限立即取消，不等下完再判断。
        let resp: VodHTTPResponse
        do {
            resp = try await VodHTTP.fetch(req,
                                           timeout: override ?? timeout,
                                           maxBytes: VodJSLimits.maxFeedBytes,
                                           requireHTTPS: false,
                                           blockPrivateHosts: false)
        } catch let e as VodHTTPError {
            if case .cancelled = e { throw CancellationError() }
            throw VodError.unsupported(e.localizedDescription)
        }
        guard (200...299).contains(resp.http.statusCode) else {
            throw VodError.http(resp.http.statusCode)
        }
        return resp.data
    }

    /// JS 源在 PR-B 起走 VodDrpyEngine；这里只给 MacCMS 链路用，防止把规则地址当接口请求。
    private func requireMacCMS(_ source: VodSource) throws {
        guard source.kind == .maccms else {
            throw VodError.unsupported("JS 源不走 MacCMS 接口")
        }
    }

    /// 添加/编辑时的检测：按源类型分流 —— MacCMS 发一次标准检索，JS 源跑一次规则 home()。
    func check(source: VodSource) async -> VodStatus {
        if source.kind == .js {
            return await VodDrpyEngine.shared.check(source: source)
        }
        return await check(base: source.base)
    }

    /// 添加/编辑时的检测：发一次标准检索（wd=测试），能解析出 list（空数组也算）→ 可用。
    /// 网络/HTTP 失败 → 连不上；JSON 或结构不对 → 格式不对。15 秒超时。
    func check(base: String) async -> VodStatus {
        let perf = VodPerf.begin("client.check",
                                 meta: "host=\(URL(string: base)?.host ?? "-")")
        defer { VodPerf.end(perf) }
        guard let url = Self.makeURL(base: base,
                                     params: ["ac": "detail", "wd": "测试", "pg": "1", "at": "json"]) else {
            return .invalid
        }
        do {
            let data = try await get(url)
            let probe = VodSource(name: "检测", base: base)
            _ = try VodParser.parseList(data, source: probe)
            return .ok
        } catch let e as VodError {
            if case .decoding = e { return .invalid }
            return .unreachable
        } catch {
            return .unreachable
        }
    }

    func search(source: VodSource, title: String, fanout: TimeInterval? = nil) async throws -> [VodItem] {
        try Task.checkCancellation()
        if source.kind == .js {
            return try await VodDrpyEngine.shared.search(source: source, title: title, timeout: fanout)
        }
        try requireMacCMS(source)
        guard let url = Self.makeURL(base: source.base,
                                     params: ["ac": "detail", "wd": title, "pg": "1", "at": "json"]) else {
            throw VodError.badURL
        }
        let data = try await get(url, timeout: fanout)
        return try VodParser.parseList(data, source: source)
    }

    /// 最近更新：不带 wd 取详情接口的一页（MacCMS 的 ac=detail 无筛选时按入库顺序返回）。
    /// JS 源：drpy2 没有「最近更新」环节，退化成首页分类的第一页（category(第一类, 1)）。
    func latest(source: VodSource, page: Int = 1) async throws -> [VodItem] {
        try Task.checkCancellation()
        if source.kind == .js {
            let classes = try await VodDrpyEngine.shared.classes(source: source)
            guard let first = classes.first else { return [] }
            return try await VodDrpyEngine.shared.list(source: source,
                                                       typeId: first.typeId,
                                                       page: max(1, page))
        }
        try requireMacCMS(source)
        guard let url = Self.makeURL(base: source.base,
                                     params: ["ac": "detail",
                                              "pg": String(max(1, page)), "at": "json"]) else {
            throw VodError.badURL
        }
        let data = try await get(url)
        return try VodParser.parseList(data, source: source)
    }

    /// 分类浏览：用该源自己的 type_id 取第 page 页（同名分类在不同源 id 不同，不能混用）。
    func list(source: VodSource, typeId: String, page: Int = 1) async throws -> [VodItem] {
        try Task.checkCancellation()
        if source.kind == .js {
            return try await VodDrpyEngine.shared.list(source: source,
                                                       typeId: typeId,
                                                       page: max(1, page))
        }
        try requireMacCMS(source)
        guard !typeId.isEmpty,
              let url = Self.makeURL(base: source.base,
                                     params: ["ac": "detail", "t": typeId,
                                              "pg": String(max(1, page)), "at": "json"]) else {
            throw VodError.badURL
        }
        let data = try await get(url)
        return try VodParser.parseList(data, source: source)
    }

    /// 分类清单：`ac=list` 的 class 数组。
    func classes(source: VodSource) async throws -> [VodClass] {
        try Task.checkCancellation()
        if source.kind == .js {
            return try await VodDrpyEngine.shared.classes(source: source)
        }
        try requireMacCMS(source)
        guard let url = Self.makeURL(base: source.base,
                                     params: ["ac": "list", "at": "json"]) else {
            throw VodError.badURL
        }
        let data = try await get(url)
        return try VodParser.parseClasses(data, source: source)
    }

    func detail(source: VodSource, vodId: String) async throws -> VodItem? {
        try Task.checkCancellation()
        if source.kind == .js {
            return try await VodDrpyEngine.shared.detail(source: source, vodId: vodId)
        }
        try requireMacCMS(source)
        guard !vodId.isEmpty,
              let url = Self.makeURL(base: source.base,
                                     params: ["ac": "detail", "ids": vodId, "at": "json"]) else {
            throw VodError.badURL
        }
        let data = try await get(url)
        return try VodParser.parseList(data, source: source).first
    }

    /// B2：把一个集地址解析成**可播直链**。
    /// - JS 源：调 drpy2 的 play(flag, id, flags)，只接受 `parse=1 / jx=0` 且扩展名是媒体直链；
    ///   需要外部解析接口（parse=0）的直接返回 nil，不假装能播。
    /// - MacCMS：集地址本来就是直链；不是 m3u8/mp4 等媒体扩展名就返回 nil。
    func play(source: VodSource, flag: String, id: String, flags: [String] = []) async throws -> URL? {
        try Task.checkCancellation()
        if source.kind == .js {
            let json = try await VodDrpyEngine.shared.play(source: source, flag: flag,
                                                           id: id, flags: flags)
            guard !json.isEmpty else { return nil }
            // 少数规则直接返回 URL 字符串，大多数返回 {parse,url,jx} JSON。
            if let direct = URL(string: json.trimmingCharacters(in: .whitespacesAndNewlines)),
               VodPlaybackSupport.isDirectMedia(direct) {
                return direct
            }
            guard let data = json.data(using: .utf8),
                  let rawObject = try? JSONSerialization.jsonObject(with: data),
                  let obj = rawObject as? [String: Any],
                  let raw = obj["url"] as? String,
                  let url = URL(string: raw),
                  VodPlaybackSupport.isDirectMedia(url) else {
                return nil
            }
            let parse = (obj["parse"] as? NSNumber)?.intValue ?? 1
            let jx = (obj["jx"] as? NSNumber)?.intValue ?? 0
            return (parse == 1 && jx == 0) ? url : nil
        }
        try requireMacCMS(source)
        guard let url = URL(string: id.trimmingCharacters(in: .whitespacesAndNewlines)),
              VodPlaybackSupport.isDirectMedia(url) else { return nil }
        return url
    }

    /// 源增删改后清掉跨源缓存与失败冷却（M6）：旧 base / 规则 / 类型分流的缓存不能继续用。
    func invalidateSourceCaches() {
        lock.lock()
        fanoutCache.removeAll()
        coolUntil.removeAll()
        lastAtByHost.removeAll()
        lock.unlock()
    }

    /// 逐源查询：有界并发（上限 8）+ 按 host 间隔 + 5 分钟结果缓存；
    /// 单源失败只记 error，不影响其他源；返回顺序与 sources 一致。
    /// 2026-12-11 提速：原串行 + 全局 0.4s 间隔 + 单源 15s 超时，23 源光间隔与死源等待就数十秒；
    /// 并发把墙钟压到≈最慢活源量级，缓存让重复进详情秒回。不承诺固定倍数，见验证说明。
    func searchAll(sources: [VodSource], title: String, force: Bool = false) async -> [VodSourceResult] {
        let perf = VodPerf.begin("client.searchAll",
                                 meta: "sources=\(sources.count) force=\(force)")
        // M6：缓存 key 带上源的 base / kind / 规则地址。源改过地址或从 MacCMS 改成 JS 后，
        // 不能继续命中旧结果；规则内容变化由引擎侧的内容哈希兜住。
        let sourceSig = sources
            .map { "\($0.id)|\($0.kind.rawValue)|\($0.base)|\($0.jsRule ?? "")" }
            .sorted()
            .joined(separator: ";")
        let key = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            + "|" + sourceSig
        lock.lock()
        if !force, let hit = fanoutCache[key], Date().timeIntervalSince(hit.at) < 300 {
            lock.unlock()
            VodPerf.end(perf, extra: "cache=hit results=\(hit.results.count)")
            return hit.results
        }
        let now = Date()
        var slots = [VodSourceResult?](repeating: nil, count: sources.count)
        var pending: [(Int, VodSource)] = []
        var cooled = 0
        for (i, s) in sources.enumerated() {
            if !force, let c = coolUntil[s.id], c.until > now {
                slots[i] = c.last
                cooled += 1
            } else {
                pending.append((i, s))
            }
        }
        lock.unlock()

        let deadline = Date().addingTimeInterval(fanoutBudget)
        let budgetLabel = "超时（本轮 \(Int(fanoutBudget)) 秒总预算用尽）"
        var budgetExhausted = false

        let filled: [VodSourceResult] = await withTaskGroup(of: (Int, VodSourceResult).self) { group in
            var next = 0
            for _ in 0..<min(fanoutConcurrency, pending.count) {
                let (i, s) = pending[next]; next += 1
                group.addTask { (i, await self.fanoutOne(source: s, title: title)) }
            }
            while let (i, r) = await group.next() {
                if Task.isCancelled {
                    // 页面退出 / 重新查询：停止继续 fan-out，已回来的结果还可以用。
                    group.cancelAll()
                    break
                }
                slots[i] = r
                if Date() >= deadline {
                    // 修复五：总预算用尽，取消未完成请求，剩下的源记成「超时」进失败汇总。
                    budgetExhausted = true
                    group.cancelAll()
                    break
                }
                if next < pending.count {
                    let (j, s) = pending[next]; next += 1
                    group.addTask { (j, await self.fanoutOne(source: s, title: title)) }
                }
            }
            if budgetExhausted && !Task.isCancelled {
                for (i, s) in pending where slots[i] == nil {
                    slots[i] = VodSourceResult(source: s, items: [], error: budgetLabel)
                }
            }
            return slots.compactMap { $0 }
        }

        // 取消 / 预算用尽的查询不写缓存，避免把半截结果当成 5 分钟的"权威结果"。
        if !Task.isCancelled && !budgetExhausted {
            lock.lock()
            if fanoutCache.count >= 32 { fanoutCache.removeAll() }
            fanoutCache[key] = (Date(), filled)
            lock.unlock()
        }
        VodPerf.end(perf, extra: "cache=miss cooled=\(cooled) budgetHit=\(budgetExhausted) results=\(filled.count)")
        return filled
    }

    private func fanoutOne(source: VodSource, title: String) async -> VodSourceResult {
        let perf = VodPerf.begin("client.searchAll.source", meta: "source=\(source.name)")
        do {
            let items = try await search(source: source, title: title, fanout: fanoutTimeout)
            let ok = VodSourceResult(source: source, items: items, error: nil)
            lock.lock()
            coolUntil.removeValue(forKey: source.id)
            lock.unlock()
            VodPerf.end(perf, extra: "items=\(items.count) ok=true")
            return ok
        } catch is CancellationError {
            // H8：取消不是"源坏了"，不写失败冷却，也不挂错误行。
            VodPerf.end(perf, extra: "items=0 cancelled=true")
            return VodSourceResult(source: source, items: [], error: nil)
        } catch {
            let bad = VodSourceResult(source: source, items: [], error: error.localizedDescription)
            lock.lock()
            coolUntil[source.id] = (Date().addingTimeInterval(600), bad)
            lock.unlock()
            VodPerf.end(perf, extra: "items=0 ok=false error=\"\(error.localizedDescription)\"")
            return bad
        }
    }
}

// MARK: - 解析

enum VodParser {
    /// `ac=list` 的分类：`{"class":[{"type_id":1,"type_name":"电影"}]}`，也兼容嵌在 data 下。
    static func parseClasses(_ data: Data, source: VodSource) throws -> [VodClass] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else {
            throw VodClient.VodError.decoding
        }
        var classes: [[String: Any]]?
        if let root = obj as? [String: Any] {
            classes = root["class"] as? [[String: Any]]
            if classes == nil, let d = root["data"] as? [String: Any] {
                classes = d["class"] as? [[String: Any]]
            }
        }
        guard let rows = classes else { throw VodClient.VodError.decoding }
        return rows.compactMap { raw in
            let name = str(raw["type_name"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let tid = str(raw["type_id"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !tid.isEmpty else { return nil }
            return VodClass(sourceId: source.id, typeId: tid, name: name)
        }
    }

    /// 兼容三种返回：{list:[...]}、{data:{list:[...]}}、顶层 [...]
    static func parseList(_ data: Data, source: VodSource) throws -> [VodItem] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else {
            throw VodClient.VodError.decoding
        }
        var rows: [[String: Any]]?
        if let root = obj as? [String: Any] {
            rows = root["list"] as? [[String: Any]]
            if rows == nil, let d = root["data"] as? [String: Any] {
                rows = d["list"] as? [[String: Any]]
            }
        } else if let arr = obj as? [[String: Any]] {
            rows = arr
        }
        guard let list = rows else { throw VodClient.VodError.decoding }
        return list.compactMap { parseItem($0, source: source) }
    }

    static func parseItem(_ raw: [String: Any], source: VodSource) -> VodItem? {
        let name = str(raw["vod_name"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return VodItem(
            sourceId: source.id,
            sourceName: source.name,
            vodId: str(raw["vod_id"]),
            name: name,
            year: str(raw["vod_year"]),
            pic: str(raw["vod_pic"]),
            lines: parseLines(from: str(raw["vod_play_from"]), url: str(raw["vod_play_url"])),
            remarks: str(raw["vod_remarks"]).trimmingCharacters(in: .whitespacesAndNewlines),
            typeName: str(raw["type_name"]).trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// `vod_play_from` 与 `vod_play_url` 都以 `$$$` 分隔且一一对应；
    /// 每条 URL 内以 `#` 分集，每集 `集名$播放地址`。
    /// 缺 play_url → 返回空（没有可播的集）；from 缺失 → 线路名回落「线路N」。
    static func parseLines(from: String, url: String) -> [VodLine] {
        guard !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let names = from.components(separatedBy: "$$$")
        let groups = url.components(separatedBy: "$$$")
        var out: [VodLine] = []
        for (i, group) in groups.enumerated() {
            let rawName = i < names.count ? names[i].trimmingCharacters(in: .whitespaces) : ""
            let lineName = rawName.isEmpty ? "线路\(i + 1)" : rawName
            let eps = group.components(separatedBy: "#").compactMap { raw -> VodEpisode? in
                let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return nil }
                let e = splitEpisode(t)
                guard !e.url.isEmpty else { return nil }
                return e
            }
            if !eps.isEmpty {
                out.append(VodLine(name: lineName, episodes: eps))
            }
        }
        return out
    }

    /// `集名$播放地址`：按**最后一个** `$` 切，兼容集名本身含 `$` 的情况。
    /// URL 里再含 `$` 的极端源不支持（会切坏），界面会按「地址不支持播放」兜底。
    static func splitEpisode(_ raw: String) -> VodEpisode {
        guard let r = raw.range(of: "$", options: .backwards) else {
            return VodEpisode(name: raw, url: "")
        }
        let n = String(raw[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
        let u = String(raw[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        return VodEpisode(name: n.isEmpty ? "正片" : n, url: u)
    }

    static func str(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }
}
