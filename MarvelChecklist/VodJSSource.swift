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
    /// 下载规则失败（网络 / 非 2xx）
    case ruleHTTP(Int)
    /// 规则文件过大
    case ruleTooLarge(Int)
    /// 引擎资源缺失或结构不对（Bundle 里的 Drpy/*.global.js）
    case engine(String)
    /// 规则文件本身不合规（没有 rule 对象、语法错误）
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
        case .ruleHTTP(let code):
            return "规则文件返回 HTTP \(code)"
        case .ruleTooLarge(let bytes):
            return "规则文件超过上限（\(bytes / 1024) KB）"
        case .engine(let msg):
            return "JS 引擎不可用：\(msg)"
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

/// 引擎的固定边界值。改这里之前先想清楚：单次调用超时会作废整个 JSContext。
enum VodJSLimits {
    /// 规则缓存有效期（6 小时）。过期后重新下载；下载失败时退回旧缓存并标 stale。
    static let ruleTTL: TimeInterval = 6 * 3600
    /// 规则文件上限（规则是脚本，几百 KB 已很夸张）
    static let maxRuleBytes = 2 * 1024 * 1024
    /// 单次宿主 req() 响应上限
    static let maxResponseBytes = 8 * 1024 * 1024
    /// 单次规则调用默认限时（秒）
    static let callTimeout: TimeInterval = 15
    /// 单次规则调用硬上限（秒）
    static let maxCallTimeout: TimeInterval = 20
    /// 宿主 req() 默认超时（秒）
    static let requestTimeout: TimeInterval = 15
}
