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
    /* 第七批第 4 步：专题里的行要放大（wan：「剧照很小，改大一点，高度跟首页剧照一样」）。
     * 用参数而不是再写一份行：打卡口径、存档键、烟花坐标都只有一份实现。
     * 默认 false —— 清单 tab 与「我的片单」的行尺寸一点不变。 */
    var large: Bool = false

    @ObservedObject private var progress = ProgressStore.shared
    @State private var rowFrame: CGRect = .zero

    private var done: Bool { progress.isDone(storageKey, item.id) }

    /* 大行尺寸：112×168 = 2:3，跟推荐页 3 列网格卡在 390pt 宽下的 114×171 基本对齐
     * （差 2pt 是为了不把标题栏挤到换行）。所有行同一尺寸，不随图源比例变。 */
    private var posterW: CGFloat { large ? 112 : 42 }
    private var posterH: CGFloat { large ? 168 : 60 }
    private var titleSize: CGFloat { large ? 17 : 14 }
    private var metaSize: CGFloat { large ? 12 : 11 }
    private var badgeSize: CGFloat { large ? 11 : 9 }
    private var circleSize: CGFloat { large ? 22 : 19 }
    private var chevronSize: CGFloat { large ? 14 : 12 }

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
                HStack(spacing: large ? 15 : 11) {
                    poster

                    VStack(alignment: .leading, spacing: large ? 6 : 3) {
                        /* 长片名（「复仇者联盟4：终局之战（加码臻享版）」）2 行显示：
                         * 不截成一行、也不缩字号硬塞；大行再补 fixedSize 让两行都排得下。 */
                        Text(item.title)
                            .font(.system(size: titleSize, weight: .medium))
                            .foregroundColor(done ? Theme.dim : Theme.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if !item.metaBase.isEmpty {
                            Text(item.metaBase)
                                .font(.system(size: metaSize))
                                .foregroundColor(Theme.dim)
                                .lineLimit(1)
                        }
                        /* 季集单独一行：这一行不再和片长抢宽度，「3 季 · 26 集」能显示完整。 */
                        if showsEpisodes {
                            Text(seasonsLine)
                                .font(.system(size: metaSize))
                                .foregroundColor(Theme.dim)
                                .lineLimit(1)
                            Text("已看 \(epDone) / \(epTotal) 集")
                                .font(.system(size: metaSize, weight: .medium))
                                .foregroundColor(epDone > 0 ? Theme.red : Theme.sub)
                                .monospacedDigit()
                        }
                        HStack(spacing: 8) {
                            Text("豆瓣 \(RateText.one(item.douban))")
                                .font(.system(size: metaSize))
                                .foregroundColor(Theme.sub)
                                .monospacedDigit()
                            if showsTierLabel && !item.tierLabel.isEmpty {
                                tierBadge
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: chevronSize, weight: .semibold))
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
                    .font(.system(size: circleSize))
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
        .padding(.horizontal, large ? 14 : 12)
        .padding(.vertical, large ? 12 : 9)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: large ? 12 : 10, style: .continuous))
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
            .font(.system(size: badgeSize, weight: .medium))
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
                .frame(width: posterW, height: posterH)
                .clipShape(RoundedRectangle(cornerRadius: large ? 8 : 5, style: .continuous))
        } else {
            // 缺封面不外链猜图：首字占位块，与清单详情同一口径
            RoundedRectangle(cornerRadius: large ? 8 : 5, style: .continuous)
                .fill(Theme.cardHi)
                .frame(width: posterW, height: posterH)
                .overlay(
                    Text(String(item.title.prefix(1)))
                        .font(.system(size: large ? 34 : 15, weight: .semibold))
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