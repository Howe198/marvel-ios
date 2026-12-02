import SwiftUI

/* 点播源管理：用户自己添加源，App 不内置任何源地址。
 * 源只存本机（VodSourceStore.storageKey），不进存档导出/导入。
 */
struct VodSourcesView: View {
    @ObservedObject private var store = VodSourceStore.shared
    @State private var editor: EditorTarget?
    @State private var pendingDelete: VodSource?
    @State private var showDeleteConfirm = false

    private struct EditorTarget: Identifiable {
        let id = UUID()
        let source: VodSource?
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
                Button {
                    editor = EditorTarget(source: nil)
                } label: {
                    Image(systemName: "plus")
                }
            }
            if !store.sources.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button("全部重检") { recheckAll() }
                }
            }
        }
        .sheet(item: $editor) { target in
            VodSourceEditor(source: target.source) { name, base in
                save(target.source, name: name, base: base)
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
                Button("编辑") { editor = EditorTarget(source: s) }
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
                }
                Section("接口地址") {
                    TextField("https://example.test/api.php/provide/vod/", text: $base)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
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
