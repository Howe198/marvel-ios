import Foundation
import SwiftUI

/* DLNA 投屏（p15）。
 *
 * 只做「把当前正在播放的这一集投到电视」：
 *   · 搜同一 Wi-Fi 下的 DLNA 电视，列表显示 friendlyName + modelName + IP；
 *   · 选中后把播放 URL **原样**交给电视（不加参数、不转码、不换格式）；
 *   · 投屏开始后手机端停止播放，播放页常驻「正在投屏到：名字（IP）」；
 *   · 停止投屏 / 退出播放页都会 endDLNA 断开。
 *
 * 刻意不做：投屏后的暂停 / 快进 / 音量、进度同步、剧集连播、投屏历史、
 * 记住上次设备、多设备管理。用户明确要求最小实现。
 *
 * 已知库行为（不改库源码）：
 *   · `upnpSearchErrorWithError:` 在 MRDLNA.m 里是空实现，搜索失败没有回调，
 *     所以「搜不到设备」只能自己用定时器判断；
 *   · `searchDLNAResult:` 在搜索窗口内会被多次调用，每次都是当前完整列表，
 *     因此每次都整表刷新，不做增量合并；
 *   · 电视自己上报的 friendlyName 可能同名，IP（device.location.host）必须显示。
 */
final class DLNACastModel: NSObject, ObservableObject, DLNADelegate {
    /// 搜索窗口（秒）。MRDLNA 默认 5 秒；这里显式设置，超时判断也按它算。
    static let searchWindow: TimeInterval = 5

    @Published private(set) var devices: [CLUPnPDevice] = []
    @Published private(set) var searching = false
    /// 搜索窗口已结束（用来显示「未发现设备」提示；库本身不会报错）。
    @Published private(set) var searchEnded = false
    @Published private(set) var castingName: String?
    @Published private(set) var castingHost: String?
    /// 收到 dlnaStartPlay 后置 true：手机端已按投屏要求停止播放。
    @Published private(set) var phonePlaybackStopped = false

    private var searchTimer: DispatchWorkItem?

    var isCasting: Bool { castingName != nil }

    private var manager: MRDLNA { DLNABridge.manager }

    deinit {
        searchTimer?.cancel()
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
    /// `startDLNAAfterStop` 会先发 Stop 再设 URL 播放，README 也推荐投不出来时用它。
    func cast(url: URL, to device: CLUPnPDevice) {
        castingName = displayName(of: device)
        castingHost = device.location?.host ?? ""
        phonePlaybackStopped = false

        let dlna = manager
        dlna.delegate = self
        dlna.device = device
        dlna.playUrl = url.absoluteString
        dlna.startDLNAAfterStop()
    }

    func stopCasting() {
        manager.endDLNA()
        castingName = nil
        castingHost = nil
        phonePlaybackStopped = false
    }

    /// 退出播放页：断开投屏、停掉搜索定时器、放开代理，别留后台连接。
    func finish() {
        searchTimer?.cancel()
        searchTimer = nil
        if isCasting { manager.endDLNA() }
        manager.delegate = nil
        castingName = nil
        castingHost = nil
        searching = false
    }

    // MARK: - DLNADelegate

    /// 搜索窗口内会被多次调用；每次都是当前完整列表 → 每次整表刷新。
    @objc(searchDLNAResult:)
    func searchDLNAResult(_ devicesArray: [Any]!) {
        let list = (devicesArray ?? []).compactMap { $0 as? CLUPnPDevice }
        runOnMain { $0.apply(list) }
    }

    /// 电视已开始播放：手机端停止播放（由播放页观察 isCasting 完成）。
    @objc(dlnaStartPlay)
    func dlnaStartPlay() {
        runOnMain { $0.phonePlaybackStopped = true }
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
                        ForEach(model.devices, id: \.uuid) { device in
                            Button {
                                model.cast(url: url, to: device)
                                dismiss()
                            } label: {
                                deviceRow(device)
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