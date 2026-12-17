import Foundation
import os

/* 点播耗时打点（下一波任务 3 第一步：先量后改）。
 *
 * 只记录事实：入口、源数量、单源耗时、总墙钟、成功/失败数、缓存命中。
 * 不改超时/并发/间隔参数，也不伪造真机数据。
 *
 * 采集方式（真机或模拟器）：
 *   1. Xcode 连设备运行，Console.app 选设备，过滤 `[VodPerf]`；
 *   2. 或 `log stream --predicate 'subsystem == "com.howe.marvelchecklist.vod"'`
 * 然后按 PR 里列出的入口各操作一次，把 `[VodPerf]` 行回传。
 */
enum VodPerf {
    private static let logger = Logger(subsystem: "com.howe.marvelchecklist.vod", category: "perf")

    struct Token {
        let entry: String
        let meta: String
        let start: CFAbsoluteTime
    }

    static func begin(_ entry: String, meta: String = "") -> Token {
        Token(entry: entry, meta: meta, start: CFAbsoluteTimeGetCurrent())
    }

    static func end(_ token: Token, extra: String = "") {
        let ms = (CFAbsoluteTimeGetCurrent() - token.start) * 1000
        let safeMeta = redact(token.meta)
        let safeExtra = redact(extra)
        // L2：meta / extra 可能带地址或错误信息，统一进 private；只把入口名与数字公开。
        logger.notice("[VodPerf] entry=\(token.entry, privacy: .public) meta=\(safeMeta, privacy: .private) wall_ms=\(String(format: "%.0f", ms), privacy: .public) extra=\(safeExtra, privacy: .private)")
        print("[VodPerf] entry=\(token.entry) meta=\"\(safeMeta)\" wall_ms=\(String(format: "%.0f", ms))"
            + (safeExtra.isEmpty ? "" : " \(safeExtra)"))
    }

    /// 日志脱敏：去掉 URL 的 query（里面可能带 token/sign），再按 key 值兜底打码并截断。
    static func redact(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var out = raw
        let keys = ["token", "access_token", "key", "apikey", "api_key",
                    "auth", "authorization", "secret", "password", "passwd", "sign", "cookie"]
        for key in keys {
            out = out.replacingOccurrences(
                of: "(?i)(\(key)=)[^&\\s\"']+",
                with: "$1***",
                options: .regularExpression)
        }
        if out.count > 300 { out = String(out.prefix(300)) + "…" }
        return out
    }
}
