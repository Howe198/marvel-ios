import Foundation
import SwiftUI
import AVFoundation
import AVKit

/* 点播播放层：地址校验、播放会话、播放页与「要不要标记」确认。
 *
 * 第六批第 2 步从 HomeDetailView.swift 原样搬出来（代码未改逻辑，只把
 * fileprivate/private 放宽到模块内可见），因为「点播」tab 的条目详情页
 * 与首页详情页要用同一套播放区 —— 播放的口径只能有一份。
 *
 * 分工不变：播放页只报「到 90% / 播完」和「现在看到第几秒」，映射到哪一集、
 * 要不要写打卡都由调用它的详情页决定，播放层不碰存档。
 *
 * 第七批第 6 步加了两件只跟「看到哪儿」有关的事（不碰打卡口径）：
 *   · `PlayTarget.startAt`：续播时从这一秒开始（0 = 从头）；
 *   · `onProgress(位置, 时长)`：每 5 秒报一次，退出播放页时再补报最后一次，
 *     由详情页决定记到哪个 (清单, 条目, 季, 集) —— 播放层仍然不碰存档。
 */
/// 播放地址的保守校验。
/// B2 起拆成三层，播放前不再"黑名单放行"：
///   · `isDirectMedia`：明确是媒体直链（m3u8 / mp4 等），可以直接交给 AVPlayer；
///   · `isClearlyNotMedia`：明确的网页/图片/脚本，直接判不可播；
///   · `canPlay`：非 http(s) 或明确非媒体 → false；无扩展名 / php 这类未知地址仍交给
///     JS 源的 play() 或 AVPlayer 试，但界面会明确标「需要解析」，不假装一定能播。
enum VodPlaybackSupport {
    static let mediaExtensions: Set<String> = [
        "m3u8", "mp4", "m4v", "mov", "ts", "flv", "mkv", "avi", "webm",
    ]

    static let blockedExtensions: Set<String> = [
        "html", "htm", "jpg", "jpeg", "png", "gif", "webp", "svg",
        "css", "js", "json", "txt", "zip", "rar", "7z", "pdf", "apk",
    ]

    static func isDirectMedia(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        return mediaExtensions.contains(url.pathExtension.lowercased())
    }

    static func isClearlyNotMedia(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return true
        }
        return blockedExtensions.contains(url.pathExtension.lowercased())
    }

    static func canPlay(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        return !blockedExtensions.contains(url.pathExtension.lowercased())
    }

    /// 过滤掉明确不可播的集，并返回丢弃数量与「需要 play() 解析」的数量（界面如实显示，不静默）。
    static func sanitize(_ lines: [VodLine]) -> (lines: [VodLine], dropped: Int, unresolved: Int) {
        var out: [VodLine] = []
        var dropped = 0
        var unresolved = 0
        for line in lines {
            var eps: [VodEpisode] = []
            for ep in line.episodes {
                guard let u = URL(string: ep.url), canPlay(u) else {
                    dropped += 1
                    continue
                }
                if !isDirectMedia(u) { unresolved += 1 }
                eps.append(ep)
            }
            if !eps.isEmpty {
                out.append(VodLine(name: line.name, episodes: eps))
            }
        }
        return (out, dropped, unresolved)
    }
}

/// 播放进度节点：剧集在 90% 问一次，电影在播完问一次。
enum VodMilestone { case ninety, ended }

/// 一次播放会话。带上「第几集 / 哪条线路 / 这条线路几集」，
/// 播放页只负责报节点，映射与写打卡都由详情页决定（播放层不直接碰存档）。
struct PlayTarget: Identifiable {
    let id = UUID()
    let url: URL
    /// 1 起的点播集序号；电影为 nil。
    let episodeIndex: Int?
    let episodeName: String
    let lineName: String
    /// 本次线路的集数，用于「集数完全一致才映射」的判断。
    let lineCount: Int
    let promptOn: VodMilestone
    /// 续播起点（秒）。0 = 从头播。第七批第 6 步新增。
    var startAt: Double = 0
    /// 在线弹幕自动匹配用的片名 / 年份 / 季 / 集（电影 episode = nil）。
    /// 播放层只把它们传给弹幕，不参与打卡映射。
    var danmakuTitle: String = ""
    var danmakuYear: Int? = nil
    var danmakuSeason: Int? = nil
    var danmakuEpisode: Int? = nil
}

/// 播放页 + 「要标记吗」确认。只观察进度，不自动写打卡；
/// 点「标记」才把这次会话回调给详情页。
struct VodPlayerSheet: View {
    let target: PlayTarget
    let promptText: () -> String?
    let onConfirm: (PlayTarget) -> Void
    /// 播放位置回调（每 5 秒 + 退出时各一次）；只记位置，不触发打卡。
    let onProgress: (Double, Double) -> Void

    @State private var alertText = ""
    @State private var asked = false
    /// 填充模式（resizeAspectFill 裁切铺满）。不持久化：退出播放页回默认适配，不新增本地 key。
    @State private var fillMode = false
    /// 投屏（p15）：设备搜索 / 投屏状态。退出播放页时 finish() 断开连接。
    @StateObject private var cast = DLNACastModel()
    @State private var showCastPicker = false

    /* 在线弹幕（2026-12-19）：设置 / 状态 / 匹配加载都在这里驱动。
     * 未填 API 地址时不会发任何请求；失败只写状态行，不阻断播放。 */
    @ObservedObject private var danmakuStore = VodDanmakuStore.shared
    @StateObject private var danmaku = VodDanmakuController()
    @State private var danmakuPosition: Double = 0

    /* 修复 3（2026-12-16）：自绘按钮与控制层同显同隐。
     * 2026-12-19：填充 / 全屏移到播放器底部控制条右端，投屏仍在右上。
     * AVPlayerViewController 的控制层显隐没有公开回调，所以用
     * 「画面点按 + 与系统节奏对齐的自动收起计时器」同步：
     *   · 出现即开始 5 秒倒计时（系统控制层也是静置约 5 秒收起）；
     *   · 点画面切换显隐；暂停 / 播完时系统控制层常驻，这些按钮也常驻；
     *   · 收起后 allowsHitTesting(false)，点击落到画面上，由系统唤出控制层，不误触。 */
    @State private var controlsVisible = true
    @State private var isPlaying = false
    @State private var chromeHideTask: Task<Void, Never>?

    private static let chromeAutoHideSeconds: Double = 5
    private static let chromeFadeSeconds: Double = 0.25

    /// 画面重力：默认适配（整幅可见，源本身带黑边就还是黑边）；填充模式裁切铺满。
    private var gravity: AVLayerVideoGravity { fillMode ? .resizeAspectFill : .resizeAspect }

    var body: some View {
        ZStack {
            /* 播放画面铺满全屏（含状态栏 / 底部区域）；系统播放器控件自己处理安全区。 */
            GeometryReader { geo in
                VodPlayerView(url: target.url,
                              startAt: target.startAt,
                              gravity: gravity,
                              /* p15 修正：暂停绑定必须用 phoneShouldPause（只在收到 dlnaStartPlay 后为 true），
                                * 不能用 isCasting —— 那个从「选设备」起就为 true，会让手机端过早静音。 */
                              paused: cast.phoneShouldPause,
                              onTap: { onControl in
                                  if onControl { keepChromeAlive() } else { toggleChrome() }
                              },
                              onPlayingChanged: { handlePlaybackState($0) },
                              onMilestone: { milestone in
                    guard !asked, milestone == target.promptOn, let text = promptText() else { return }
                    asked = true
                    alertText = text
                },
                              onProgress: onProgress,
                              onTime: { pos, _ in
                                  // 0.5 秒一次；差太小不刷新，避免没必要的重绘。
                                  if abs(pos - danmakuPosition) > 0.2 { danmakuPosition = pos }
                              })
                    .frame(width: geo.size.width, height: geo.size.height)
            }
            .ignoresSafeArea()

            /* 在线弹幕层（2026-12-19）：画面之上、控制层之下。
             * allowsHitTesting(false) 写在层里，点画面仍然交给播放器。 */
            if danmakuStore.settings.enabled, danmakuStore.settings.hasAPI {
                VodDanmakuLayer(engine: danmaku.engine, settings: danmakuStore.settings)
            }

            /* 修复六（2026-12-18）：自绘功能栏放进**安全区以内**，不再压状态栏 / 灵动岛。
             * 之前整个 ZStack 都 ignoresSafeArea，功能栏只留 14pt 顶距，正好盖住状态栏，
             * 点不到「全屏」；现在竖屏自然落在状态栏下方，横屏自动避开灵动岛与两侧安全区。
             * 画面本身仍然铺满（上面那个 GeometryReader 自己 ignoresSafeArea）。 */
            GeometryReader { geo in
                let wide = geo.size.width > geo.size.height
                VStack(spacing: 0) {
                    /* 2026-12-19：填充 / 全屏挪到下方控制条右端（见下面那排），
                     * 这里只保留「投屏」，位置不动。 */
                    HStack(spacing: 8) {
                        /* 弹幕状态行：已加载 N 条 / 未匹配 / 加载失败；未配置时提示去设置。 */
                        if let status = danmaku.state.text {
                            Text(status)
                                .scaledFont(11)
                                .foregroundColor(.white.opacity(0.9))
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .frame(minHeight: 28)
                                .background(Color.black.opacity(0.35))
                                .clipShape(Capsule())
                                .accessibilityIdentifier("player-danmaku-status")
                        }
                        Spacer(minLength: 0)
                        /* 投屏（p15）：DLNA 设备列表。系统 AirPlay 按钮由 AVPlayerViewController 提供，
                         * 这里不再加第二套 AVRoutePickerView。 */
                        playerChip("投屏") {
                            showCastPicker = true
                            keepChromeAlive()
                        }
                        .accessibilityIdentifier("player-cast-toggle")
                    }
                    .padding(.top, 8)
                    .padding(.leading, 16)
                    .padding(.trailing, 16)
                    .opacity(controlsVisible ? 1 : 0)
                    .allowsHitTesting(controlsVisible)
                    .accessibilityHidden(!controlsVisible)
                    .animation(.easeInOut(duration: Self.chromeFadeSeconds), value: controlsVisible)

                    Spacer(minLength: 0)

                    /* 投屏状态行（p15 修正）：连接中 / 投屏中 / 失败 三态。
                     * 空闲时整块 opacity 0 且不吃点击（不拆结构，避免外层重排）；
                     * 电视自己报的名字可能同名，IP 必须一起显示。 */
                    VStack(alignment: .leading, spacing: 8) {
                        if cast.phase == .connecting {
                            /* 已选设备、等电视响应：手机端**仍在播放**，不要静音。 */
                            HStack(spacing: 10) {
                                Text("正在连接：\(cast.castingName ?? "")（\(cast.castingHost ?? "")）…")
                                    .scaledFont(13, weight: .semibold)
                                    .foregroundColor(.white)
                                Button("取消") { cast.stopCasting() }
                                    .scaledFont(12, weight: .semibold)
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(Color.black.opacity(0.45))
                                    .clipShape(Capsule())
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("dlna-cancel-cast")
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.55))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        } else if cast.phase == .playing {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("正在投屏到：\(cast.castingName ?? "")（\(cast.castingHost ?? "")）")
                                        .scaledFont(13, weight: .semibold)
                                        .foregroundColor(.white)
                                    Text("电视已开始播放，手机端已停止播放")
                                        .scaledFont(11)
                                        .foregroundColor(.white.opacity(0.78))
                                }
                                Button("停止投屏") { cast.stopCasting() }
                                    .scaledFont(12, weight: .semibold)
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(Color.black.opacity(0.45))
                                    .clipShape(Capsule())
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("dlna-stop-cast")
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.55))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        /* 失败提示：独立一行，不复用打卡确认的 alertText（语义不同）。 */
                        if let error = cast.castError {
                            HStack(spacing: 10) {
                                Text(error)
                                    .scaledFont(11)
                                    .foregroundColor(.white.opacity(0.9))
                                    .fixedSize(horizontal: false, vertical: true)
                                Button("关闭") { cast.dismissError() }
                                    .scaledFont(12, weight: .semibold)
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    /* 28pt 正好卡在 HIG 最低值；32pt 是「高于最低值、不破横幅布局」的折中。 */
                                    .frame(height: 32)
                                    .background(Color.black.opacity(0.45))
                                    .clipShape(Capsule())
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("dlna-dismiss-error")
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.35))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .padding(.leading, 20)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(cast.isCasting || cast.castError != nil ? 1 : 0)
                    .allowsHitTesting(cast.isCasting || cast.castError != nil)
                    /* opacity 0 与 allowsHitTesting(false) 都挡不住 VoiceOver：
                     * 不加这一条，空闲时读屏仍能聚焦到看不见的「取消 / 停止投屏 / 关闭」。 */
                    .accessibilityHidden(!(cast.isCasting || cast.castError != nil))

                    /* 2026-12-19（wan 反馈）：填充 / 全屏从右上角挪到播放器底部控制条右端，
                     * 和进度条同一行；44pt 热区，竖屏 / 横屏都在安全区以内，避开状态栏与刘海 / 灵动岛。
                     * 仍与控制层同显同隐（见上面的 controlsVisible）。 */
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        /* 弹幕开关（2026-12-19）：底部控制条，44pt 热区；只控制显示，不发弹幕。 */
                        playerChip(danmakuStore.settings.enabled ? "弹幕开" : "弹幕",
                                   active: danmakuStore.settings.enabled) {
                            danmakuStore.setEnabled(!danmakuStore.settings.enabled)
                            keepChromeAlive()
                        }
                        .accessibilityIdentifier("player-danmaku-toggle")
                        .accessibilityValue(danmakuStore.settings.enabled ? "开" : "关")
                        playerChip(fillMode ? "适配" : "填充", active: fillMode) {
                            fillMode.toggle()
                            keepChromeAlive()
                        }
                        .accessibilityIdentifier("player-fill-toggle")
                        .accessibilityValue(fillMode ? "填充" : "适配")
                        playerChip(wide ? "竖屏" : "全屏", active: wide) {
                            PlayerOrientation.request(wide ? .portrait : .landscapeRight)
                            keepChromeAlive()
                        }
                        .accessibilityIdentifier("player-fullscreen-toggle")
                        .accessibilityValue(wide ? "横屏" : "竖屏")
                    }
                    .padding(.trailing, 16)
                    .padding(.bottom, 6)
                    .opacity(controlsVisible ? 1 : 0)
                    .allowsHitTesting(controlsVisible)
                    .accessibilityHidden(!controlsVisible)
                    .animation(.easeInOut(duration: Self.chromeFadeSeconds), value: controlsVisible)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            }
        }
        /* 播放页在屏上才放开横屏；退出时收回并把界面转回竖屏（规则见 PlayerOrientation）。
         * p15：退出播放页同时断开 DLNA，别留后台连接。 */
        .onAppear { PlayerOrientation.setPlaying(true) }
        .onAppear {
            /* 播放页刚出现时系统控制层是显的，自绘按钮也先显示，再跟着 5 秒静置收起。 */
            revealChrome(autoHide: true)
        }
        .onDisappear { PlayerOrientation.setPlaying(false) }
        .onDisappear { cast.finish() }
        .onDisappear { chromeHideTask?.cancel() }
        .onDisappear { danmaku.stop() }
        /* 在线弹幕：开关变化时加载 / 停止；位置与播放状态同步给轨道调度。 */
        .task(id: danmakuStore.settings.enabled) {
            if danmakuStore.settings.enabled {
                await danmaku.load(target: target, store: danmakuStore)
            } else {
                danmaku.stop()
            }
        }
        .onChange(of: danmakuPosition) { _, pos in
            danmaku.update(position: pos, playing: isPlaying)
        }
        .onChange(of: isPlaying) { _, playing in
            danmaku.update(position: danmakuPosition, playing: playing)
        }
        .sheet(isPresented: $showCastPicker) {
            DLNADevicePicker(model: cast, url: target.url)
        }
        .alert(alertText, isPresented: Binding(
            get: { !alertText.isEmpty },
            set: { if !$0 { alertText = "" } })) {
            Button("标记") {
                onConfirm(target)
                alertText = ""
            }
            Button("不改", role: .cancel) { alertText = "" }
        } message: {
            Text("只在你点「标记」时写打卡；剧集按逐集规则补齐前面的集，不会按时长自动标记。")
        }
    }

    // MARK: - 自绘按钮与控制层同步（修复 3）

    /// 显示自绘按钮；autoHide = 跟随系统节奏，5 秒后自动收起。
    private func revealChrome(autoHide: Bool) {
        chromeHideTask?.cancel()
        chromeHideTask = nil
        withAnimation(.easeInOut(duration: Self.chromeFadeSeconds)) { controlsVisible = true }
        guard autoHide else { return }
        chromeHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(Self.chromeAutoHideSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: Self.chromeFadeSeconds)) { controlsVisible = false }
        }
    }

    private func hideChrome() {
        chromeHideTask?.cancel()
        chromeHideTask = nil
        withAnimation(.easeInOut(duration: Self.chromeFadeSeconds)) { controlsVisible = false }
    }

    /// 画面点按：与系统控制层一致地切换显隐；在播时唤出后重新按 5 秒倒计时收起，
    /// 暂停时系统控制层常驻，这里唤出后也不再单独收起。
    private func toggleChrome() {
        if controlsVisible { hideChrome() } else { revealChrome(autoHide: isPlaying) }
    }

    /// 点了三个按钮之一：系统侧任何控制操作都会重置自动收起计时，这里同样续 5 秒。
    private func keepChromeAlive() {
        revealChrome(autoHide: isPlaying)
    }

    /// 播放层回报「在播 / 暂停」：只在真正切换时动作 ——
    /// 缓冲（.waitingToPlayAtSpecifiedRate 也算在播）不会把已收起的按钮又唤出来。
    /// 暂停（含投屏暂停、播完）时控制层常驻，按钮也常驻。
    private func handlePlaybackState(_ playing: Bool) {
        guard playing != isPlaying else { return }
        isPlaying = playing
        revealChrome(autoHide: playing)
    }

    /// 自绘功能按钮。修复六：热区至少 44×44pt（HIG 最低值），文字按钮也不能只靠一行小字；
    /// active 用底色变化给出「填充 / 全屏」当前状态的可见反馈，不是点了没反应。
    /// 自绘控件统一 44pt 触控目标（HIG 下限）。
    /// iPad 适配（2026-12-19）：这里**不按设备放大**——尺寸用 point 写死，通用 App 下 iPad 与
    /// iPhone 同量级；之前「按钮放大数倍」是 iPhone 兼容模式整体缩放，改 TARGETED_DEVICE_FAMILY 后消失。
    private func playerChip(_ title: String, active: Bool = false,
                            _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .scaledFont(12, weight: .semibold)
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 44)
                .background(active ? Color.white.opacity(0.30) : Color.black.opacity(0.45))
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// 系统 AVPlayerViewController 全屏播放（m3u8 / mp4 等由 AVFoundation 决定）。
/// 进度观察：每秒一次，≥90% 报 .ninety；播到结尾报 .ended；同一会话各只报一次。
/// 另外每 5 秒报一次位置（退出时补报最后一次），供「继续观看」使用。
struct VodPlayerView: UIViewControllerRepresentable {
    let url: URL
    var startAt: Double = 0
    /// 画面重力（p11 返工）：默认 resizeAspect 整幅可见；resizeAspectFill 裁切铺满。
    var gravity: AVLayerVideoGravity = .resizeAspect
    /// 投屏中（p15）：手机端暂停，避免电视与手机两头响。
    var paused: Bool = false
    /// 画面点按（修复 3）：参数 true = 点在系统控制按钮 / 滑杆上。
    /// 这类点击交给系统处理（不切换显隐），只把自动收起计时续上；
    /// 其它位置的点击与系统控制层一致地切换显隐。
    var onTap: ((Bool) -> Void)? = nil
    /// 播放状态变化（修复 3）：true = 在播，false = 暂停 / 播完。
    var onPlayingChanged: ((Bool) -> Void)? = nil
    let onMilestone: (VodMilestone) -> Void
    var onProgress: ((Double, Double) -> Void)? = nil
    /// 给在线弹幕用的高频时间回调（每 0.5 秒 + 拖动时）：(当前秒, 是否在播)。
    var onTime: ((Double, Bool) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url, startAt: startAt, onMilestone: onMilestone, onProgress: onProgress)
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        /* p15：播放会话建立前配置音频类别。
         * `.playback` 修的是「手机静音键开着时没声音」——soloAmbient 会被静音键压制；
         * 它**不解释**「AirPlay 只有音频、没有画面」：Apple 文档明确 soloAmbient 也支持 AirPlay 的
         * 镜像与非镜像变体，本补丁不改变 allowsExternalPlayback（保持默认 true）。
         * 只在这一个播放会话处配置，不在 App 启动处全局配置；UIBackgroundModes 是另一个决定，本批不加。
         * 用 try? ：配置失败不能影响正常播放。 */
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)

        let vc = AVPlayerViewController()
        let player = AVPlayer(url: url)
        context.coordinator.attach(player)
        context.coordinator.onTap = onTap
        context.coordinator.onPlayingChanged = onPlayingChanged
        context.coordinator.onTime = onTime
        /* 修复 3：系统控制层的显隐没有公开回调，这里挂一个**不吞事件**的点按识别器，
         * 与系统自身的点按手势并行识别 —— 点画面时系统控制层与自绘按钮一起显隐。 */
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        vc.view.addGestureRecognizer(tap)
        vc.player = player
        vc.videoGravity = gravity
        player.play()
        return vc
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.onPlayingChanged = onPlayingChanged
        context.coordinator.onTime = onTime
        uiViewController.videoGravity = gravity
        // 投屏开始 → 手机暂停；停止投屏 → 恢复手机播放（只恢复被投屏暂停过的那次）。
        context.coordinator.applyPause(paused, to: uiViewController.player)
    }

    static func dismantleUIViewController(_ uiViewController: AVPlayerViewController,
                                          coordinator: Coordinator) {
        coordinator.detach()
        uiViewController.player?.pause()
        uiViewController.player = nil
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private let url: URL
        private let startAt: Double
        private let onMilestone: (VodMilestone) -> Void
        private let onProgress: ((Double, Double) -> Void)?
        var onTap: ((Bool) -> Void)?
        var onPlayingChanged: ((Bool) -> Void)?
        var onTime: ((Double, Bool) -> Void)?
        private var player: AVPlayer?
        private var timeObserver: Any?
        private var jumpObserver: NSObjectProtocol?
        private var endObserver: NSObjectProtocol?
        private var statusObservation: NSKeyValueObservation?
        private var firedNinety = false
        private var firedEnded = false
        private var seeked = false
        private var pausedByCasting = false
        private var lastPosition: Double = 0
        private var lastDuration: Double = 0
        private var lastSavedPosition: Double = 0

        init(url: URL, startAt: Double,
             onMilestone: @escaping (VodMilestone) -> Void,
             onProgress: ((Double, Double) -> Void)?) {
            self.url = url
            self.startAt = startAt
            self.onMilestone = onMilestone
            self.onProgress = onProgress
            super.init()
        }

        func attach(_ player: AVPlayer) {
            self.player = player
            // 0.5 秒一次：既给「继续观看」节流用，也给弹幕做暂停 / 拖动同步。
            let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
            timeObserver = player.addPeriodicTimeObserver(forInterval: interval,
                                                         queue: .main) { [weak self] time in
                self?.tick(time)
            }
            if let item = player.currentItem {
                /* 拖动进度时 periodic observer 会暂停触发；用系统的时间跳变通知立即把
                 * 新位置报给弹幕层，避免拖动后弹幕还停在旧时间。 */
                jumpObserver = NotificationCenter.default.addObserver(
                    forName: AVPlayerItem.timeJumpedNotification,
                    object: item,
                    queue: .main) { [weak self] _ in
                        guard let self, let p = self.player else { return }
                        let secs = p.currentTime().seconds
                        guard secs.isFinite, secs >= 0 else { return }
                        self.onTime?(secs, p.timeControlStatus != .paused)
                    }
                endObserver = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime,
                    object: item,
                    queue: .main) { [weak self] _ in
                        guard let self, !self.firedEnded else { return }
                        self.firedEnded = true
                        self.onMilestone(.ended)
                    }
            }
            /* 修复 3：把「在播 / 暂停 / 播完」报给 SwiftUI，右上按钮据此决定是否常驻。
             * 用 timeControlStatus（.waitingToPlayAtSpecifiedRate 仍算在播，避免缓冲时闪出来）。 */
            statusObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] p, _ in
                let playing = p.timeControlStatus != .paused
                DispatchQueue.main.async { self?.onPlayingChanged?(playing) }
            }
        }

        /// 画面点按（修复 3）。点在系统控制按钮 / 滑杆上时交给系统，不切换自绘按钮 ——
        /// 否则点一下系统控件会把右上按钮误收起 / 误唤出，比常驻更乱；但仍续计时。
        @objc func handleTap(_ g: UITapGestureRecognizer) {
            var onControl = false
            if let host = g.view,
               let hit = host.hitTest(g.location(in: host), with: nil) {
                onControl = Self.isInsideControl(hit)
            }
            onTap?(onControl)
        }

        private static func isInsideControl(_ view: UIView) -> Bool {
            var cur: UIView? = view
            while let v = cur {
                if v is UIControl { return true }
                cur = v.superview
            }
            return false
        }

        /// 与系统自身的点按手势并行识别（不互相抢夺，不改系统控制层行为）。
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        private func tick(_ time: CMTime) {
            let secs = time.seconds
            guard secs.isFinite, secs >= 0 else { return }
            let playing = player?.timeControlStatus != .paused
            onTime?(secs, playing)

            // 续播：第一次拿到有效时间时跳一次；跳完等下一个 tick 再判断 90%
            if !seeked, startAt > 5 {
                if secs > 0.2 {
                    seeked = true
                    player?.seek(to: CMTime(seconds: startAt, preferredTimescale: 600))
                }
                return
            }

            guard let item = player?.currentItem else { return }
            let duration = item.duration
            // 直播 / 时长未知时 duration 不是数值：只记位置，不判断 90%（不猜、不弹）
            guard duration.isNumeric, duration.seconds > 0 else {
                remember(secs, 0)
                return
            }
            let total = duration.seconds
            remember(secs, total)
            if !firedNinety, secs / total >= 0.9 {
                firedNinety = true
                onMilestone(.ninety)
            }
        }

        /// 每 5 秒报一次位置；退出时由 detach 补报最后一次。
        private func remember(_ position: Double, _ duration: Double) {
            lastPosition = position
            lastDuration = duration
            guard abs(position - lastSavedPosition) >= 5 else { return }
            lastSavedPosition = position
            onProgress?(position, duration)
        }

        /// 只在投屏这条状态切换时动播放器；不因为其它 SwiftUI 状态变化而误 play / pause。
        func applyPause(_ paused: Bool, to player: AVPlayer?) {
            guard let player else { return }
            if paused {
                player.pause()
                pausedByCasting = true
            } else if pausedByCasting {
                pausedByCasting = false
                player.play()
            }
        }

        func detach() {
            if lastPosition > 0 { onProgress?(lastPosition, lastDuration) }
            if let o = timeObserver, let p = player { p.removeTimeObserver(o) }
            timeObserver = nil
            if let e = endObserver { NotificationCenter.default.removeObserver(e) }
            endObserver = nil
            if let j = jumpObserver { NotificationCenter.default.removeObserver(j) }
            jumpObserver = nil
            statusObservation?.invalidate()
            statusObservation = nil
            player = nil
        }
    }
}