import SwiftUI

/* 条目卡片的唯一实现：清单详情与专题详情共用。
 *
 * 为什么抽出来：专题页要求「在专题里勾选后回清单详情能看到同一条目已勾」，
 * 两处若各写一份卡片，勾选口径迟早会漂成两套。这里只有一份，状态永远按
 * (storageKey, item.id) 问 ProgressStore —— storageKey 由调用方传入，
 * 所以同一个 id 在专题和清单里走的**就是同一条记录**。
 *
 * 第五批第 3 步补的「详情」chevron 当时只让箭头能进详情，左侧点一下就打卡；
 * 第七批第 1 步按 wan 的真机反馈反过来（「应该点一下进入影片详情，而不是看完，
 * 应该是看完了再点最右边圆圈」）：
 *   · 整行（海报 + 文字 + chevron）都是进详情的热区；
 *   · 只有行最右的圆圈改打卡状态，热区 44×44，不因为缩小点击区而误触；
 *   · 烟花起点仍取行坐标（勾选时从这一行炸开）。
 * 季集文案仍是单独一行，不出现「3 季 · 26…」被截断。
 */
struct ItemRowView: View {
    let item: Item
    /// 该条目所属清单的存储键（mcu_endgame_v1 等）。专题页传的是子清单的键，不是专题自己的。
    let storageKey: String
    /// 行内是否显示档位角标（必看 / 选看，星战是主线 / 衍生）。
    /// 2026-12-01 第二批起清单详情改为平铺，分档也由行内角标表达，不再靠分组标题。
    /// 用 var 而不是 let：let + 默认值会被排除在 memberwise init 之外，调用方就传不进来了。
    var showsTierLabel: Bool = true

    @ObservedObject private var progress = ProgressStore.shared
    @State private var rowFrame: CGRect = .zero

    private var done: Bool { progress.isDone(storageKey, item.id) }

    /// 季集结构：存档里的覆盖优先（与 HomeDetailView.seasons 同一口径），其次内置数据。
    private var seasons: [[String: Int]] {
        if let ov = progress.seasons[storageKey]?[item.id], !ov.isEmpty { return ov }
        return item.seasonList
    }

    private var epTotal: Int { SeasonMath.total(seasons) }

    private var epDone: Int {
        guard epTotal > 0 else { return 0 }
        return progress.episodeStats(storageKey, item.id, seasons: seasons).done
    }

    /// 有真实季集数据才显示集数行；「我的片单」里没有季集的老条目就只显示「剧集」形态。
    private var showsEpisodes: Bool { item.isSeries && epTotal > 0 }

    private var seasonsLine: String {
        item.seasonsText.contains("集") ? item.seasonsText : "共 \(epTotal) 集"
    }

    var body: some View {
        HStack(spacing: 8) {
            /* 整行进详情：点海报、片名、留白、chevron 都算。 */
            NavigationLink {
                HomeDetailView(item: item, listKey: storageKey)
            } label: {
                HStack(spacing: 11) {
                    poster

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(done ? Theme.dim : Theme.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if !item.metaBase.isEmpty {
                            Text(item.metaBase)
                                .font(.system(size: 11))
                                .foregroundColor(Theme.dim)
                                .lineLimit(1)
                        }
                        /* 季集单独一行：这一行不再和片长抢宽度，「3 季 · 26 集」能显示完整。 */
                        if showsEpisodes {
                            Text(seasonsLine)
                                .font(.system(size: 11))
                                .foregroundColor(Theme.dim)
                                .lineLimit(1)
                            Text("已看 \(epDone) / \(epTotal) 集")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(epDone > 0 ? Theme.red : Theme.sub)
                                .monospacedDigit()
                        }
                        HStack(spacing: 8) {
                            Text("豆瓣 \(RateText.one(item.douban))")
                                .font(.system(size: 11))
                                .foregroundColor(Theme.sub)
                                .monospacedDigit()
                            if showsTierLabel && !item.tierLabel.isEmpty {
                                tierBadge
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.dim)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("item-detail-link")

            // 打卡圆圈：唯一能改打卡状态的地方，固定在行最右
            Button {
                toggle()
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19))
                    .foregroundColor(done ? Theme.red : Theme.dim)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    /* 记下这一行的屏幕坐标：勾选时烟花从这一行炸开，
                     * 而不是永远从屏幕正中（小程序用鼠标点坐标，这里取行的位置）。 */
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: RowFrameKey.self,
                                value: geo.frame(in: .global))
                        }
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("item-check-circle")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 16)
        .onPreferenceChange(RowFrameKey.self) { rowFrame = $0 }
    }

    private func toggle() {
        let p: CGPoint? = rowFrame == .zero ? nil : CGPoint(x: rowFrame.midX, y: rowFrame.midY)
        progress.toggle(storageKey, item.id, at: p)
    }

    /// 档位角标：必看 / 选看（星战是数据里的主线 / 衍生）。
    /// must 用主色、其余用灰；扁平清单的「待看」也走这一套，不再是一行灰字。
    private var tierBadge: some View {
        let tint = item.tier == "must" ? Theme.red : Theme.sub
        return Text(item.tierLabel)
            .font(.system(size: 9, weight: .medium))
            .foregroundColor(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(tint.opacity(0.14))
            .clipShape(Capsule())
    }

    @ViewBuilder
    private var poster: some View {
        if let img = PosterCache.shared.image(item.cover) {
            Image(uiImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 42, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else {
            // 缺封面不外链猜图：首字占位块，与清单详情同一口径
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


/// 取某一行的屏幕坐标（烟花从这一行炸开）
struct RowFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let n = nextValue()
        if n != .zero { value = n }
    }
}