import SwiftUI

/* 清单详情：按 tier 分组（必看 / 选看），勾选即打卡。
 * 对应小程序 pages/list（2697 行）里「看 + 勾」这一层；
 * 筛选、搜索建议、烟花、备注、彩蛋计时都还没移植。 */
struct ListDetailView: View {
    let list: ListDef

    @ObservedObject private var progress = ProgressStore.shared

    private struct Group: Identifiable {
        let id: String
        let title: String
        let items: [Item]
    }

    /// 分档清单按「必看 → 选看」固定顺序；扁平清单不硬造分组，用源数据里的 flatTitle 当说明。
    /// 渲染用的条目：静态清单直接用，movies 换成用户自建那批（见 DataStore.displayItems）
    private var rows: [Item] { DataStore.shared.displayItems(list) }

    private var groups: [Group] {
        if list.tiers {
            let must = rows.filter { $0.tier == "must" }
            let opt = rows.filter { $0.tier != "must" }
            var out: [Group] = []
            if !must.isEmpty {
                out.append(Group(id: "must", title: list.tierLabels.must.isEmpty ? "必看" : list.tierLabels.must, items: must))
            }
            if !opt.isEmpty {
                out.append(Group(id: "opt", title: list.tierLabels.opt.isEmpty ? "选看" : list.tierLabels.opt, items: opt))
            }
            return out
        }
        return [Group(id: "all", title: list.flatTitle, items: rows)]
    }

    private var doneCount: Int {
        // 我的片单：只数用户自建那批里勾过的，避免历史上残留的无关 id 把分子撑大
        list.storageKey == WatchlistStore.storageKey
            ? rows.filter { progress.isDone(list.storageKey, $0.id) }.count
            : progress.count(list.storageKey)
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    header

                    if rows.isEmpty {
                        Text(list.storageKey == WatchlistStore.storageKey
                             ? "还没有添加影片 —— 回片单页的搜索框搜片名，进详情页点「加入我的片单」。"
                             : "这个清单还没有条目。")
                            .font(.system(size: 12))
                            .foregroundColor(Theme.dim)
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                    }

                    ForEach(groups) { group in
                        sectionHeader(group)

                        ForEach(group.items) { item in
                            row(item)
                        }
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .navigationTitle(list.short)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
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
                        .foregroundColor(Theme.red)
                }
                Text("已看 \(doneCount) / \(rows.count)")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
                    .monospacedDigit()
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private func sectionHeader(_ group: Group) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(group.title.isEmpty ? "全部" : group.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.text)
                Spacer()
                Text("\(group.items.count) 部")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private func row(_ item: Item) -> some View {
        ItemRowView(item: item, storageKey: list.storageKey, showsTierLabel: !list.tiers)
    }
}
