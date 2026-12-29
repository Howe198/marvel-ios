import SwiftUI

/* 在线弹幕：轨道调度、画面层、设置页（2026-12-19）。
 *
 * 渲染口径：
 *   · 滚动弹幕按「轨道」调度，同轨要等前一条让出位置才放下一句；同屏最多 90 条；
 *   · 顶部 / 底部弹幕（mode 4 / 5）各占独立轨道，固定居中 4 秒；
 *   · 暂停时计时器停止、画面冻结；拖动进度按 AVPlayer 的时间跳变通知重新定位，
 *     不会把拖动前没播到的弹幕一次性倒出来；
 *   · 显示区域 / 字号 / 速度 / 时间偏移都来自设置页，改完即时生效。
 *
 * 边界：只看不发，没有账号；弹幕层 allowsHitTesting(false)，不抢播放器手势。
 */
struct VodDanmakuLayer: View {
    @ObservedObject var engine: VodDanmakuEngine
    let settings: VodDanmakuSettings

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ForEach(engine.snapshot.sprites) { sprite in
                    Text(sprite.text)
                        .scaledFont(unscaled: baseFont, weight: .semibold)
                        .foregroundColor(Self.color(sprite.color))
                        .lineLimit(1)
                        .fixedSize()
                        .shadow(color: .black.opacity(0.9), radius: 1.4, x: 0, y: 1)
                        .opacity(settings.opacity)
                        .position(x: x(sprite, width: geo.size.width), y: sprite.y)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear { engine.configure(size: geo.size, settings: settings) }
            .onChange(of: geo.size) { _, newSize in
                engine.configure(size: newSize, settings: settings)
            }
            .onChange(of: settings) { _, newSettings in
                engine.configure(size: geo.size, settings: newSettings)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onDisappear { engine.stop() }
    }

    private var baseFont: CGFloat { CGFloat(max(12, min(30, settings.fontSize))) }

    /// 滚动弹幕：从右边缘外进入，到左边缘外完全离开；固定弹幕居中。
    private func x(_ sprite: VodDanmakuEngine.Sprite, width: CGFloat) -> CGFloat {
        if sprite.fixed { return width / 2 }
        let progress = max(0, min(1, (engine.snapshot.clock - sprite.start) / max(0.1, sprite.duration)))
        let textWidth = estimatedWidth(sprite.text)
        return width + textWidth / 2 - CGFloat(progress) * (width + textWidth)
    }

    /// 不测量文字宽度（每帧测量代价太高）：按字号估算，宁宽勿窄，避免尾巴被提前裁掉。
    private func estimatedWidth(_ text: String) -> CGFloat {
        CGFloat(max(20, text.count)) * baseFont * 0.95
    }

    static func color(_ rgb: UInt32) -> Color {
        Color(red: Double((rgb >> 16) & 0xFF) / 255,
              green: Double((rgb >> 8) & 0xFF) / 255,
              blue: Double(rgb & 0xFF) / 255)
    }
}

// MARK: - 轨道调度

final class VodDanmakuEngine: ObservableObject {
    struct Sprite: Identifiable, Equatable {
        let id: String
        let text: String
        let color: UInt32
        let y: CGFloat
        let start: Double
        let duration: Double
        let fixed: Bool
    }

    struct Snapshot: Equatable {
        var clock: Double = 0
        var sprites: [Sprite] = []
    }

    @Published private(set) var snapshot = Snapshot()

    static let tickInterval: Double = 1.0 / 30.0
    static let maxSprites = 90

    private var comments: [VodDanmakuComment] = []
    private var cursor = 0
    private var clock: Double = 0
    private var playing = false
    private var timer: Timer?
    private var settings = VodDanmakuSettings()
    private var size: CGSize = .zero
    private var laneHeight: CGFloat = 28
    private var scrollFree: [Double] = []
    private var topFree: [Double] = []
    private var bottomFree: [Double] = []
    private var areaTop: CGFloat = 0
    private var areaBottom: CGFloat = 0
    private var serial = 0

    deinit { timer?.invalidate() }

    // MARK: 加载 / 空

    func load(_ comments: [VodDanmakuComment]) {
        self.comments = comments
        hardSeek(to: clock)
        syncTimer()
    }

    func clear() {
        comments = []
        cursor = 0
        timer?.invalidate()
        timer = nil
        snapshot = Snapshot(clock: clock, sprites: [])
    }

    func stop() {
        playing = false
        syncTimer()
    }

    // MARK: 外部时间

    /// 视图尺寸 / 显示设置变化。
    func configure(size: CGSize, settings: VodDanmakuSettings) {
        let sizeChanged = size != self.size
        let offsetChanged = settings.timeOffset != self.settings.timeOffset
        let areaChanged = settings.area != self.settings.area
        let fontChanged = settings.fontSize != self.settings.fontSize
        self.size = size
        self.settings = settings
        rebuildLanes()
        if sizeChanged || offsetChanged || areaChanged || fontChanged {
            hardSeek(to: clock)
        }
        syncTimer()
    }

    /// 播放器每 0.5 秒报一次时间；暂停时冻结，拖动（差值 > 2s）时重新定位。
    func update(position: Double, playing: Bool) {
        let diff = abs(position - clock)
        if diff > 2.0 {
            hardSeek(to: position)
        } else if !playing {
            clock = max(0, position)
        } else {
            // 播放时平滑纠偏，避免每秒硬跳一次让弹幕抖动。
            clock += (position - clock) * 0.15
        }
        setPlaying(playing)
        syncTimer()
    }

    private func setPlaying(_ on: Bool) {
        guard on != playing else { return }
        playing = on
    }

    // MARK: 轨道

    private func rebuildLanes() {
        guard size.width > 0, size.height > 0 else { return }
        laneHeight = max(18, CGFloat(settings.fontSize) * 1.55)
        switch settings.area {
        case .full:
            areaTop = size.height * 0.06
            areaBottom = size.height * 0.80
        case .top:
            areaTop = size.height * 0.08
            areaBottom = size.height * 0.48
        case .bottom:
            areaTop = size.height * 0.42
            areaBottom = size.height * 0.84
        }
        let count = max(1, min(20, Int((areaBottom - areaTop) / laneHeight)))
        if scrollFree.count != count {
            scrollFree = Array(repeating: 0, count: count)
            topFree = Array(repeating: 0, count: count)
            bottomFree = Array(repeating: 0, count: count)
        }
    }

    private func resetLanes() {
        scrollFree = scrollFree.map { _ in clock }
        topFree = topFree.map { _ in clock }
        bottomFree = bottomFree.map { _ in clock }
    }

    private func hardSeek(to position: Double) {
        clock = max(0, position)
        cursor = lowerBound(time: clock - settings.timeOffset - 0.05)
        resetLanes()
        snapshot = Snapshot(clock: clock, sprites: [])
    }

    private func lowerBound(time: Double) -> Int {
        var lo = 0
        var hi = comments.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if comments[mid].time < time { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    // MARK: 计时器

    private func syncTimer() {
        let should = playing && !comments.isEmpty && size.width > 0
        if should {
            guard timer == nil else { return }
            let t = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
                DispatchQueue.main.async { self?.tick() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() {
        guard playing else { return }
        clock += Self.tickInterval
        var sprites = snapshot.sprites
        sprites.removeAll { clock > $0.start + $0.duration }

        while cursor < comments.count {
            let c = comments[cursor]
            let start = c.time + settings.timeOffset
            if start > clock { break }
            cursor += 1
            // 拖动后超过 3 秒的旧弹幕直接跳过，不要一次性倒出来。
            if clock - start > 3.0 { continue }
            guard sprites.count < Self.maxSprites else { continue }
            if let sprite = makeSprite(c, screenStart: start) { sprites.append(sprite) }
        }
        snapshot = Snapshot(clock: clock, sprites: sprites)
    }

    private func makeSprite(_ c: VodDanmakuComment, screenStart: Double) -> Sprite? {
        let speed = max(0.4, settings.speed)
        serial += 1
        let id = "\(c.id)#\(serial)"

        if c.mode == 4 || c.mode == 5 {
            let fixedDuration = max(2.5, 4.0 / speed)
            var lanes = c.mode == 5 ? topFree : bottomFree
            guard let idx = lanes.firstIndex(where: { $0 <= clock }) else { return nil }
            lanes[idx] = clock + fixedDuration
            if c.mode == 5 { topFree = lanes } else { bottomFree = lanes }
            let y = c.mode == 5
                ? areaTop + laneHeight * (CGFloat(idx) + 0.5)
                : areaBottom - laneHeight * (CGFloat(idx) + 0.5)
            return Sprite(id: id, text: c.text, color: c.color, y: y,
                          start: clock, duration: fixedDuration, fixed: true)
        }

        let duration = max(2.5, 8.0 / speed)
        guard let idx = scrollFree.firstIndex(where: { $0 <= clock }) else { return nil }
        // 前一条让出约半屏后，同轨才放下一句。
        scrollFree[idx] = clock + duration * 0.55
        let y = areaTop + laneHeight * (CGFloat(idx) + 0.5)
        return Sprite(id: id, text: c.text, color: c.color, y: y,
                      start: clock, duration: duration, fixed: false)
    }
}

// MARK: - 加载 / 匹配

@MainActor
final class VodDanmakuController: ObservableObject {
    @Published private(set) var state: VodDanmakuLoadState = .idle
    let engine = VodDanmakuEngine()

    private var loadedKey: String?
    private var loadingKey: String?

    /// 一次播放会话只做一次匹配 / 加载；失败静默降级，不阻断播放。
    func load(target: PlayTarget, store: VodDanmakuStore) async {
        let settings = store.settings
        guard settings.enabled else {
            state = .disabled
            engine.clear()
            return
        }
        guard settings.hasAPI, let server = settings.normalizedServer else {
            state = .unconfigured
            engine.clear()
            return
        }
        let title = target.danmakuTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            state = .unmatched
            return
        }
        let key = store.matchKey(title: title,
                                 year: target.danmakuYear,
                                 season: target.danmakuSeason,
                                 episode: target.danmakuEpisode)
        if loadedKey == key || loadingKey == key { return }
        loadingKey = key
        defer { if loadingKey == key { loadingKey = nil } }

        // 1) 手动绑定优先于自动匹配。
        if let binding = store.binding(title: title, episode: target.danmakuEpisode) {
            await loadComments(server: server,
                               appId: settings.appId,
                               appSecret: settings.appSecret,
                               episodeId: binding.episodeId,
                               key: key)
            return
        }
        // 2) 匹配缓存（失败也缓存，不再重试）。
        if let cached = store.match(for: key) {
            if let episodeId = cached.episodeId {
                await loadComments(server: server,
                                   appId: settings.appId,
                                   appSecret: settings.appSecret,
                                   episodeId: episodeId,
                                   key: key)
            } else {
                state = .unmatched
                loadedKey = key
            }
            return
        }
        // 3) 自动匹配。
        state = .matching
        do {
            let result = try await VodDanmakuAPI.match(server: server,
                                                       appId: settings.appId,
                                                       appSecret: settings.appSecret,
                                                       title: title,
                                                       year: target.danmakuYear,
                                                       season: target.danmakuSeason,
                                                       episode: target.danmakuEpisode)
            if let result {
                store.rememberMatch(key: key,
                                    episodeId: result.episodeId,
                                    animeTitle: result.animeTitle,
                                    episodeTitle: result.episodeTitle)
                await loadComments(server: server,
                                   appId: settings.appId,
                                   appSecret: settings.appSecret,
                                   episodeId: result.episodeId,
                                   key: key)
            } else {
                store.rememberMiss(key: key)
                state = .unmatched
                loadedKey = key
            }
        } catch is CancellationError {
            // 页面退出 / 重开：不改状态，也不写失败缓存。
        } catch {
            store.rememberMiss(key: key)
            state = .failed
            loadedKey = key
        }
    }

    func update(position: Double, playing: Bool) {
        engine.update(position: position, playing: playing)
    }

    func stop() {
        engine.stop()
    }

    private func loadComments(server: String, appId: String, appSecret: String,
                              episodeId: Int, key: String) async {
        if let cached = VodDanmakuCommentCache.shared.load(server: server, episodeId: episodeId) {
            engine.load(cached)
            state = .loaded(cached.count)
            loadedKey = key
            print("[Danmaku] 缓存命中：\(cached.count) 条（episode \(episodeId)）")
            return
        }
        state = .loading
        do {
            let comments = try await VodDanmakuAPI.comments(server: server,
                                                            appId: appId,
                                                            appSecret: appSecret,
                                                            episodeId: episodeId)
            VodDanmakuCommentCache.shared.save(server: server, episodeId: episodeId, comments: comments)
            engine.load(comments)
            state = .loaded(comments.count)
            print("[Danmaku] 加载 \(comments.count) 条（episode \(episodeId)）")
        } catch is CancellationError {
            return
        } catch {
            state = .failed
        }
        loadedKey = key
    }
}

// MARK: - 设置页

struct VodDanmakuSettingsView: View {
    @ObservedObject private var store = VodDanmakuStore.shared

    @State private var apiURL = ""
    @State private var appId = ""
    @State private var appSecret = ""
    @State private var message: String?
    @State private var messageIsError = false

    @State private var searchTitle = ""
    @State private var searchEpisode = ""
    @State private var results: [VodDanmakuEpisodeOption] = []
    @State private var searching = false

    var body: some View {
        Form {
            serviceSection
            displaySection
            bindingSection
            cacheSection
        }
        .navigationTitle("弹幕设置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            apiURL = store.settings.apiURL
            appId = store.settings.appId
            appSecret = store.settings.appSecret
        }
    }

    private var serviceSection: some View {
        Section {
            Button("使用弹弹play官方 API") { apiURL = VodDanmakuSettings.officialURL }
            TextField("https://danmaku.example.test", text: $apiURL)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            TextField("AppId（可选，官方 API 签名用）", text: $appId)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            SecureField("AppSecret（可选）", text: $appSecret)
            Button("保存服务设置") { saveService() }
            if store.settings.hasAPI {
                Text("当前已配置：\(store.settings.normalizedServer ?? "")")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                    .lineLimit(1)
            }
            if let message {
                Text(message)
                    .scaledFont(11)
                    .foregroundColor(messageIsError ? Theme.orange : Theme.dimText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("弹幕 API")
        } footer: {
            Text("兼容弹弹play 规范的弹幕 API（danmu_api 这类自部署服务）。地址留空即关闭在线弹幕；"
                 + "官方服务需要你自己的开发者凭据；不内置 token。AppSecret 存系统钥匙串，不随存档导出。")
        }
    }

    private var displaySection: some View {
        Section("显示") {
            Toggle("播放时显示弹幕", isOn: Binding(
                get: { store.settings.enabled },
                set: { store.setEnabled($0) }))

            LabeledContent("透明度") {
                Slider(value: setting(\.opacity), in: 0.2...1)
            }
            LabeledContent("字号") {
                Slider(value: setting(\.fontSize), in: 12...30, step: 1)
            }
            LabeledContent("速度") {
                Slider(value: setting(\.speed), in: 0.4...2.5, step: 0.1)
            }
            Picker("显示区域", selection: areaBinding) {
                ForEach(VodDanmakuArea.allCases) { area in
                    Text(area.text).tag(area)
                }
            }
            LabeledContent("时间偏移（秒）") {
                Slider(value: setting(\.timeOffset), in: -10...10, step: 0.5)
            }
        }
    }

    private var bindingSection: some View {
        Section {
            TextField("片名（与播放时一致）", text: $searchTitle)
                .autocorrectionDisabled()
            TextField("集数（0 = 电影）", text: $searchEpisode)
                .keyboardType(.numberPad)
            Button(searching ? "搜索中…" : "搜索选集") { search() }
                .disabled(searching || !store.settings.hasAPI
                          || searchTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            ForEach(results) { option in
                Button {
                    bind(option)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(option.animeTitle)
                            .scaledFont(12, weight: .medium)
                            .foregroundColor(Theme.text)
                        Text(option.episodeTitle.isEmpty
                             ? "episodeId \(option.episodeId)"
                             : "\(option.episodeTitle) · episodeId \(option.episodeId)")
                            .scaledFont(11)
                            .foregroundColor(Theme.dimText)
                    }
                }
                .buttonStyle(.plain)
            }

            if !sortedBindings.isEmpty {
                ForEach(sortedBindings) { binding in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(binding.episode > 0
                                 ? "\(binding.title) · 第 \(binding.episode) 集"
                                 : "\(binding.title) · 电影")
                                .scaledFont(12, weight: .medium)
                                .foregroundColor(Theme.text)
                            Text(binding.animeTitle + (binding.episodeTitle.isEmpty ? "" : " · \(binding.episodeTitle)"))
                                .scaledFont(11)
                                .foregroundColor(Theme.dimText)
                        }
                        Spacer(minLength: 4)
                        Button("清除") { store.clearBinding(key: binding.key) }
                            .scaledFont(11)
                            .foregroundColor(Theme.orange)
                            .buttonStyle(.plain)
                    }
                }
            }
        } header: {
            Text("手动绑定")
        } footer: {
            Text("自动匹配不中或串片时，在这里搜索并绑定；绑定优先于自动匹配。片名要和播放时显示的标题一致。")
        }
    }

    private var cacheSection: some View {
        Section {
            Button("清除匹配缓存与失败记录") {
                store.clearMatchCache()
                messageIsError = false
                message = "已清除；下次播放会重新匹配。"
            }
            Button("清除本地弹幕缓存") {
                VodDanmakuCommentCache.shared.clearAll()
                messageIsError = false
                message = "已清除本地弹幕缓存。"
            }
        } header: {
            Text("缓存")
        } footer: {
            Text("匹配失败会被记住、不再重试；换 API 地址会自动清掉失败缓存、手动绑定与本地弹幕缓存。")
        }
    }

    private var sortedBindings: [VodDanmakuBinding] {
        store.bindings.values.sorted { $0.title < $1.title }
    }

    private func saveService() {
        let raw = apiURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty {
            // 先校验再落盘：地址打错时不要把已有缓存 / 绑定清掉。
            var probe = store.settings
            probe.apiURL = raw
            guard probe.normalizedServer != nil else {
                messageIsError = true
                message = "地址必须是 HTTPS 服务根地址，当前未生效。"
                return
            }
        }
        var s = store.settings
        s.apiURL = apiURL
        s.appId = appId
        s.appSecret = appSecret
        store.update(s)
        if let error = store.settingsSaveError {
            messageIsError = true; message = error; return
        }
        apiURL = store.settings.apiURL
        appId = store.settings.appId
        appSecret = store.settings.appSecret
        if store.settings.hasAPI {
            messageIsError = false
            message = "已保存。修改地址或凭据后会重新匹配。"
        } else {
            messageIsError = false
            message = "已关闭在线弹幕。"
        }
    }

    private func search() {
        guard let server = store.settings.normalizedServer else { return }
        let title = searchTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        searching = true
        results = []
        message = nil
        Task { @MainActor in
            defer { searching = false }
            do {
                results = try await VodDanmakuAPI.searchEpisodes(server: server,
                                                                 appId: store.settings.appId,
                                                                 appSecret: store.settings.appSecret,
                                                                 title: title,
                                                                 episode: parsedEpisode)
                if results.isEmpty {
                    messageIsError = false
                    message = "没有搜到可绑定的剧集。"
                }
            } catch {
                messageIsError = true
                message = "搜索失败，请检查 API 地址与网络。"
            }
        }
    }

    private func bind(_ option: VodDanmakuEpisodeOption) {
        store.setBinding(title: searchTitle, episode: parsedEpisode, option: option)
        messageIsError = false
        message = "已绑定：\(option.animeTitle)"
            + (option.episodeTitle.isEmpty ? "" : " · \(option.episodeTitle)")
    }

    private var parsedEpisode: Int {
        max(0, Int(searchEpisode.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0)
    }

    private func setting(_ keyPath: WritableKeyPath<VodDanmakuSettings, Double>) -> Binding<Double> {
        Binding(get: { store.settings[keyPath: keyPath] },
                set: { value in
                    var s = store.settings
                    s[keyPath: keyPath] = value
                    store.update(s)
                })
    }

    private var areaBinding: Binding<VodDanmakuArea> {
        Binding(get: { store.settings.area },
                set: { value in
                    var s = store.settings
                    s.area = value
                    store.update(s)
                })
    }
}
