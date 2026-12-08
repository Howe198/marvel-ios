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
/// 播放地址的保守校验：只拒绝明确的非媒体扩展名；无扩展名 / php 之类交给 AVPlayer 试。
/// 非 http(s) 一律拒绝，并给「该地址不支持播放」提示，不静默失败。
enum VodPlaybackSupport {
    static func canPlay(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        let ext = url.pathExtension.lowercased()
        let bad: Set<String> = [
            "html", "htm", "jpg", "jpeg", "png", "gif", "webp",
            "css", "js", "json", "txt", "zip", "rar", "pdf",
        ]
        return !bad.contains(ext)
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

    /// 画面重力：默认适配（整幅可见，源本身带黑边就还是黑边）；填充模式裁切铺满。
    private var gravity: AVLayerVideoGravity { fillMode ? .resizeAspectFill : .resizeAspect }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            ZStack(alignment: .topTrailing) {
                VodPlayerView(url: target.url,
                              startAt: target.startAt,
                              gravity: gravity,
                              /* p15 修正：暂停绑定必须用 phoneShouldPause（只在收到 dlnaStartPlay 后为 true），
                                * 不能用 isCasting —— 那个从「选设备」起就为 true，会让手机端过早静音。 */
                              paused: cast.phoneShouldPause,
                              onMilestone: { milestone in
                    guard !asked, milestone == target.promptOn, let text = promptText() else { return }
                    asked = true
                    alertText = text
                },
                              onProgress: onProgress)
                    .frame(width: geo.size.width, height: geo.size.height)

                /* 播放页三个明确的控制按钮：
                 *   · 全屏 / 竖屏 —— requestGeometryUpdate 强制切方向，系统锁定旋转时也能进；
                 *   · 填充 / 适配 —— 源本身是 16:9 里套 2.35 画幅（四周黑边）时，填充裁切铺满。
                 * 常显，不做自动隐藏：AVPlayerViewController 是 UIKit 视图，SwiftUI 覆盖层
                 * 拿不到它控制层的显隐事件；常显比猜一个假的「点画面呼出」可靠。 */
                HStack(spacing: 8) {
                    playerChip(fillMode ? "适配" : "填充") { fillMode.toggle() }
                        .accessibilityIdentifier("player-fill-toggle")
                    playerChip(wide ? "竖屏" : "全屏") {
                        PlayerOrientation.request(wide ? .portrait : .landscapeRight)
                    }
                    .accessibilityIdentifier("player-fullscreen-toggle")
                    /* 投屏（p15）：DLNA 设备列表。系统 AirPlay 按钮由 AVPlayerViewController 提供，
                     * 这里不再加第二套 AVRoutePickerView。 */
                    playerChip("投屏") { showCastPicker = true }
                        .accessibilityIdentifier("player-cast-toggle")
                }
                .padding(.top, 14)
                .padding(.trailing, 24)

                /* 投屏状态行（p15 修正）：连接中 / 投屏中 / 失败 三态。
                 * 空闲时整块 opacity 0 且不吃点击（不拆 ZStack 结构，避免外层重排）；
                 * 电视自己报的名字可能同名，IP 必须一起显示。 */
                VStack(alignment: .leading, spacing: 8) {
                    if cast.phase == .connecting {
                        /* 已选设备、等电视响应：手机端**仍在播放**，不要静音。 */
                        HStack(spacing: 10) {
                            Text("正在连接：\(cast.castingName ?? "")（\(cast.castingHost ?? "")）…")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                            Button("取消") { cast.stopCasting() }
                                .font(.system(size: 12, weight: .semibold))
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
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white)
                                Text("电视已开始播放，手机端已停止播放")
                                    .font(.system(size: 11))
                                    .foregroundColor(.white.opacity(0.78))
                            }
                            Button("停止投屏") { cast.stopCasting() }
                                .font(.system(size: 12, weight: .semibold))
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
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                            Button("关闭") { cast.dismissError() }
                                .font(.system(size: 12, weight: .semibold))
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
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .opacity(cast.isCasting || cast.castError != nil ? 1 : 0)
                .allowsHitTesting(cast.isCasting || cast.castError != nil)
                /* opacity 0 与 allowsHitTesting(false) 都挡不住 VoiceOver：
                 * 不加这一条，空闲时读屏仍能聚焦到看不见的「取消 / 停止投屏 / 关闭」。 */
                .accessibilityHidden(!(cast.isCasting || cast.castError != nil))
            }
        }
        .ignoresSafeArea()
        /* 播放页在屏上才放开横屏；退出时收回并把界面转回竖屏（规则见 PlayerOrientation）。
         * p15：退出播放页同时断开 DLNA，别留后台连接。 */
        .onAppear { PlayerOrientation.setPlaying(true) }
        .onDisappear { PlayerOrientation.setPlaying(false) }
        .onDisappear { cast.finish() }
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

    private func playerChip(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(.black.opacity(0.45))
                .clipShape(Capsule())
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
    let onMilestone: (VodMilestone) -> Void
    var onProgress: ((Double, Double) -> Void)? = nil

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
        vc.player = player
        vc.videoGravity = gravity
        player.play()
        return vc
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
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

    final class Coordinator {
        private let url: URL
        private let startAt: Double
        private let onMilestone: (VodMilestone) -> Void
        private let onProgress: ((Double, Double) -> Void)?
        private var player: AVPlayer?
        private var timeObserver: Any?
        private var endObserver: NSObjectProtocol?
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
        }

        func attach(_ player: AVPlayer) {
            self.player = player
            let interval = CMTime(seconds: 1, preferredTimescale: 600)
            timeObserver = player.addPeriodicTimeObserver(forInterval: interval,
                                                         queue: .main) { [weak self] time in
                self?.tick(time)
            }
            if let item = player.currentItem {
                endObserver = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime,
                    object: item,
                    queue: .main) { [weak self] _ in
                        guard let self, !self.firedEnded else { return }
                        self.firedEnded = true
                        self.onMilestone(.ended)
                    }
            }
        }

        private func tick(_ time: CMTime) {
            let secs = time.seconds
            guard secs.isFinite, secs >= 0 else { return }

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
            player = nil
        }
    }
}