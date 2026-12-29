import Foundation
import Combine
import CryptoKit
import Security

/* 在线弹幕（2026-12-19）。
 *
 * 边界（与任务书一致）：
 *   · **不内置任何弹幕 API 地址 / token**：地址、AppId、AppSecret 全部由用户在设置页填，
 *     留空即关闭；只存本机 UserDefaults，不进存档导出（Archive 只认清单 key）。
 *   · 兼容弹弹play 规范的弹幕 API（danmu_api 这类自部署服务）：
 *       POST /api/v2/match                 按片名 + 集数自动匹配
 *       GET  /api/v2/search/episodes       手动搜索选集
 *       GET  /api/v2/comment/{episodeId}   拉弹幕
 *     官方 API 的 AppId / AppSecret 签名（X-AppId / X-Timestamp / X-Signature）只在两项都填时附加；
 *     地址同样由用户自己填，代码里没有官方域名。
 *   · 只看不发：没有账号、没有发送接口。
 *   · 失败静默降级：匹配 / 加载失败只写状态行，不弹窗、不阻断播放。
 *   · 同一集只自动匹配一次：匹配结果（含失败）按影片 + 集数缓存；换 API 地址会清掉失败缓存、
 *     绑定与本地弹幕缓存，避免拿旧服务器的 episodeId 串片。
 *
 * 本文件只做「数据 + 网络 + 缓存」，渲染与轨道调度在 VodDanmakuView.swift。
 */
struct VodDanmakuSettings: Codable, Equatable {
    /// 用户填的弹幕 API 根地址（如 https://danmaku.example.test）。空 = 关闭。
    var apiURL: String = ""
    /// 可选：弹弹play 官方 API 的 AppId / AppSecret（两项都填才签名）。
    var appId: String = ""
    var appSecret: String = ""
    /// 播放页开关的持久化值；默认开，但未填 API 时不会加载。
    var enabled: Bool = true
    /// 0.2–1.0
    var opacity: Double = 0.9
    /// 12–30
    var fontSize: Double = 18
    /// 0.4–2.5；越大越快
    var speed: Double = 1.0
    var area: VodDanmakuArea = .full
    /// -10–10 秒
    var timeOffset: Double = 0

    /// 去掉首尾空白与末尾斜杠后的服务地址；不是合法 http(s) 时返回 nil。
    var normalizedServer: String? {
        let t = apiURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty,
              let u = URL(string: t),
              let scheme = u.scheme?.lowercased(),
              scheme == "https",
              u.host?.isEmpty == false, u.user == nil, u.password == nil,
              u.query == nil, u.fragment == nil else { return nil }
        var s = t
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    static let officialURL = "https://api.dandanplay.net"
    var hasAPI: Bool {
        guard let server = normalizedServer else { return false }
        if URL(string: server)?.host?.lowercased() == "api.dandanplay.net" {
            return !appId.isEmpty && !appSecret.isEmpty
        }
        return appId.isEmpty == appSecret.isEmpty
    }

    /// 落盘 / 使用前统一夹紧，避免手输或旧版本数据把界面搞坏。
    var sanitized: VodDanmakuSettings {
        var s = self
        s.apiURL = apiURL.trimmingCharacters(in: .whitespacesAndNewlines)
        s.appId = appId.trimmingCharacters(in: .whitespacesAndNewlines)
        s.appSecret = appSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        s.opacity = min(1, max(0.2, opacity))
        s.fontSize = min(30, max(12, fontSize))
        s.speed = min(2.5, max(0.4, speed))
        s.timeOffset = min(10, max(-10, timeOffset))
        return s
    }

    var areaText: String { area.text }
}

enum VodDanmakuArea: String, Codable, CaseIterable, Identifiable {
    case full
    case top
    case bottom

    var id: String { rawValue }
    var text: String {
        switch self {
        case .full: return "全屏"
        case .top: return "上半屏"
        case .bottom: return "下半屏"
        }
    }
}

/// 手动绑定：用户搜到的 episodeId，优先于自动匹配。
struct VodDanmakuBinding: Codable, Equatable, Identifiable {
    var id: String { key }
    /// 由 API 服务器 + 片名 + 集数组成（不含年份 / 季，手动搜索时拿不到）。
    let key: String
    let server: String
    let title: String
    let episode: Int
    let episodeId: Int
    let animeTitle: String
    let episodeTitle: String
    let createdAt: Int
}

/// 自动匹配缓存（成功 / 失败都记，失败不再重试）。
struct VodDanmakuMatchEntry: Codable, Equatable {
    let episodeId: Int?
    let animeTitle: String?
    let episodeTitle: String?
    let failed: Bool
    let at: Int
}

/// 播放页状态行文案。失败不展示系统英文原文。
enum VodDanmakuLoadState: Equatable {
    case idle
    case disabled
    case unconfigured
    case matching
    case loading
    case loaded(Int)
    case unmatched
    case failed

    var text: String? {
        switch self {
        case .idle, .disabled: return nil
        case .unconfigured: return "弹幕：未配置 API"
        case .matching: return "弹幕：匹配中…"
        case .loading: return "弹幕：加载中…"
        case .loaded(let n): return "弹幕：已加载 \(n) 条"
        case .unmatched: return "弹幕：未匹配"
        case .failed: return "弹幕：加载失败"
        }
    }
}

/// 弹幕设置 + 绑定 + 匹配缓存。全部只存本机，不进存档。
final class VodDanmakuStore: ObservableObject {
    static let shared = VodDanmakuStore()

    static let settingsStorageKey = "vod_danmaku_settings_v1"
    static let matchStorageKey = "vod_danmaku_matches_v1"
    static let bindingStorageKey = "vod_danmaku_bindings_v1"

    @Published private(set) var settings: VodDanmakuSettings
    @Published private(set) var settingsSaveError: String?
    @Published private(set) var bindings: [String: VodDanmakuBinding]
    private var matches: [String: VodDanmakuMatchEntry]

    private let defaults = UserDefaults.standard

    private init() {
        settings = Self.loadSettings()
        bindings = Self.loadBindings()
        matches = Self.loadMatches()
    }

    // MARK: - 设置

    /// 设置页统一入口：先夹紧再落盘；API 地址变了就清掉服务端相关缓存。
    func update(_ next: VodDanmakuSettings) {
        let clean = next.sanitized
        let serverChanged = clean.normalizedServer != settings.normalizedServer
        let credentialsChanged = clean.appId != settings.appId || clean.appSecret != settings.appSecret
        guard persistSettings(clean) else { return }
        settings = clean
        if serverChanged { resetServerScopedCaches() }
        else if credentialsChanged { clearMatchCache() }
    }

    func setEnabled(_ on: Bool) {
        var s = settings
        s.enabled = on
        guard persistSettings(s) else { return }
        settings = s
    }

    /// 清除匹配缓存 / 失败记录，让下一次播放重新匹配（绑定保留）。
    func clearMatchCache() {
        matches = [:]
        defaults.removeObject(forKey: Self.matchStorageKey)
        objectWillChange.send()
    }

    // MARK: - key

    /// 自动匹配缓存 key：服务器 + 片名 + 年份 + 季 + 集。
    func matchKey(title: String, year: Int?, season: Int?, episode: Int?) -> String {
        let server = settings.normalizedServer ?? ""
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(server)|\(t)|\(year ?? 0)|\(season ?? 0)|\(episode ?? 0)"
    }

    /// 手动绑定 key：服务器 + 片名 + 集数（手动搜索没有年份 / 季）。
    func bindingKey(title: String, episode: Int?) -> String {
        let server = settings.normalizedServer ?? ""
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(server)|\(t)|\(episode ?? 0)"
    }

    // MARK: - 绑定

    func binding(title: String, episode: Int?) -> VodDanmakuBinding? {
        bindings[bindingKey(title: title, episode: episode)]
    }

    func setBinding(title: String, episode: Int?,
                    option: VodDanmakuEpisodeOption) {
        guard let server = settings.normalizedServer else { return }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let key = bindingKey(title: t, episode: episode)
        let b = VodDanmakuBinding(key: key,
                                  server: server,
                                  title: t,
                                  episode: episode ?? 0,
                                  episodeId: option.episodeId,
                                  animeTitle: option.animeTitle,
                                  episodeTitle: option.episodeTitle,
                                  createdAt: Int(Date().timeIntervalSince1970))
        bindings[key] = b
        save(bindings, key: Self.bindingStorageKey)
        objectWillChange.send()
    }

    func clearBinding(key: String) {
        bindings.removeValue(forKey: key)
        save(bindings, key: Self.bindingStorageKey)
        objectWillChange.send()
    }

    // MARK: - 匹配缓存

    func match(for key: String) -> VodDanmakuMatchEntry? { matches[key] }

    func rememberMatch(key: String, episodeId: Int,
                       animeTitle: String?, episodeTitle: String?) {
        matches[key] = VodDanmakuMatchEntry(episodeId: episodeId,
                                            animeTitle: animeTitle,
                                            episodeTitle: episodeTitle,
                                            failed: false,
                                            at: Int(Date().timeIntervalSince1970))
        save(matches, key: Self.matchStorageKey)
    }

    /// 失败也记下来：同一集下次不再打接口（任务书：失败记住不重试）。
    func rememberMiss(key: String) {
        matches[key] = VodDanmakuMatchEntry(episodeId: nil,
                                            animeTitle: nil,
                                            episodeTitle: nil,
                                            failed: true,
                                            at: Int(Date().timeIntervalSince1970))
        save(matches, key: Self.matchStorageKey)
    }

    /// 换 API 地址：清失败缓存、绑定与本地弹幕缓存，避免旧 episodeId 串到新服务器。
    private func resetServerScopedCaches() {
        matches = [:]
        bindings = [:]
        defaults.removeObject(forKey: Self.matchStorageKey)
        defaults.removeObject(forKey: Self.bindingStorageKey)
        VodDanmakuCommentCache.shared.clearAll()
        objectWillChange.send()
    }

    // MARK: - 落盘

    private func save<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }

    private static func loadSettings() -> VodDanmakuSettings {
        guard let data = UserDefaults.standard.data(forKey: settingsStorageKey),
              let s = try? JSONDecoder().decode(VodDanmakuSettings.self, from: data) else {
            return VodDanmakuSettings()
        }
        var clean = s.sanitized
        if !clean.appSecret.isEmpty {
            // Old versions stored it in defaults; remove only after successful migration.
            if writeSecret(clean.appSecret) {
                var publicSettings = clean
                publicSettings.appSecret = ""
                if let encoded = try? JSONEncoder().encode(publicSettings) {
                    UserDefaults.standard.set(encoded, forKey: settingsStorageKey)
                }
            }
        } else {
            clean.appSecret = readSecret() ?? ""
        }
        return clean
    }

    private static let secretQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.howe.marvelchecklist.danmaku",
        kSecAttrAccount as String: "app-secret"
    ]

    private static func readSecret() -> String? {
        var query = secretQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func writeSecret(_ secret: String) -> Bool {
        if secret.isEmpty {
            let result = SecItemDelete(secretQuery as CFDictionary)
            return result == errSecSuccess || result == errSecItemNotFound
        }
        let update: [String: Any] = [kSecValueData as String: Data(secret.utf8)]
        let result = SecItemUpdate(secretQuery as CFDictionary, update as CFDictionary)
        if result == errSecSuccess { return true }
        guard result == errSecItemNotFound else { return false }
        var query = secretQuery
        query[kSecValueData as String] = Data(secret.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    private func persistSettings(_ next: VodDanmakuSettings) -> Bool {
        var publicSettings = next
        publicSettings.appSecret = ""
        guard let data = try? JSONEncoder().encode(publicSettings),
              (Self.readSecret() ?? "") == next.appSecret || Self.writeSecret(next.appSecret) else {
            settingsSaveError = "安全存储写入失败，原设置保留"
            return false
        }
        defaults.set(data, forKey: Self.settingsStorageKey)
        settingsSaveError = nil
        return true
    }

    private static func loadBindings() -> [String: VodDanmakuBinding] {
        guard let data = UserDefaults.standard.data(forKey: bindingStorageKey),
              let b = try? JSONDecoder().decode([String: VodDanmakuBinding].self, from: data) else {
            return [:]
        }
        return b
    }

    private static func loadMatches() -> [String: VodDanmakuMatchEntry] {
        guard let data = UserDefaults.standard.data(forKey: matchStorageKey),
              let m = try? JSONDecoder().decode([String: VodDanmakuMatchEntry].self, from: data) else {
            return [:]
        }
        return m
    }
}

// MARK: - 弹幕数据

struct VodDanmakuComment: Codable, Identifiable, Equatable {
    let id: String
    /// 秒
    let time: Double
    /// 1 / 2 / 3 = 滚动，4 = 底部，5 = 顶部
    let mode: Int
    /// 0xRRGGBB
    let color: UInt32
    let text: String
}

struct VodDanmakuEpisodeOption: Identifiable, Equatable {
    var id: Int { episodeId }
    let episodeId: Int
    let animeTitle: String
    let episodeTitle: String
}

struct VodDanmakuMatchResult: Equatable {
    let episodeId: Int
    let animeTitle: String
    let episodeTitle: String
}

enum VodDanmakuError: LocalizedError, Equatable {
    case badURL
    case http(Int)
    case decoding
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "弹幕 API 地址不合法"
        case .http(let code): return "弹幕 API 返回 HTTP \(code)"
        case .decoding: return "弹幕 API 返回格式不对"
        case .transport(let msg): return "弹幕 API 连接失败：\(msg)"
        }
    }
}

// MARK: - API

enum VodDanmakuAPI {
    static let requestTimeout: TimeInterval = 10

    /// 匹配用的「文件名」：剧集 SxxExx、电影带年份，其余只给片名。
    static func makeFileName(title: String, year: Int?, season: Int?, episode: Int?) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let episode {
            let s = max(1, season ?? 1)
            let e = max(1, episode)
            return String(format: "%@ S%02dE%02d", t, s, e)
        }
        if let year, year > 0 {
            return "\(t) (\(year))"
        }
        return t
    }

    /// 按片名 + 集数自动匹配。返回 nil = 没匹配到（调用方记失败缓存，不再重试）。
    static func match(server: String, appId: String, appSecret: String,
                      title: String, year: Int?, season: Int?, episode: Int?) async throws -> VodDanmakuMatchResult? {
        let name = makeFileName(title: title, year: year, season: season, episode: episode)
        let body = try JSONSerialization.data(withJSONObject: [
            "fileName": name,
            "fileSize": 0,
            "videoDuration": 0,
            "matchMode": "fileNameOnly",
        ])
        let data = try await request(server: server, path: "/api/v2/match", method: "POST",
                                     body: body, appId: appId, appSecret: appSecret)
        guard let resp = try? JSONDecoder().decode(MatchResponse.self, from: data) else {
            throw VodDanmakuError.decoding
        }
        guard resp.isMatched == true,
              let m = resp.matches?.first(where: { $0.episodeId > 0 }) else {
            return nil
        }
        return VodDanmakuMatchResult(episodeId: m.episodeId,
                                     animeTitle: m.animeTitle ?? title,
                                     episodeTitle: m.episodeTitle ?? "")
    }

    /// 手动搜索选集。
    static func searchEpisodes(server: String, appId: String, appSecret: String,
                               title: String, episode: Int?) async throws -> [VodDanmakuEpisodeOption] {
        var query = [URLQueryItem(name: "anime", value: title)]
        if let episode, episode > 0 {
            query.append(URLQueryItem(name: "episode", value: String(episode)))
        }
        let data = try await request(server: server, path: "/api/v2/search/episodes",
                                     query: query, appId: appId, appSecret: appSecret)
        guard let resp = try? JSONDecoder().decode(SearchResponse.self, from: data) else {
            throw VodDanmakuError.decoding
        }
        var out: [VodDanmakuEpisodeOption] = []
        for anime in resp.animes ?? [] {
            for ep in anime.episodes ?? [] {
                guard ep.episodeId > 0 else { continue }
                out.append(VodDanmakuEpisodeOption(episodeId: ep.episodeId,
                                                   animeTitle: anime.animeTitle ?? title,
                                                   episodeTitle: ep.episodeTitle ?? ""))
            }
        }
        return out
    }

    /// 拉某一集的弹幕。
    static func comments(server: String, appId: String, appSecret: String,
                         episodeId: Int) async throws -> [VodDanmakuComment] {
        let data = try await request(server: server,
                                     path: "/api/v2/comment/\(episodeId)",
                                     query: [URLQueryItem(name: "withRelated", value: "true"),
                                             URLQueryItem(name: "chConvert", value: "1")],
                                     appId: appId, appSecret: appSecret)
        guard let resp = try? JSONDecoder().decode(CommentResponse.self, from: data) else {
            throw VodDanmakuError.decoding
        }
        return parseComments(resp.comments ?? [])
    }

    /// 弹弹play 的 p = "time,mode,color,uid"；没有发送功能，uid 直接忽略。
    static func parseComments(_ items: [CommentItem]) -> [VodDanmakuComment] {
        var out: [VodDanmakuComment] = []
        out.reserveCapacity(items.count)
        for (idx, item) in items.enumerated() {
            guard let p = item.p, let rawText = item.m else { continue }
            let parts = p.split(separator: ",", omittingEmptySubsequences: false)
            guard parts.count >= 3,
                  let time = Double(parts[0]),
                  time.isFinite, time >= 0,
                  let mode = Int(parts[1]) else { continue }
            let color = UInt32(parts[2]) ?? 0xFFFFFF
            let text = rawText
                .replacingOccurrences(of: "/n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            out.append(VodDanmakuComment(id: item.cid.map(String.init) ?? "c\(idx)",
                                         time: time,
                                         mode: mode,
                                         color: color,
                                         text: text))
        }
        return out.sorted { $0.time < $1.time }
    }

    // MARK: - 请求

    private static func request(server: String, path: String, method: String = "GET",
                                query: [URLQueryItem] = [], body: Data? = nil,
                                appId: String, appSecret: String) async throws -> Data {
        guard var comp = URLComponents(string: server + path) else {
            throw VodDanmakuError.badURL
        }
        if !query.isEmpty { comp.queryItems = query }
        guard let url = comp.url,
              VodNetGuard.rejection(for: url, requireHTTPS: true, blockPrivateHosts: false) == nil else {
            throw VodDanmakuError.badURL
        }
        if url.host?.lowercased() == "api.dandanplay.net" && (appId.isEmpty || appSecret.isEmpty) {
            throw VodDanmakuError.transport("官方弹幕 API 需要自己的 AppId 和 AppSecret")
        }
        let hasCredentials = !appId.isEmpty || !appSecret.isEmpty
        guard !hasCredentials || (!appId.isEmpty && !appSecret.isEmpty) else {
            throw VodDanmakuError.transport("AppId 与 AppSecret 必须同时填写")
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = requestTimeout
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        // 官方 API 的可选签名；danmu_api 这类自部署服务留空即可。
        if !appId.isEmpty, !appSecret.isEmpty {
            let ts = String(Int(Date().timeIntervalSince1970))
            req.setValue(appId, forHTTPHeaderField: "X-AppId")
            req.setValue(ts, forHTTPHeaderField: "X-Timestamp")
            req.setValue(Self.signature(appId: appId, timestamp: ts, path: url.path, secret: appSecret),
                         forHTTPHeaderField: "X-Signature")
        }
        req.httpBody = body

        do {
            let response = try await VodHTTP.fetch(req, timeout: requestTimeout, maxBytes: 8 * 1024 * 1024,
                                                   requireHTTPS: true, blockPrivateHosts: false)
            let http = response.http
            let data = response.data
            guard (200..<300).contains(http.statusCode) else {
                throw VodDanmakuError.http(http.statusCode)
            }
            return data
        } catch let e as VodDanmakuError {
            throw e
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw VodDanmakuError.transport(error.localizedDescription)
        }
    }

    /// 官方开放平台签名：请求路径参与摘要，原始 SHA256 字节再 Base64。
    static func signature(appId: String, timestamp: String, path: String, secret: String) -> String {
        let digest = SHA256.hash(data: Data((appId + timestamp + path.lowercased() + secret).utf8))
        return Data(digest).base64EncodedString()
    }

    // MARK: - 响应

    struct CommentItem: Decodable {
        let cid: Int?
        let p: String?
        let m: String?
    }

    private struct MatchResponse: Decodable {
        let isMatched: Bool?
        let matches: [MatchItem]?
    }

    private struct MatchItem: Decodable {
        let episodeId: Int
        let animeTitle: String?
        let episodeTitle: String?
    }

    private struct SearchResponse: Decodable {
        let animes: [SearchAnime]?
    }

    private struct SearchAnime: Decodable {
        let animeTitle: String?
        let episodes: [SearchEpisode]?
    }

    private struct SearchEpisode: Decodable {
        let episodeId: Int
        let episodeTitle: String?
    }

    private struct CommentResponse: Decodable {
        let count: Int?
        let comments: [CommentItem]?
    }
}

// MARK: - 弹幕本地缓存

/// 按 (服务器, episodeId) 缓存 comment 响应；Caches 目录，7 天过期，最多 64 份。
final class VodDanmakuCommentCache {
    static let shared = VodDanmakuCommentCache()
    static let directoryName = "danmaku"
    static let ttl: TimeInterval = 7 * 24 * 3600
    static let maxEntries = 64

    private struct Envelope: Codable {
        let server: String
        let episodeId: Int
        let fetchedAt: Int
        let comments: [VodDanmakuComment]
    }

    private let queue = DispatchQueue(label: "com.howe.marvelchecklist.danmaku.cache")
    private let fileManager = FileManager.default

    private init() {}

    func load(server: String, episodeId: Int) -> [VodDanmakuComment]? {
        queue.sync {
            guard let url = fileURL(server: server, episodeId: episodeId),
                  let data = try? Data(contentsOf: url),
                  let env = try? JSONDecoder().decode(Envelope.self, from: data),
                  env.server == server, env.episodeId == episodeId,
                  Date().timeIntervalSince1970 - Double(env.fetchedAt) < Self.ttl else {
                return nil
            }
            return env.comments
        }
    }

    func save(server: String, episodeId: Int, comments: [VodDanmakuComment]) {
        queue.sync {
            guard let dir = directoryURL(),
                  let url = fileURL(server: server, episodeId: episodeId) else { return }
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            let env = Envelope(server: server,
                               episodeId: episodeId,
                               fetchedAt: Int(Date().timeIntervalSince1970),
                               comments: comments)
            guard let data = try? JSONEncoder().encode(env) else { return }
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            prune(keep: url)
        }
    }

    func clearAll() {
        queue.sync {
            guard let dir = directoryURL() else { return }
            try? fileManager.removeItem(at: dir)
        }
    }

    private func directoryURL() -> URL? {
        guard let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent(Self.directoryName, isDirectory: true)
    }

    private func fileURL(server: String, episodeId: Int) -> URL? {
        guard let dir = directoryURL() else { return nil }
        let raw = server + "#" + String(episodeId)
        let hash = SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(hash + ".json")
    }

    /// 只留最近 maxEntries 份（按修改时间）。
    private func prune(keep: URL) {
        guard let dir = directoryURL(),
              let files = try? fileManager.contentsOfDirectory(at: dir,
                                                               includingPropertiesForKeys: [.contentModificationDateKey],
                                                               options: [.skipsHiddenFiles]) else { return }
        guard files.count > Self.maxEntries else { return }
        let sorted = files.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da > db
        }
        for old in sorted.dropFirst(Self.maxEntries) where old != keep {
            try? fileManager.removeItem(at: old)
        }
    }
}
