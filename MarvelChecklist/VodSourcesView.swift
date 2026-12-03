import SwiftUI

/* 点播源管理：用户自己添加源，App 不内置任何源地址。
 * 源只存本机（VodSourceStore.storageKey），不进存档导出/导入。
 */
struct VodSourcesView: View {
    @ObservedObject private var store = VodSourceStore.shared
    /* 第六批第 1 步：一个 route 管两件模态（编辑 / 批量导入）。
     * 不并排挂两个 .sheet —— 同一层级的两个 sheet 会互相顶掉。 */
    @State private var route: Route?
    @State private var pendingDelete: VodSource?
    @State private var showDeleteConfirm = false

    private enum Route: Identifiable {
        case editor(VodSource?)
        case importer

        var id: String {
            switch self {
            case .editor(let s): return "editor-" + (s?.id ?? "new")
            case .importer: return "importer"
            }
        }
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            ScrollView {
                LazyVStack(spacing: 10) {
                    header

                    if store.sources.isEmpty {
                        emptyState
                    }

                    ForEach(store.sources) { s in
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
                    Button {
                        route = .editor(nil)
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            if !store.sources.isEmpty {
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
                VodImportSheet(store: store)
            }
        }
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("已保存 \(store.sources.count) 个源")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.text)
            Text("点右上角 + 添加接口地址；保存后会自动检测一次，失败也允许保存并如实显示状态。")
                .font(.system(size: 11))
                .foregroundColor(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 2)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("还没有点播源")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Theme.text)
            Text("App 不内置任何源地址。点右上角 +，填一个你有权访问的 MacCMS 接口地址（通常以 api.php/provide/vod/ 或 apijson.php 结尾）。")
                .font(.system(size: 12))
                .foregroundColor(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            Text("有清单链接或现成的一串地址？点右上角「导入」，一次批量添加并自动检测。")
                .font(.system(size: 11))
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
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                statusBadge(s.status)
                Spacer(minLength: 4)
            }

            Text(s.base)
                .font(.system(size: 10))
                .foregroundColor(Theme.dim)
                .lineLimit(2)
                .textSelection(.enabled)

            if let t = s.checkedAt, s.status != .checking {
                Text("上次检测 \(timeText(t))")
                    .font(.system(size: 9))
                    .foregroundColor(Theme.dim)
            }

            HStack(spacing: 16) {
                Button("编辑") { route = .editor(s) }
                    .foregroundColor(Theme.sub)
                Button("检测") { check(s.id) }
                    .foregroundColor(Theme.sub)
                Spacer()
                Button("删除") {
                    pendingDelete = s
                    showDeleteConfirm = true
                }
                .foregroundColor(Theme.red)
            }
            .font(.system(size: 11, weight: .medium))
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func statusBadge(_ st: VodStatus) -> some View {
        let color = statusColor(st)
        return Text(st.text)
            .font(.system(size: 9, weight: .medium))
            .foregroundColor(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.14))
            .clipShape(Capsule())
    }

    private func statusColor(_ st: VodStatus) -> Color {
        switch st {
        case .ok: return Color(red: 0.35, green: 0.72, blue: 0.50)
        case .unreachable: return Theme.orange
        case .invalid: return Theme.red
        case .checking: return Theme.sub
        case .unknown: return Theme.dim
        }
    }

    private func timeText(_ ms: Int) -> String {
        let f = DateFormatter()
        f.dateFormat = "M-d HH:mm"
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    private var legalNote: some View {
        Text("App 不内置、也不分发任何源地址。源由你自己添加，请只添加你有权访问的接口；源配置只存本机，不随存档导出/导入。")
            .font(.system(size: 10))
            .foregroundColor(Theme.dim)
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

    /// 单源检测：先把状态置为「检测中」，回来后只在地址没被改过时写结果。
    private func check(_ id: String) {
        guard let s = store.source(id: id) else { return }
        let base = s.base
        store.setStatus(id: id, status: .checking)
        Task {
            let st = await VodClient.shared.check(base: base)
            await MainActor.run {
                if store.source(id: id)?.base == base {
                    store.setStatus(id: id, status: st)
                }
            }
        }
    }

    private func recheckAll() {
        for s in store.sources { check(s.id) }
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
                Section("接口地址") {
                    TextField("https://example.test/api.php/provide/vod/", text: $base)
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
                    Text("App 不内置任何源地址。请只添加你有权访问的接口；源配置只存本机，不随存档导出。")
                        .font(.system(size: 11))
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
        onSave(n, b)
        dismiss()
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

    @State private var link = ""
    @State private var text = ""
    @State private var busy = false
    @State private var done = 0
    @State private var total = 0
    @State private var message: String?
    @State private var error: String?
    /* 第八批第 6 步：链接框与粘贴框各自能失焦，提交（下载/导入）时先收键盘。 */
    @FocusState private var focused: Field?

    private enum Field { case link, text }

    var body: some View {
        NavigationStack {
            Form {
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
                        .font(.system(size: 11))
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
                    Text("每行一个：「名称 | 接口地址」「名称,接口地址」或只有地址；名称缺省用域名。`#` 开头是注释。也支持 JSON 数组 [{\"name\":\"…\",\"url\":\"…\"}]。只接受 http/https；与现有源重复的会跳过。")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }

                if busy {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("正在检测 \(done) / \(total) 个源…")
                                .font(.system(size: 12))
                        }
                    }
                }
                if let m = message {
                    Section {
                        Text(m)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let e = error {
                    Section {
                        Text(e)
                            .font(.system(size: 12))
                            .foregroundColor(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .navigationTitle("批量导入点播源")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.immediately)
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

    private func importLink() async {
        error = nil
        message = nil
        let raw = trimmed(link)
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host?.isEmpty == false else {
            error = "链接要以 http:// 或 https:// 开头，并且能解析出域名"
            return
        }
        busy = true
        done = 0
        total = 0
        defer { busy = false }
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 20
            req.setValue("text/plain, application/json, */*", forHTTPHeaderField: "Accept")
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                error = "清单链接返回 HTTP \(http.statusCode)"
                return
            }
            guard let body = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .isoLatin1) else {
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
        let outcome = VodImport.parse(raw, existing: store.sources.map { $0.base })
        if let e = outcome.error {
            error = e
            return
        }

        var added: [VodSource] = []
        for entry in outcome.entries {
            added.append(store.add(name: entry.name, base: entry.base))
        }
        message = "导入 \(added.count) 个源，跳过 \(outcome.skipped) 个（重复或格式不对）。现有源未改动。"
        guard !added.isEmpty else { return }

        total = added.count
        done = 0
        for s in added { store.setStatus(id: s.id, status: .checking) }

        /* 限并发 3：20+ 个源逐个等 15 秒超时会堆成好几分钟，全并发又会把源站打爆。 */
        await withTaskGroup(of: (String, VodStatus).self) { group in
            var next = 0
            while next < 3 && next < added.count {
                let s = added[next]
                group.addTask {
                    let st = await VodClient.shared.check(base: s.base)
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
                        let st = await VodClient.shared.check(base: s.base)
                        return (s.id, st)
                    }
                    next += 1
                }
            }
        }
        message = "导入 \(added.count) 个源，跳过 \(outcome.skipped) 个（重复或格式不对）；检测已完成。"
    }
}