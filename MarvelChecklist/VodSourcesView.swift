import SwiftUI
import UniformTypeIdentifiers

/* 点播源管理：用户自己添加源，App 不内置任何源地址。
 * 源只存本机（VodSourceStore.storageKey），不进存档导出/导入。
 */
struct VodSourcesView: View {
    @ObservedObject private var store = VodSourceStore.shared
    @ObservedObject private var sub = VodSubscriptionStore.shared
    /* 双渠道（2026-12-18）：常规 / TVBox 两个列表分开显示，默认停在常规。
     * 从点播页空状态跳进来时带 initialChannel，直接落在对应列表。 */
    @State private var channel: VodChannel
    /* 第六批第 1 步：一个 route 管两件模态（编辑 / 批量导入）。
     * 不并排挂两个 .sheet —— 同一层级的两个 sheet 会互相顶掉。 */
    @State private var route: Route?
    @State private var pendingDelete: VodSource?
    @State private var showDeleteConfirm = false
    /// M5：全部重检的有界并发任务；退出页面时取消，别让检测继续打源站。
    @State private var recheckTask: Task<Void, Never>?
    /// M1：哪些源这次用的是过期缓存（下载失败回退），如实提示。
    @State private var staleNotice = ""

    init(initialChannel: VodChannel = .regular) {
        _channel = State(initialValue: initialChannel)
    }

    /// 当前渠道的源（含停用源，管理列表要能看到被停用的）。
    private var currentSources: [VodSource] { store.sources(in: channel) }
    /// 当前渠道启用的源（检测 / 计数只认它）。
    private var currentActive: [VodSource] { store.activeSources(in: channel) }

    private enum Route: Identifiable {
        case editor(VodSource?)
        case importer
        case subscription
        case sharedTVBox

        var id: String {
            switch self {
            case .editor(let s): return "editor-" + (s?.id ?? "new")
            case .importer: return "importer"
            case .subscription: return "subscription"
            case .sharedTVBox: return "shared-tvbox"
            }
        }
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            ScrollView {
                LazyVStack(spacing: 10) {
                    channelPicker
                    header
                    if channel == .regular {
                        DisclosureGroup("远程订阅（可选）") { subscriptionCard }
                            .scaledFont(13).foregroundColor(Theme.sub)
                    }

                    if currentSources.isEmpty {
                        emptyState
                    }

                    ForEach(currentSources) { s in
                        sourceCard(s)
                    }

                    legalNote
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
        }
        .navigationTitle("点播源")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 14) {
                    Button("导入") { route = .importer }
                    // 「+」只属于常规渠道：TVBox 的源只能由 TVBox 配置导入。
                    if channel == .regular {
                        Button {
                            route = .editor(nil)
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("新增点播源")
                    }
                }
            }
            if !currentActive.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button("全部重检") { recheckAll() }
                }
            }
        }
        .sheet(item: $route) { r in
            switch r {
            case .editor(let target):
                VodSourceEditor(source: target) { name, base in
                    save(target, name: name, base: base)
                }
            case .importer:
                VodImportSheet(store: store, initialChannel: channel)
            case .subscription:
                VodSubscriptionEditor(store: sub, sourceStore: store)
            case .sharedTVBox:
                VodImportSheet(store: store, initialChannel: .tvbox)
            }
        }
        /* 不在页面出现时自动同步：清单链接由用户自己配置，只有点「立即同步」才发请求。
         * 这既符合「App 不内置任何源地址」的口径，也避免每次进页面都打一次源站。 */
        .task {
            let names = VodJSRuleCache.shared.takeStaleNotices()
            if !names.isEmpty {
                staleNotice = "以下 JS 源本次用了过期规则缓存（下载失败回退）："
                    + names.joined(separator: "、")
            }
        }
        .onDisappear { recheckTask?.cancel() }
        .alert("删除这个点播源？", isPresented: $showDeleteConfirm) {
            Button("删除", role: .destructive) {
                if let s = pendingDelete { store.remove(id: s.id) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text(pendingDelete.map { "「\($0.name)」会从本机移除，不影响其他源。" } ?? "")
        }
    }

    // MARK: - 渠道切换

    /// 常规 / TVBox 两个列表各管各的，默认停在常规；计数按各自列表实时算。
    private var channelPicker: some View {
        Picker("渠道", selection: $channel) {
            Text("常规（\(store.sources(in: .regular).count)）").tag(VodChannel.regular)
            Text("TVBox（\(store.sources(in: .tvbox).count)）").tag(VodChannel.tvbox)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("vod-sources-channel")
    }

    // MARK: - 订阅区

    private var subscriptionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(subscriptionStatusText)
                    .scaledFont(13, weight: .semibold)
                    .foregroundColor(Theme.text)
                Spacer(minLength: 4)
                if sub.syncing {
                    ProgressView().scaleEffect(0.6).tint(Theme.dim)
                }
            }

            if !sub.settings.url.isEmpty {
                Text(sub.settings.url)
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }

            if let err = sub.settings.lastError, !err.isEmpty {
                Text("同步失败：\(err)")
                    .scaledFont(11)
                    .foregroundColor(Theme.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 14) {
                Button("立即同步") { Task { _ = await sub.sync() } }
                    .disabled(sub.syncing || sub.settings.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("订阅设置") { route = .subscription }
                Spacer()
            }
            .scaledFont(12, weight: .medium)
            .buttonStyle(.plain)
            .foregroundColor(Theme.sub)
            Button("统一索引中的 TVBox 订阅") { route = .sharedTVBox }
                .scaledFont(12, weight: .medium)
                .buttonStyle(.plain)
                .foregroundColor(Theme.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var subscriptionStatusText: String {
        let s = sub.settings
        if s.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "订阅：未设置订阅链接"
        }
        if sub.syncing { return "订阅：同步中…" }
        if let e = s.lastError, !e.isEmpty { return "订阅：同步失败" }
        if let t = s.lastSyncedAt {
            let n = store.activeSources.filter { $0.origin == .subscription }.count
            return "订阅：已同步 \(timeText(t)) · \(n) 个源"
        }
        return "订阅：尚未同步"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !staleNotice.isEmpty {
                Text(staleNotice)
                    .scaledFont(11)
                    .foregroundColor(Theme.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let err = store.lastWriteError, !err.isEmpty {
                Text("本机保存失败：\(err)")
                    .scaledFont(11)
                    .foregroundColor(Theme.redText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let err = store.loadError {
                VStack(alignment: .leading, spacing: 4) {
                    Text(err)
                        .scaledFont(11)
                        .foregroundColor(Theme.redText)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button("重试读取") { store.retryLoad() }
                            .scaledFont(11, weight: .semibold)
                            .foregroundColor(Theme.orange)
                        if store.storageBlocked {
                            Button("放弃损坏数据", role: .destructive) { store.discardCorruptData() }
                                .scaledFont(11)
                        } else {
                            Button("知道了") { store.clearLoadWarning() }
                                .scaledFont(11)
                                .foregroundColor(Theme.dimText)
                        }
                    }
                }
            }
            if let err = sub.loadError {
                VStack(alignment: .leading, spacing: 4) {
                    Text(err)
                        .scaledFont(11)
                        .foregroundColor(Theme.redText)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button("重试读取订阅设置") { sub.retryLoad() }
                            .scaledFont(11, weight: .semibold)
                            .foregroundColor(Theme.orange)
                        Button("放弃损坏数据", role: .destructive) { sub.discardCorruptData() }
                            .scaledFont(11)
                    }
                }
            }
            let total = store.sources.count
            Text("当前列表 \(currentSources.count) 个源" + (currentActive.count != currentSources.count ? "（启用 \(currentActive.count)）" : "")
                + " · 常规 \(store.sources(in: .regular).count) / TVBox \(store.sources(in: .tvbox).count)")
                .scaledFont(13, weight: .semibold)
                .foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(channel == .tvbox
                 ? "TVBox 列表的源只来自 TVBox 配置导入；它们只在点播页的 TVBox 渠道里出现。"
                 : "点右上角 + 添加接口地址；保存后会自动检测一次，失败也允许保存并如实显示状态。")
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
                .fixedSize(horizontal: false, vertical: true)
            if total != currentSources.count {
                Text("另一个渠道的源在对应列表里，两边的源、影片与播放线路互不相通。")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 2)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(channel == .tvbox ? "TVBox 列表还没有点播源" : "常规列表还没有点播源")
                .scaledFont(14, weight: .semibold)
                .foregroundColor(Theme.text)
            Text(channel == .tvbox
                 ? "点右上角「导入」会直接停在「TVBox 配置」页签；粘贴或从链接导入你自己的 TVBox 配置，type=1 MacCMS 与 type=3 的 .js 规则源都会进这个列表。"
                 : "App 不内置任何源地址。点右上角 +，填一个你有权访问的 MacCMS 接口地址（通常以 api.php/provide/vod/ 或 apijson.php 结尾）。")
                .scaledFont(12)
                .foregroundColor(Theme.dimText)
                .fixedSize(horizontal: false, vertical: true)
            Text(channel == .tvbox
                 ? "手动添加（+）、源清单导入、订阅同步的源一律归常规渠道，不会出现在这里。"
                 : "有清单链接或现成的一串地址？点右上角「导入」，默认停在「源清单」页签。")
                .scaledFont(11)
                .foregroundColor(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func sourceCard(_ s: VodSource) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(s.name)
                    .scaledFont(14, weight: .semibold)
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                originBadge(s.origin)
                if s.kind == .js { jsBadge }
                statusBadge(s.status)
                Spacer(minLength: 4)
            }

            Text(s.kind == .js ? "规则：\(s.base)" : s.base)
                .scaledFont(11)
                .foregroundColor(Theme.dimText)
                .lineLimit(2)
                .textSelection(.enabled)

            if s.kind == .js {
                if let e = s.jsEngine, !e.isEmpty {
                    Text("引擎：\(e)")
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
                Text("JS 规则源：规则按需下载并缓存 6 小时，引擎随 App 内置（MIT drpy2），不联网加载引擎。")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !s.isEnabled {
                Text(s.disabledReason ?? "已停用")
                    .scaledFont(11)
                    .foregroundColor(Theme.orange)
                if s.origin == .subscription {
                    Text("恢复启用后，清单再次移出它时仍会被停用；想永久保留请转为手动源。")
                        .scaledFont(11)
                        .foregroundColor(Theme.dimText)
                }
            }

            if let t = s.checkedAt, s.status != .checking {
                Text("上次检测 \(timeText(t))")
                    .scaledFont(11)
                    .foregroundColor(Theme.dimText)
            }

            HStack(spacing: 16) {
                if s.kind == .maccms {
                    if !s.isEnabled {
                        Button("恢复启用") { store.setEnabled(id: s.id, enabled: true) }
                            .foregroundColor(Theme.orange)
                    }
                    if s.origin == .subscription {
                        Button("转为手动源") { store.convertToManual(id: s.id) }
                            .foregroundColor(Theme.sub)
                    }
                    Button("编辑") { route = .editor(s) }
                        .foregroundColor(Theme.sub)
                    Button("检测") { check(s.id) }
                        .foregroundColor(Theme.sub)
                } else {
                    if !s.isEnabled {
                        Button("恢复启用") { store.setEnabled(id: s.id, enabled: true) }
                            .foregroundColor(Theme.orange)
                    }
                    Button("编辑") { route = .editor(s) }
                        .foregroundColor(Theme.sub)
                    Button("检测") { check(s.id) }
                        .foregroundColor(Theme.sub)
                }
                Spacer()
                Button("删除") {
                    pendingDelete = s
                    showDeleteConfirm = true
                }
                .foregroundColor(Theme.redText)
            }
            .scaledFont(11, weight: .medium)
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .opacity(s.isEnabled ? 1 : 0.55)
    }

    private func originBadge(_ o: VodSourceOrigin) -> some View {
        /* 前景与底色分开取色（同 tierBadge）：订阅徽标两支本来就过线，
         * 灰色那支必须把底色从 sub 换成 dim，否则 sub on sub@.14 只有 4.47。 */
        Text(o.text)
            .scaledFont(11, weight: .medium)
            .foregroundColor(o == .subscription ? Theme.orange : Theme.sub)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background((o == .subscription ? Theme.orange : Theme.dim).opacity(0.14))
            .clipShape(Capsule())
    }

    private var jsBadge: some View {
        Text("JS")
            .scaledFont(11, weight: .medium)
            .foregroundColor(Theme.sub)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.dim.opacity(0.14))
            .clipShape(Capsule())
    }

    private func statusBadge(_ st: VodStatus) -> some View {
        Text(st.text)
            .scaledFont(11, weight: .medium)
            .foregroundColor(statusFg(st))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(statusBg(st).opacity(0.14))
            .clipShape(Capsule())
    }

    /// 状态角标的**文字**色。invalid / unknown / checking 三支用提亮色换对比度。
    private func statusFg(_ st: VodStatus) -> Color {
        switch st {
        case .ok: return Color(red: 0.35, green: 0.72, blue: 0.50)
        case .unreachable: return Theme.orange
        case .invalid: return Theme.redText
        case .checking: return Theme.sub
        case .unknown: return Theme.dimText
        }
    }

    /// 状态角标的**底色**色。必须用原色（red / dim）@0.14：
    /// 拿提亮色做底会把对比度又拉回去（redText on redText@.14 = 4.43，dimText 只有 4.25）。
    private func statusBg(_ st: VodStatus) -> Color {
        switch st {
        case .ok: return Color(red: 0.35, green: 0.72, blue: 0.50)
        case .unreachable: return Theme.orange
        case .invalid: return Theme.red
        case .checking: return Theme.dim
        case .unknown: return Theme.dim
        }
    }

    private func timeText(_ ms: Int) -> String {
        let f = DateFormatter()
        f.dateFormat = "M-d HH:mm"
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    private var legalNote: some View {
        Text("App 不内置、也不分发任何源地址。订阅链接指向的清单由你自己维护，App 只按链接同步；可随时清空订阅（会一并删除由订阅同步的源）只用手动源。源配置只存本机，不随存档导出/导入。")
            .scaledFont(11)
            .foregroundColor(Theme.dimText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6)
    }

    private func save(_ existing: VodSource?, name: String, base: String) {
        if let s = existing {
            store.update(id: s.id, name: name, base: base)
            check(s.id)
        } else {
            let s = store.add(name: name, base: base)
            check(s.id)
        }
    }

    /// 单源检测：先把状态置为「检测中」，回来后只在源没被改过时写结果。
    /// MacCMS 走接口探测，JS 源走规则引擎（VodClient.check(source:) 里分流）。
    private func check(_ id: String) {
        guard let s = store.source(id: id) else { return }
        let probe = s
        store.setStatus(id: id, status: .checking)
        Task {
            let st = await VodClient.shared.check(source: probe)
            await MainActor.run {
                guard let now = store.source(id: id) else { return }
                if now.base == probe.base && now.jsRule == probe.jsRule {
                    store.setStatus(id: id, status: st)
                }
            }
        }
    }

    private func recheckAll() {
        recheckTask?.cancel()
        // 只重检当前列表：常规与 TVBox 的源互不牵连。
        let targets = currentActive
        guard !targets.isEmpty else { return }
        for s in targets { store.setStatus(id: s.id, status: .checking) }
        recheckTask = Task { @MainActor in
            await withTaskGroup(of: (String, VodStatus).self) { group in
                var next = 0
                while next < min(3, targets.count) {
                    let s = targets[next]; next += 1
                    group.addTask { (s.id, await VodClient.shared.check(source: s)) }
                }
                while let (id, status) = await group.next() {
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    store.setStatus(id: id, status: status)
                    if next < targets.count {
                        let s = targets[next]; next += 1
                        group.addTask { (s.id, await VodClient.shared.check(source: s)) }
                    }
                }
            }
        }
    }
}

// MARK: - 添加 / 编辑表单

private struct VodSourceEditor: View {
    let source: VodSource?
    let onSave: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var base: String
    @State private var error: String?
    /// H2：明文 http / URL 含凭据时先警告，用户确认后才保存。
    @State private var warning: String?
    @State private var pendingSave: (String, String)?
    /* 第八批第 6 步：两个输入框各自能失焦 —— 保存时收键盘、滚动时也收。 */
    @FocusState private var focused: Field?

    private enum Field { case name, base }

    init(source: VodSource?, onSave: @escaping (String, String) -> Void) {
        self.source = source
        self.onSave = onSave
        _name = State(initialValue: source?.name ?? "")
        _base = State(initialValue: source?.base ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("例如：我的源 A", text: $name)
                        .focused($focused, equals: .name)
                        .submitLabel(.next)
                        .onSubmit { focused = .base }
                }
                Section(source?.kind == .js ? "规则地址（.js，必须 HTTPS）" : "接口地址") {
                    TextField(source?.kind == .js
                              ? "https://example.test/rules/site.js"
                              : "https://example.test/api.php/provide/vod/",
                              text: $base)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($focused, equals: .base)
                        .submitLabel(.done)
                        .onSubmit {
                            focused = nil
                            save()
                        }
                }
                Section {
                    Text("App 不内置任何源地址。请只添加你有权访问的接口；订阅 / 手动源都只存本机，不随存档导出。")
                        .scaledFont(11)
                        .foregroundColor(.secondary)
                }
                if let e = error {
                    Section {
                        Text(e).foregroundColor(.red)
                    }
                }
            }
            .navigationTitle(source == nil ? "添加点播源" : "编辑点播源")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.immediately)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                }
            }
            .alert("保存前请确认", isPresented: Binding(
                get: { warning != nil },
                set: { if !$0 { warning = nil; pendingSave = nil } })) {
                Button("仍然保存") {
                    guard let p = pendingSave else { return }
                    warning = nil
                    pendingSave = nil
                    commit(name: p.0, base: p.1)
                }
                Button("取消", role: .cancel) { warning = nil; pendingSave = nil }
            } message: {
                Text(warning ?? "")
            }
        }
    }

    private func save() {
        focused = nil
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else {
            error = "名称不能为空"
            return
        }
        let lower = b.lowercased()
        guard (lower.hasPrefix("http://") || lower.hasPrefix("https://")),
              let u = URL(string: b), u.host?.isEmpty == false else {
            error = "地址要以 http:// 或 https:// 开头，并且能解析出域名"
            return
        }
        var warnings: [String] = []
        if lower.hasPrefix("http://") {
            warnings.append("这是明文 http 地址：连接可用，但流量不加密。"
                + "App 已按个人自用放行用户 http 源；只有 JS 规则文件仍强制 HTTPS。建议改用 https。")
        }
        if Self.containsCredential(b) {
            warnings.append("地址的 query 里带 token / key / password 一类的凭据。"
                + "源配置只存本机 UserDefaults（不进存档、不上传），但仍是明文；"
                + "建议去掉凭据或改用不需要凭据的地址。")
        }
        if !warnings.isEmpty {
            warning = warnings.joined(separator: "\n\n")
            pendingSave = (n, b)
            return
        }
        commit(name: n, base: b)
    }

    private func commit(name: String, base: String) {
        onSave(name, base)
        dismiss()
    }

    private static func containsCredential(_ raw: String) -> Bool {
        guard let comps = URLComponents(string: raw),
              let items = comps.queryItems else { return false }
        let keys: Set<String> = ["token", "access_token", "key", "apikey", "api_key",
                                 "auth", "authorization", "secret", "password", "passwd", "sign"]
        return items.contains { keys.contains($0.name.lowercased()) }
    }
}

// MARK: - 订阅设置

private struct VodSubscriptionEditor: View {
    @ObservedObject var store: VodSubscriptionStore
    /// 订阅源数量与一键删除都走同一份源 store，确认框里的 N 必须与实际删除集合一致。
    @ObservedObject var sourceStore: VodSourceStore
    @Environment(\.dismiss) private var dismiss
    @State private var url: String
    @State private var confirmClear = false
    @State private var confirmDeleteAll = false
    @State private var actionMessage: String?
    @State private var actionFailed = false

    init(store: VodSubscriptionStore, sourceStore: VodSourceStore) {
        _store = ObservedObject(wrappedValue: store)
        _sourceStore = ObservedObject(wrappedValue: sourceStore)
        _url = State(initialValue: store.settings.url)
    }

    /// 当前会被删除的源数量：只算 origin == .subscription（含已停用的）。
    private var subscriptionCount: Int { sourceStore.subscriptionSourceCount }

    var body: some View {
        NavigationStack {
            Form {
                Section("清单链接") {
                    TextField("https://example.test/sources.json", text: $url)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.done)
                        .onSubmit { save() }
                    Button("使用 Cue / iOS 统一链接") { url = VodSubscriptionStore.sharedCatalogURL }
                    Button("保存链接") { save() }
                        .disabled(trimmed(url) == store.settings.url)
                }

                Section {
                    Button("清空（关闭订阅）", role: .destructive) {
                        confirmClear = true
                    }
                    .disabled(store.settings.url.isEmpty && subscriptionCount == 0)

                    /* 一键删除：只删订阅同步来的源，保留订阅链接，方便下次重新同步。 */
                    Button("删除全部订阅源（\(subscriptionCount)）", role: .destructive) {
                        confirmDeleteAll = true
                    }
                    .disabled(subscriptionCount == 0)
                } footer: {
                    Text("只删除由订阅同步的源；手动源、已转为手动的源和 TVBox 导入的源不会被删除。")
                }

                if let msg = actionMessage {
                    Section {
                        Text(msg)
                            .scaledFont(11)
                            .foregroundColor(actionFailed ? .orange : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("subscription-action-status")
                    }
                }

                Section {
                    Text("订阅链接指向的清单由你自己维护，App 只按链接同步；同步只增、只停用，不删除手动源。清空订阅会一并删除由订阅同步的源（手动源、已转为手动的源、TVBox 源不受影响）。")
                        .scaledFont(11)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let err = store.settings.lastError, !err.isEmpty {
                    Section {
                        Text(err)
                            .scaledFont(11)
                            .foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let t = store.settings.lastSyncedAt {
                    Section {
                        Text("上次同步：\(timeText(t))")
                            .scaledFont(11)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("订阅设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .confirmationDialog("清空订阅并删除源？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清空并删除 \(subscriptionCount) 个订阅源", role: .destructive) {
                    performClear()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会清空订阅链接，并删除当前由订阅同步的 \(subscriptionCount) 个源。"
                     + "手动源、已转为手动的源和 TVBox 导入的源不会被删除。")
            }
            .confirmationDialog("删除全部订阅源？", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("删除 \(subscriptionCount) 个订阅源", role: .destructive) {
                    performDeleteAll()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只删除由订阅同步的源；手动源、已转为手动的源和 TVBox 导入的源不受影响。订阅链接会保留。")
            }
        }
    }

    private func trimmed(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        store.setURL(url)
        url = store.settings.url
        dismiss()
    }

    /// 清空订阅 = 清链接 + 删除订阅源；失败时源与链接都保持原样，只显示错误。
    private func performClear() {
        let n = subscriptionCount
        if let err = store.clear() {
            actionFailed = true
            actionMessage = "清空失败：\(err)"
            return
        }
        url = ""
        actionFailed = false
        actionMessage = n > 0 ? "已清空订阅，删除 \(n) 个订阅源。" : "已清空订阅。"
    }

    /// 一键删除订阅源：保留订阅链接，方便下次重新同步。
    private func performDeleteAll() {
        let n = subscriptionCount
        guard let removed = sourceStore.deleteSubscriptionSources() else {
            actionFailed = true
            actionMessage = "删除失败：\(sourceStore.lastWriteError ?? "保存失败，已回滚")"
            return
        }
        actionFailed = false
        actionMessage = "已删除 \(removed) 个订阅源（共 \(n) 个）。"
    }

    private func timeText(_ ms: Int) -> String {
        let f = DateFormatter()
        f.dateFormat = "M-d HH:mm"
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }
}

// MARK: - 批量导入（第六批第 1 步）

/* 两种入口共用一套解析：链接下载的文本 / 直接粘贴的文本。
 * 只增不减：导入只会 append；链接打不开、解析不出源时只报错，现有源不动。
 * 导入后逐个跑现有检测（限并发 3），状态仍由 VodStatus 如实显示。
 */
private struct VodImportSheet: View {
    @ObservedObject var store: VodSourceStore
    @Environment(\.dismiss) private var dismiss

    @State private var mode: Mode
    @State private var showJSONPicker = false
    @State private var link = ""
    @State private var text = ""
    @State private var tvboxLink = ""
    @State private var tvboxText = ""
    @State private var busy = false
    @State private var done = 0
    @State private var total = 0
    @State private var message: String?
    @State private var error: String?
    /// 修复二：TVBox 配置里出现 http 源时提示「明文连接、可用但不加密」，不再说会被 ATS 拦。
    @State private var tvboxWarning: String?
    @State private var pendingTVBox: (String, URL?)?
    @State private var sharedSubscriptions: VodTVBox.SharedIndex?
    @State private var sharedChoice: VodTVBox.SharedSubscription?
    @State private var sharedPreview: VodTVBox.SharedPreview?
    @State private var confirmSharedDownload = false
    @State private var confirmSharedImport = false
    /* 第八批第 6 步：链接框与粘贴框各自能失焦，提交（下载/导入）时先收键盘。 */
    @FocusState private var focused: Field?

    private enum Mode: String, CaseIterable {
        case list = "源清单"
        case tvbox = "TVBox 配置"
    }

    private enum Field { case link, text, tvboxLink, tvboxText }

    /// 从源管理页跳进来时按当前渠道直接停在对应页签：常规 → 源清单，TVBox → TVBox 配置。
    init(store: VodSourceStore, initialChannel: VodChannel = .regular) {
        _store = ObservedObject(wrappedValue: store)
        _mode = State(initialValue: initialChannel == .tvbox ? .tvbox : .list)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("导入方式", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                Section("本地 JSON（推荐）") {
                    Button("选择 JSON 文件") { focused = nil; showJSONPicker = true }
                        .disabled(busy)
                    Text("选择文件后填入编辑框，核对内容再导入，无需在线订阅。")
                        .scaledFont(11).foregroundColor(.secondary)
                }
                if mode == .list {
                    Section("从链接导入") {
                        TextField("https://example.test/sources.txt", text: $link)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .focused($focused, equals: .link)
                            .submitLabel(.go)
                            .onSubmit {
                                focused = nil
                                guard !busy, !trimmed(link).isEmpty else { return }
                                Task { await importLink() }
                            }
                        Button("下载并导入") {
                            focused = nil
                            Task { await importLink() }
                        }
                        .disabled(busy || trimmed(link).isEmpty)
                        Text("链接要直接返回清单文本或 JSON 数组（不是网页）。App 不内置任何源地址。")
                            .scaledFont(11)
                            .foregroundColor(.secondary)
                    }

                    Section("或粘贴清单") {
                        TextEditor(text: $text)
                            .frame(minHeight: 110)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .focused($focused, equals: .text)
                        Button("导入粘贴内容") {
                            focused = nil
                            Task { await run(text) }
                        }
                        .disabled(busy || trimmed(text).isEmpty)
                    }

                    Section("格式") {
                        Text("每行一个：「名称 | 接口地址」「名称,接口地址」或只有地址；名称缺省用域名。`#` 开头是注释。也支持 JSON 数组 [{\"name\":\"…\",\"url\":\"…\"}]。只接受 http/https；与现有源重复的会归到常规渠道，不再重复新增。")
                            .scaledFont(11)
                            .foregroundColor(.secondary)
                    }
                } else {
                    sharedTVBoxSection

                    Section("从链接导入 TVBox 配置") {
                        TextField("https://example.test/jsm.json", text: $tvboxLink)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .focused($focused, equals: .tvboxLink)
                            .submitLabel(.go)
                            .onSubmit {
                                focused = nil
                                guard !busy, !trimmed(tvboxLink).isEmpty else { return }
                                Task { await importTVBoxLink() }
                            }
                        Button("下载并导入") {
                            focused = nil
                            Task { await importTVBoxLink() }
                        }
                        .disabled(busy || trimmed(tvboxLink).isEmpty)
                        Text("解析 sites：type=1 MacCMS 直接导入并检测；type=3 的 .js 规则作为 JS 规则源导入并检测（规则按需下载缓存 6 小时）；csp_/JAR、直播、解析和其他类型跳过并计数。")
                            .scaledFont(11)
                            .foregroundColor(.secondary)
                    }

                    Section("或粘贴 TVBox 配置 JSON") {
                        TextEditor(text: $tvboxText)
                            .frame(minHeight: 130)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .focused($focused, equals: .tvboxText)
                        Button("导入粘贴内容") {
                            focused = nil
                            Task { await runTVBox(tvboxText, base: nil) }
                        }
                        .disabled(busy || trimmed(tvboxText).isEmpty)
                        Text("粘贴的配置没有链接可作基准，相对路径（如 ./js/规则.js）会跳过并计数；要导入它们请用上面的链接方式。")
                            .scaledFont(11)
                            .foregroundColor(.secondary)
                    }

                    Section("口径") {
                        Text("App 不内置任何源地址或配置链接；配置只由你自己提供，解析结果只存本机。导入只增不减，同名/同 URL 去重与现有清单导入一致。配置更新后重新导入即可跟上。")
                            .scaledFont(11)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if busy {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(total > 0 ? "正在检测 \(done) / \(total) 个源…" : "正在导入…")
                                .scaledFont(12)
                        }
                    }
                }
                if let m = message {
                    Section {
                        Text(m)
                            .scaledFont(12)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let e = error {
                    Section {
                        Text(e)
                            .scaledFont(12)
                            .foregroundColor(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .fileImporter(isPresented: $showJSONPicker, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
                loadLocalJSON(result)
            }
            .confirmationDialog("确认读取第三方订阅？", isPresented: $confirmSharedDownload,
                                titleVisibility: .visible, presenting: sharedChoice) { choice in
                Button("我确认有权使用，仅下载配置预览") {
                    Task { await fetchSharedConfiguration(choice) }
                }
                Button("取消", role: .cancel) { sharedChoice = nil }
            } message: { choice in
                Text(choice.name + "\n" + choice.url.absoluteString
                     + "\n仅读取配置 JSON，不探测源站、不播放、不执行规则。授权与可用性尚未核验。")
            }
            .confirmationDialog("保存停用草稿？", isPresented: $confirmSharedImport,
                                titleVisibility: .visible, presenting: sharedPreview) { preview in
                Button("保存停用草稿") { saveSharedDrafts(preview) }
                Button("取消", role: .cancel) {}
            } message: { preview in
                Text("只保存 \(preview.entries.count) 条 HTTPS 直连接口草稿。不会探测或启用，已有同地址源不会修改。之后请逐个核验并手动启用。")
            }
            .navigationTitle(mode == .list ? "批量导入点播源" : "导入 TVBox 配置")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.immediately)
            .alert("配置里有明文 http 源", isPresented: Binding(
                get: { tvboxWarning != nil },
                set: { if !$0 { tvboxWarning = nil; pendingTVBox = nil } })) {
                Button("仍然导入") {
                    guard let p = pendingTVBox else { return }
                    tvboxWarning = nil
                    pendingTVBox = nil
                    Task { await applyTVBox(p.0, base: p.1, allowInsecure: true) }
                }
                Button("取消", role: .cancel) { tvboxWarning = nil; pendingTVBox = nil }
            } message: {
                Text(tvboxWarning ?? "")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .disabled(busy)
                }
            }
        }
    }

    private func trimmed(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Unified TVBox index (read-only until two explicit confirmations)
    private var sharedTVBoxSection: some View {
        Section("Cue / iOS 统一 TVBox 订阅") {
            Button("读取统一索引") {
                focused = nil
                Task { await fetchSharedIndex() }
            }
            .disabled(busy)
            Text("统一索引只列订阅地址；不会自动下载子配置、执行脚本或检查播放源。")
                .scaledFont(11).foregroundColor(.secondary)
            if let index = sharedSubscriptions {
                if index.subscriptions.isEmpty {
                    Text("统一索引暂无有效 TVBox 订阅。")
                        .scaledFont(11).foregroundColor(.secondary)
                }
                ForEach(index.subscriptions) { entry in
                    Button {
                        sharedChoice = entry
                        sharedPreview = nil
                        confirmSharedDownload = true
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.name)
                            Text("外部配置 · 未核验 · " + (entry.url.host ?? ""))
                                .scaledFont(11).foregroundColor(.secondary)
                        }
                    }
                    .disabled(busy)
                }
                if index.rejected > 0 {
                    Text("已跳过 \(index.rejected) 条无效、重复或不兼容的订阅。")
                        .scaledFont(11).foregroundColor(.orange)
                }
            }
            if let preview = sharedPreview {
                Text("仅结构检查：\(preview.entries.count) 条 HTTPS 直连候选，跳过 \(preview.skipped) 条不兼容/重复项；未验证授权和可播放性。")
                    .scaledFont(11).foregroundColor(.secondary)
                ForEach(preview.entries, id: \.base) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.name)
                        Text(entry.base).scaledFont(11).foregroundColor(.secondary)
                            .textSelection(.enabled)
                    }
                }
                Button("将候选保存为停用草稿") { confirmSharedImport = true }
                    .disabled(busy || preview.entries.isEmpty)
            }
        }
        .accessibilityIdentifier("shared-tvbox-index")
    }

    @MainActor
    private func fetchSharedIndex() async {
        guard !busy, let url = URL(string: VodSubscriptionStore.sharedCatalogURL) else { return }
        busy = true
        defer { busy = false }
        error = nil
        message = nil
        sharedPreview = nil
        do {
            let resp = try await fetchSharedJSON(url)
            guard let index = VodTVBox.sharedIndex(resp) else {
                error = "统一索引格式异常，原有源保留。"; return
            }
            sharedSubscriptions = index
        } catch { self.error = "读取统一索引失败，原有源保留：\(error.localizedDescription)" }
    }

    @MainActor
    private func fetchSharedConfiguration(_ choice: VodTVBox.SharedSubscription) async {
        guard !busy, sharedSubscriptions?.subscriptions.contains(choice) == true else { return }
        busy = true
        defer { busy = false }
        error = nil
        message = nil
        sharedPreview = nil
        do {
            let data = try await fetchSharedJSON(choice.url)
            guard let preview = VodTVBox.previewSharedConfiguration(data) else {
                error = "配置无有效 sites 数组、格式异常或超限；不会递归读取其他订阅。原有源保留。"
                return
            }
            sharedPreview = preview
        } catch { self.error = "读取外部配置失败，原有源保留：\(error.localizedDescription)" }
    }

    private func fetchSharedJSON(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("application/json, text/plain", forHTTPHeaderField: "Accept")
        // Explicit config fetch only; stream-bound body, strict HTTPS and no redirects.
        let resp = try await VodHTTP.fetch(request, timeout: 20, maxBytes: VodJSLimits.maxFeedBytes,
                                           requireHTTPS: true, blockPrivateHosts: true,
                                           allowRedirects: false)
        guard resp.http.statusCode == 200, resp.http.url == url else {
            throw VodHTTPError.http(resp.http.statusCode)
        }
        return resp.data
    }

    @MainActor
    private func saveSharedDrafts(_ preview: VodTVBox.SharedPreview) {
        guard sharedPreview == preview, !preview.entries.isEmpty else { return }
        guard let result = store.importSharedTVBoxDrafts(preview.entries) else {
            error = "保存失败，原有源保持不变。"; return
        }
        message = "已保存 \(result.added) 条停用草稿，跳过 \(result.duplicate) 条重复源。无自动检测或启用。"
        sharedPreview = nil
    }

    private func loadLocalJSON(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: VodJSLimits.maxFeedBytes + 1) ?? Data()
            guard !data.isEmpty, data.count <= VodJSLimits.maxFeedBytes,
                  let raw = String(data: data, encoding: .utf8) else {
                error = "JSON 为空、超过大小上限或不是 UTF-8 文本"; return
            }
            let body = raw.hasPrefix("\u{FEFF}") ? String(raw.dropFirst()) : raw
            if mode == .list { text = body } else { tvboxText = body }
            error = nil
            message = "已读取本地 JSON，请核对内容后点击「导入粘贴内容」。"
        } catch { self.error = "读取文件失败：\(error.localizedDescription)" }
    }

    private func importLink() async {
        error = nil
        message = nil
        let raw = trimmed(link)
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "https",
              url.host?.isEmpty == false else {
            error = "远程配置链接必须使用 HTTPS；也可选择本地 JSON"
            return
        }
        busy = true
        done = 0
        total = 0
        defer { busy = false }
        do {
            var req = URLRequest(url: url)
            req.setValue("text/plain, application/json, */*", forHTTPHeaderField: "Accept")
            // H3：边下边计数，超过上限立即取消。
            let resp = try await VodHTTP.fetch(req,
                                               timeout: 20,
                                               maxBytes: VodJSLimits.maxFeedBytes,
                                               requireHTTPS: true,
                                               blockPrivateHosts: false)
            guard (200...299).contains(resp.http.statusCode) else {
                error = "清单链接返回 HTTP \(resp.http.statusCode)"
                return
            }
            guard let body = String(data: resp.data, encoding: .utf8)
                    ?? String(data: resp.data, encoding: .isoLatin1) else {
                error = "下载到的内容不是文本"
                return
            }
            await apply(body)
        } catch {
            self.error = "链接打不开：\(error.localizedDescription)"
        }
    }

    private func run(_ raw: String) async {
        error = nil
        message = nil
        busy = true
        defer { busy = false }
        await apply(raw)
    }

    @MainActor
    private func apply(_ raw: String) async {
        // 与已存源命中的条目不再直接跳过：它们要归到「常规」渠道（此前 TVBox 导入的同地址源也一样）。
        // 清单内部去重仍由 VodImport.parse 负责。
        let outcome = VodImport.parse(raw, existing: [])
        if let e = outcome.error {
            error = e
            return
        }

        var changed: [VodSource] = []
        var added = 0
        var moved = 0
        for entry in outcome.entries {
            let r = store.upsertMacCMS(name: entry.name, base: entry.base, channel: .regular)
            if r.added { added += 1 } else { moved += 1 }
            changed.append(r.source)
        }
        message = "新增 \(added) 个源，更新 \(moved) 个已有源的渠道（归常规），跳过 \(outcome.skipped) 个（格式不对）。现有源未删除。"
        guard !changed.isEmpty else { return }
        await checkAll(changed)
        message = "新增 \(added) 个源，更新 \(moved) 个已有源的渠道（归常规），跳过 \(outcome.skipped) 个（格式不对）；检测已完成。"
    }

    /// 导入后的逐个检测：限并发 3，状态仍由 VodStatus 如实显示。
    /// MacCMS 与 JS 源都走 VodClient.check(source:)，由它按 kind 分流。
    @MainActor
    private func checkAll(_ added: [VodSource]) async {
        total = added.count
        done = 0
        for s in added { store.setStatus(id: s.id, status: .checking) }

        await withTaskGroup(of: (String, VodStatus).self) { group in
            var next = 0
            while next < 3 && next < added.count {
                let s = added[next]
                group.addTask {
                    let st = await VodClient.shared.check(source: s)
                    return (s.id, st)
                }
                next += 1
            }
            while let r = await group.next() {
                store.setStatus(id: r.0, status: r.1)
                done += 1
                if next < added.count {
                    let s = added[next]
                    group.addTask {
                        let st = await VodClient.shared.check(source: s)
                        return (s.id, st)
                    }
                    next += 1
                }
            }
        }
    }

    // MARK: - TVBox 配置

    private func importTVBoxLink() async {
        error = nil
        message = nil
        let raw = trimmed(tvboxLink)
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "https",
              url.host?.isEmpty == false else {
            error = "远程配置链接必须使用 HTTPS；也可选择本地 JSON"
            return
        }
        busy = true
        done = 0
        total = 0
        defer { busy = false }
        do {
            var req = URLRequest(url: url)
            req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            // H3：边下边计数，超过上限立即取消。
            let resp = try await VodHTTP.fetch(req,
                                               timeout: 20,
                                               maxBytes: VodJSLimits.maxFeedBytes,
                                               requireHTTPS: true,
                                               blockPrivateHosts: false)
            guard (200...299).contains(resp.http.statusCode) else {
                error = "TVBox 配置链接返回 HTTP \(resp.http.statusCode)"
                return
            }
            guard let body = String(data: resp.data, encoding: .utf8)
                    ?? String(data: resp.data, encoding: .isoLatin1) else {
                error = "下载到的内容不是文本"
                return
            }
            await applyTVBox(body, base: url)
        } catch {
            self.error = "链接打不开：\(error.localizedDescription)"
        }
    }

    private func runTVBox(_ raw: String, base: URL?) async {
        error = nil
        message = nil
        busy = true
        defer { busy = false }
        await applyTVBox(raw, base: base)
    }

    @MainActor
    private func applyTVBox(_ raw: String, base: URL?, allowInsecure: Bool = false) async {
        // 已保存的同名/同 URL 源不在这里当重复跳过：由 upsertMacCMS 更新为 TVBox 渠道、移到 TVBox 列表。
        let outcome = VodTVBox.parse(raw, configBase: base)
        if let e = outcome.error {
            error = e
            return
        }

        let insecure = outcome.maccms.filter { $0.base.lowercased().hasPrefix("http://") }.count
        if insecure > 0 && !allowInsecure {
            pendingTVBox = (raw, base)
            tvboxWarning = "配置里有 \(insecure) 个明文 http 源。明文连接可用，但流量不加密；"
                + "App 已按个人自用放行用户 http 源（JS 规则文件仍强制 HTTPS）。"
            return
        }

        // 修复三（存量）：把之前误导入的配置 / 规则 / 页面链接标记为无效并停用（不删除）。
        let misimported = store.disableMisimportedLinks()
        var addedMac: [VodSource] = []
        var movedMac = 0
        for entry in outcome.maccms {
            let r = store.upsertMacCMS(name: entry.name, base: entry.base, channel: .tvbox)
            if r.added { addedMac.append(r.source) } else { movedMac += 1 }
        }
        var addedJS: [VodSource] = []
        var updatedJS: [VodSource] = []
        for j in outcome.js {
            let r = store.upsertJS(name: j.name, engine: j.engine, rule: j.rule)
            if r.added { addedJS.append(r.source) } else { updatedJS.append(r.source) }
        }
        // 配置重新导入 = 规则文件可能已经更新：强制丢掉这批规则的缓存（TTL 之外再兜一层）。
        // M2：已存在的 JS 源也要作废，否则重新导入后仍跑旧规则。
        if !outcome.js.isEmpty {
            VodJSRuleCache.shared.invalidate(ruleURLs: outcome.js.map { $0.rule })
        }

        var parts: [String] = []
        parts.append("MacCMS 新增 \(addedMac.count) 个 / 移入 TVBox \(movedMac) 个")
        parts.append("JS 规则源新增 \(addedJS.count) 个 / 更新 \(updatedJS.count) 个")
        if outcome.skippedJar > 0 { parts.append("跳过 JAR \(outcome.skippedJar) 个") }
        if outcome.skippedLive > 0 { parts.append("跳过直播 \(outcome.skippedLive) 个") }
        if outcome.skippedParse > 0 { parts.append("跳过解析 \(outcome.skippedParse) 个") }
        if outcome.skippedLink > 0 { parts.append("跳过配置/规则链接 \(outcome.skippedLink) 个") }
        if outcome.skippedInsecureRule > 0 {
            parts.append("跳过明文 http 规则 \(outcome.skippedInsecureRule) 个")
        }
        if outcome.skippedNonJS > 0 { parts.append("跳过非 .js 规则 \(outcome.skippedNonJS) 个") }
        if outcome.skippedOther > 0 { parts.append("跳过其他 \(outcome.skippedOther) 个") }
        if outcome.skippedDuplicate > 0 { parts.append("跳过重复 \(outcome.skippedDuplicate) 个") }
        if outcome.skippedRelative > 0 { parts.append("跳过相对路径 \(outcome.skippedRelative) 个") }
        if misimported > 0 { parts.append("标记误导入链接 \(misimported) 个无效") }
        let added = addedMac + addedJS + updatedJS
        var msg = "TVBox 配置：" + parts.joined(separator: "；") + "。"
        if !outcome.gaps.isEmpty {
            msg += "\n配置缺口：" + outcome.gaps.joined(separator: "；") + "。"
        }
        if insecure > 0 {
            msg += "\n提示：有 \(insecure) 个源是明文 http。明文连接可用，但流量不加密；"
                + "App 已按个人自用放行用户 http 源，JS 规则文件仍强制 HTTPS。"
        }
        if misimported > 0 {
            msg += "\n已把 \(misimported) 个误导入的配置/规则链接标记为无效（没有删除）；"
                + "如确需保留，可在源卡片上手动恢复。"
        }
        message = msg

        guard !added.isEmpty else {
            message = msg + "\n没有新源需要检测。"
            return
        }
        await checkAll(added)
        message = msg + "\nMacCMS 与 JS 源检测已完成。"
    }
}