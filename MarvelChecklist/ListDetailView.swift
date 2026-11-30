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
    private var groups: [Group] {
        if list.tiers {
            let must = list.items.filter { $0.tier == "must" }
            let opt = list.items.filter { $0.tier != "must" }
            var out: [Group] = []
            if !must.isEmpty {
                out.append(Group(id: "must", title: list.tierLabels.must.isEmpty ? "必看" : list.tierLabels.must, items: must))
            }
            if !opt.isEmpty {
                out.append(Group(id: "opt", title: list.tierLabels.opt.isEmpty ? "选看" : list.tierLabels.opt, items: opt))
            }
            return out
        }
        return [Group(id: "all", title: list.flatTitle, items: list.items)]
    }

    private var doneCount: Int { progress.count(list.storageKey) }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    header

                    if list.items.isEmpty {
                        Text("这个清单还没有条目。原生端的新建 / 添加功能尚未移植。")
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
                Text("已看 \(doneCount) / \(list.count)")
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
        let done = progress.isDone(list.storageKey, item.id)

        return Button {
            progress.toggle(list.storageKey, item.id)
        } label: {
            HStack(spacing: 11) {
                poster(item)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(done ? Theme.dim : Theme.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if !item.meta.isEmpty {
                        Text(item.meta)
                            .font(.system(size: 11))
                            .foregroundColor(Theme.dim)
                            .lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        Text("豆瓣 \(item.douban)")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.sub)
                            .monospacedDigit()
                        if !item.tierLabel.isEmpty && !list.tiers {
                            Text(item.tierLabel)
                                .font(.system(size: 10))
                                .foregroundColor(Theme.dim)
                        }
                    }
                }

                Spacer(minLength: 6)

                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19))
                    .foregroundColor(done ? Theme.red : Theme.dim)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 16)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func poster(_ item: Item) -> some View {
        if let img = PosterCache.shared.image(item.cover) {
            Image(uiImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 42, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Theme.cardHi)
                .frame(width: 42, height: 60)
                .overlay(
                    Text(String(item.title.prefix(1)))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.dim)
                )
        }
    }
}
