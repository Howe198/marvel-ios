import SwiftUI

/* 清单详情：按源数据的观影顺序平铺，必看 / 选看用档位角标区分，顶部可按档位筛选。
 *
 * 2026-12-01 第二批（p2 真机反馈）：
 *   · 不再「必看一段 → 选看一段」分组渲染 —— 分组会打乱源数据里交错的观影顺序；
 *     现在按 item.order 平铺，必看 / 选看自然交错（星战沿用数据里的「主线 / 衍生」）。
 *   · 顶部筛选：全部 / 必看 / 选看（星战是 全部 / 主线 / 衍生，文案取 tierLabels）。
 *   · 这一页从首版起就没有「已看沉底」；顺序优先，看完的条目仍留在原位。
 *     打卡记录、烟花、专题进度与统计口径全部不变（同一份 ProgressStore）。
 * 对应小程序 pages/list（2697 行）里「看 + 勾」这一层；
 * 搜索建议、备注、彩蛋计时都还没移植。 */
struct ListDetailView: View {
    let list: ListDef
    /// 专题里进来的清单用大行（第七批第 4 步）；清单 tab 进来的不带这个参数，保持原尺寸。
    var largeRows: Bool = false

    @ObservedObject private var progress = ProgressStore.shared

    /* 2026-12-04 第八批返工：大行改成按钮热区 + 回调，进详情由这一页统一 push。
     * 不把 destination 挂在行里 —— 行会被 LazyVStack 回收，滚动后状态会丢。 */
    @State private var openedItem: Item?

    private var detailPresented: Binding<Bool> {
        Binding(get: { openedItem != nil },
                set: { if !$0 { openedItem = nil } })
    }

    /// 档位筛选：只对分档清单出现；默认「全部」。
    private enum TierFilter: String, CaseIterable, Identifiable {
        case all, must, opt
        var id: String { rawValue }
    }

    @State private var filter: TierFilter = .all

    /// 渲染用的条目：静态清单直接用，movies 换成用户自建那批（见 DataStore.displayItems）。
    /// 分档清单按 order 平铺 —— 导出的数组本来就是观影顺序，order 是同序的显式字段，
    /// 这里再按 (order, 原下标) 排一次，避免以后导出顺序变化时静默错位。
    private var rows: [Item] {
        let base = DataStore.shared.displayItems(list)
        guard list.tiers else { return base }
        return base.enumerated()
            .sorted { a, b in
                if a.element.order != b.element.order { return a.element.order < b.element.order }
                return a.offset < b.offset
            }
            .map { $0.element }
    }

    private var visibleRows: [Item] {
        guard list.tiers else { return rows }
        switch filter {
        case .all: return rows
        case .must: return rows.filter { $0.tier == "must" }
        case .opt: return rows.filter { $0.tier != "must" }
        }
    }

    private var doneCount: Int {
        // 我的片单：只数用户自建那批里勾过的，避免历史上残留的无关 id 把分子撑大
        list.storageKey == WatchlistStore.storageKey
            ? rows.filter { progress.isDone(list.storageKey, $0.id) }.count
            : progress.count(list.storageKey)
    }

    /// 档位文案只从数据里的 tierLabels 取，不在这里另写一份「必看 / 选看」。
    private var mustLabel: String { list.tierLabels.must.isEmpty ? "必看" : list.tierLabels.must }
    private var optLabel: String { list.tierLabels.opt.isEmpty ? "选看" : list.tierLabels.opt }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    header

                    if list.tiers {
                        filterBar
                    }

                    if !list.tiers {
                        sectionHeader(title: list.flatTitle, count: rows.count)
                    }

                    if rows.isEmpty {
                        Text(list.storageKey == WatchlistStore.storageKey
                             ? "还没有添加影片 —— 回首页或「我的片单」页顶部的搜索框搜片名，进详情页点「加入我的片单」。"
                             : "这个清单还没有条目。")
                            .font(.system(size: 12))
                            .foregroundColor(Theme.dimText)
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                    }

                    ForEach(visibleRows) { item in
                        row(item)
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .navigationTitle(list.short)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        /* 大行点海报 / 文字 / chevron 都走这里进详情（同一份 HomeDetailView）。 */
        .navigationDestination(isPresented: detailPresented) {
            if let item = openedItem {
                HomeDetailView(item: item, listKey: list.storageKey)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(list.hero.h1.isEmpty ? list.title : list.hero.h1)
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(Theme.text)
            if !list.hero.sub.isEmpty {
                Text(list.hero.sub)
                    .font(.system(size: 12))
                    .foregroundColor(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if !list.hero.date.isEmpty {
                    Text(list.hero.date)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.redText)
                }
                Text("已看 \(doneCount) / \(rows.count)")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dimText)
                    .monospacedDigit()
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    /// 全部 / 必看 / 选看（星战是 主线 / 衍生）。标签取 tierLabels，不改数据。
    private var filterBar: some View {
        HStack(spacing: 8) {
            chip("全部", .all)
            chip(mustLabel, .must)
            chip(optLabel, .opt)
            Spacer(minLength: 6)
            Text("\(visibleRows.count) 部")
                .font(.system(size: 11))
                .foregroundColor(Theme.dimText)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
    }

    private func chip(_ title: String, _ value: TierFilter) -> some View {
        let on = filter == value
        return Button {
            filter = value
        } label: {
            Text(title)
                .font(.system(size: 12, weight: on ? .semibold : .regular))
                .foregroundColor(on ? .white : Theme.sub)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(on ? Theme.red : Theme.cardHi)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func sectionHeader(title: String, count: Int) -> some View {
        HStack {
            Text(title.isEmpty ? "全部" : title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.text)
            Spacer()
            Text("\(count) 部")
                .font(.system(size: 11))
                .foregroundColor(Theme.dimText)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private func row(_ item: Item) -> some View {
        var open: (() -> Void)? = nil
        if largeRows { open = { openedItem = item } }
        return ItemRowView(item: item, storageKey: list.storageKey, showsTierLabel: true,
                           large: largeRows, onOpen: open)
    }
}
