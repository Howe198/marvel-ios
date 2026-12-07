import Foundation
import SwiftUI

/* DLNA 投屏（p15）。
 *
 * 只做「把当前正在播放的这一集投到电视」：
 *   · 搜同一 Wi-Fi 下的 DLNA 电视，列表显示 friendlyName + modelName + IP；
 *   · 选中后把播放 URL **原样**交给电视（不加参数、不转码、不换格式）；
 *   · 收到 dlnaStartPlay 后才暂停手机端；播放页常驻状态行；
 *   · 停止投屏 / 退出播放页都会 `endDLNA`（Swift 侧 `end()`）断开。
 *
 * 刻意不做：投屏后的暂停 / 快进 / 音量、进度同步、剧集连播、投屏历史、
 * 记住上次设备、多设备管理、GetTransportInfo 轮询。
 *
 * 已知库行为（不改库源码）：
 *   · `upnpSearchErrorWithError:` 在 MRDLNA.m 里是空实现 —— 搜索失败不会有回调；
 *   · `upnpUndefinedResponse:postXML:` 是 @optional，MRDLNA 没实现它，
 *     `CLUPnPRenderer.m` 在网络错误 / data 为 nil 时最终只打 NSLog —— 投屏失败也没有回调；
 *   · `startDLNAAfterStop` 里 StopAction 的 success 与 failure 都会继续 initCLUPnPRenderer，
 *     所以 Stop 失败同样没有信号。**投屏失败只能靠我们自己做超时判断。**
 *   · `dlnaStartPlay` 只有一个触发点：电视对 Play 动作返回响应。它代表电视**接受了播放指令**，
 *     不代表电视真的出了画面 —— 电视不支持 m3u8、或 EXT-X-KEY 加密密钥取不到时仍会黑屏，
 *     App 侧探测不到，只能如实写进注释与 README。
 *   · `searchDLNAResult:` 在搜索窗口内会被多次调用，每次都是当前完整列表 → 每次整表刷新。
 */

/// 投屏阶段：唯一真值来源。不要再用第二个布尔值表示同一件事（会互相打架）。
enum CastPhase {
    /// 未投屏。
    case idle
    /// 已选设备、等电视响应；手机端**不暂停**。
    case connecting
    /// 收到 dlnaStartPlay；手机端暂停。
    case playing
}

final class DLNACastModel: NSObject, ObservableObject, DLNADelegate {
    /// 搜索窗口（秒）。MRDLNA 默认 5 秒；这里显式设置，超时判断也按它算。
    static let searchWindow: TimeInterval = 5
    /// 投屏超时（秒）。局域网 SOAP 往返通常远小于 1 秒，但电视处理 SetAVTransportURI 可能慢；
    /// 库内部设备描述的 semaphore 最长 15 秒是「搜索」阶段，不含在投屏阶段里。
    /// 先别调小：调小会把「电视慢但能播」误判成失败。
    static let castTimeout: TimeInterval = 12

    @Published private(set) var devices: [CLUPnPDevice] = []
    @Published private(set) var searching = false
    /// 搜索窗口已结束（用来显示「未发现设备」提示；库本身不会报错）。
    @Published private(set) var searchEnded = false
    @Published private(set) var castingName: String?
    @Published private(set) var castingHost: String?
    /// 投屏阶段。
    @Published private(set) var phase: CastPhase = .idle
    /// 投屏失败提示（超时等）。cast() 开始时清空；用户点「关闭」清空。
    @Published private(set) var castError: String?

    private var searchTimer: DispatchWorkItem?
    private var castTimer: DispatchWorkItem?

    /// 投屏流程进行中（含连接中）—— 决定播放页是否显示状态行。
    var isCasting: Bool { phase != .idle }
    /// 手机端是否该暂停 —— 播放页 `paused:` 绑定必须用这个，不能用 isCasting。
    /// 连接中不暂停：电视还没说「开始播放」，手机端继续播，避免白静音。
    var phoneShouldPause: Bool { phase == .playing }

    private var manager: MRDLNA { DLNABridge.manager }

    deinit {
        searchTimer?.cancel()
        castTimer?.cancel()
    }

    // MARK: - 设备搜索

    func beginSearch() {
        searchTimer?.cancel()
        devices = []
        searchEnded = false
        searching = true

        let dlna = manager
        dlna.delegate = self
        dlna.searchTime = Int(Self.searchWindow)
        dlna.startSearch()

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.searching = false
            self.searchEnded = true
        }
        searchTimer = work
        // 比搜索窗口多留 0.8 秒，等最后一批回调落地再判定「没搜到」。
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.searchWindow + 0.8,
                                      execute: work)
    }

    // MARK: - 投屏

    /// 选中设备：把当前播放 URL 原样交给电视。
    /// ObjC 侧的 `startDLNAAfterStop` 会先发 Stop 再设 URL 播放，README 也推荐投不出来时用它。
    /// 注意 Swift 侧名字：Clang importer 的 omit-needless-words 把 `DLNA` 当类型名词后缀剔除，
    /// 所以 `startDLNAAfterStop` → `startAfterStop()`、`endDLNA` → `end()`。库源码没写
    /// `NS_SWIFT_NAME`，改名纯粹来自编译器启发式；不要改库去绕开。
    func cast(url: URL, to device: CLUPnPDevice) {
        // 重入：先取消旧超时，再把上一次投屏收尾，别留半状态。
        castTimer?.cancel()
        castTimer = nil
        if phase != .idle {
            manager.end()
        }

        let name = displayName(of: device)
        phase = .connecting
        castingName = name
        castingHost = device.location?.host ?? ""
        castError = nil

        let dlna = manager
        dlna.delegate = self
        dlna.device = device
        dlna.playUrl = url.absoluteString
        dlna.startAfterStop()

        // 超时判断：库的失败回调是空实现，只能自己判。
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.phase == .connecting else { return }
            // 电视可能已收到 Stop / SetAVTransportURI，发个 Stop 收尾，别留半状态。
            self.manager.end()
            self.phase = .idle
            self.castingName = nil
            self.castingHost = nil
            self.castError = "电视（\(name)）没有开始播放。可能是电视不支持该视频格式（m3u8），或加密密钥无法获取。手机端继续播放。"
        }
        castTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.castTimeout, execute: work)
    }

    /// 停止投屏（用户主动点「停止投屏」/「取消」）。
    /// 手机端恢复播放由 phoneShouldPause 翻回 false 完成。
    func stopCasting() {
        castTimer?.cancel()
        castTimer = nil
        manager.end()
        phase = .idle
        castingName = nil
        castingHost = nil
        // 用户主动取消 / 停止投屏不算失败，不写 castError。
    }

    /// 退出播放页：断开投屏、停掉两个定时器、放开代理，别留后台连接。
    /// 注意：这里**不要**把 phase 复位成 .idle。模型随播放页一起销毁，不需要复位；
    /// 保持原值，phoneShouldPause 就不会在 teardown 期间从 true 翻成 false，
    /// 也就不会让 SwiftUI 多收到一次 `paused: false` 而闪一声。
    func finish() {
        searchTimer?.cancel()
        searchTimer = nil
        castTimer?.cancel()
        castTimer = nil
        if phase != .idle { manager.end() }
        manager.delegate = nil
        searching = false
    }

    /// 播放页「关闭」失败提示。
    func dismissError() {
        castError = nil
    }

    // MARK: - DLNADelegate

    /// 搜索窗口内会被多次调用；每次都是当前完整列表 → 每次整表刷新。
    /// ObjC 侧是 `- (void)searchDLNAResult:(NSArray *)devicesArray`，无 nullability 注解，
    /// 统一用 `[Any]?` + `?? []`，不显式写 `[Any]!` 去凑签名。
    @objc(searchDLNAResult:)
    func searchDLNAResult(_ devicesArray: [Any]?) {
        let list = (devicesArray ?? []).compactMap { $0 as? CLUPnPDevice }
        runOnMain { $0.apply(list) }
    }

    /// 电视已开始播放（接受了播放指令）：此时才暂停手机端。
    /// 该回调**不带参数**，库也不给请求 ID / 响应标识，所以无法区分它属于哪一次投屏请求。
    /// 因此只接受「连接中」阶段的成功回调：超时后、用户取消后、未投屏时，电视迟到的
    /// Play 响应一律丢弃 —— 否则会把已结束的投屏复活（手机莫名暂停、状态行空名字、
    /// 失败提示与「投屏中」并存）。
    /// 修不了的残留边界：刚点「取消」、紧接着又投另一台设备时，上一台设备迟到的响应
    /// 会被当成新设备的成功，手机端会提前暂停；此时点「停止投屏」即可恢复。
    /// 不用时间戳 / 计数器去猜（会引入新 bug），也不改 MRDLNA 源码。
    @objc(dlnaStartPlay)
    func dlnaStartPlay() {
        runOnMain { model in
            guard model.phase == .connecting else { return }
            model.castTimer?.cancel()
            model.castTimer = nil
            model.phase = .playing
        }
    }

    // MARK: - 列表行

    /// 列表行：给每台设备一个**永远唯一**的 ID。
    /// `uuid` 无 nullability 注解（Swift 侧 String!），SSDP 的 USN 可能为空**也可能重复**
    /// （两台电视上报同一个 USN 时，ForEach 会拿到重复 ID，SwiftUI 行为未定义），
    /// 所以三个分量一起参与：uuid 相同但 IP 不同能区分，都为空时靠序号兜底。
    struct DeviceRow: Identifiable {
        let id: String
        let device: CLUPnPDevice
    }

    var deviceRows: [DeviceRow] {
        devices.enumerated().map { index, device in
            let uuid = (device.uuid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // location 是完整设备描述 URL，不是纯 IP。
            let ip = device.location?.absoluteString ?? ""
            return DeviceRow(id: "\(uuid)|\(ip)|\(index)", device: device)
        }
    }

    // MARK: - 私有

    private func apply(_ list: [CLUPnPDevice]) {
        devices = list
        if !list.isEmpty { searchEnded = false }
    }

    private func runOnMain(_ body: @escaping (DLNACastModel) -> Void) {
        if Thread.isMainThread {
            body(self)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                body(self)
            }
        }
    }

    private func displayName(of device: CLUPnPDevice) -> String {
        let name = (device.friendlyName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        let model = (device.modelName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return model.isEmpty ? "电视" : model
    }
}

/// 投屏设备列表：最简 List，不分组 / 不排序 / 不收藏 / 不记住上次设备。
struct DLNADevicePicker: View {
    @ObservedObject var model: DLNACastModel
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if model.devices.isEmpty {
                    emptyState
                } else {
                    List {
                        ForEach(model.deviceRows) { row in
                            Button {
                                model.cast(url: url, to: row.device)
                                dismiss()
                            } label: {
                                deviceRow(row.device)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("dlna-device-row")
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("投屏到")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .onAppear { model.beginSearch() }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            if model.searchEnded {
                Text("未发现设备，请确认电视与手机在同一 Wi-Fi，且电视已开启 DLNA / 无线投屏")
                    .font(.system(size: 15))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Button("重新搜索") { model.beginSearch() }
                    .font(.system(size: 15, weight: .semibold))
            } else {
                ProgressView("正在搜索同一 Wi-Fi 下的电视…")
                    .font(.system(size: 15))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 三项都显示：friendlyName（电视自己报的名字）、modelName、IP。
    /// IP 不能省 —— 同品牌同型号的两台电视可能完全同名，只能靠 IP 区分。
    private func deviceRow(_ device: CLUPnPDevice) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(device.friendlyName ?? "未命名设备")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.primary)
            Text(device.modelName ?? "型号未知")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
            Text(device.location?.host ?? "IP 未知")
                .font(.system(size: 13, design: .monospaced))
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}