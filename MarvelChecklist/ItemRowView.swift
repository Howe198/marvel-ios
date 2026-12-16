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
 *   · 整行（海报 + 文字 + 留白 + chevron）都是进详情的热区；
 *   · 只有行最右的圆圈改打卡状态，热区 44×44，不因为缩小点击区而误触；
 *   · 烟花起点仍取行坐标（勾选时从这一行炸开）。
 * 季集文案仍是单独一行，不出现「3 季 · 26…」被截断。
 *
 * 2026-12-04 第八批返工（p10 真机反馈）：大行的推荐理由/简介原来被贴到卡片底部、
 * 中间空一大段。根因是右侧文字列上加了「最小高度 = 海报高、顶部对齐」的 frame 约束
 * —— 文字撑不到海报高时由这个约束把列撑满，而 footer 又在列**外面**（HStack 下方），
 * 列尾到 footer 之间就是那段空白，卡片也被撑得比内容高。
 * 修法：大行改成**一列连续文字**（信息 → 推荐理由 → 简介，间距统一 5pt），footer 放进
 * 同一列、紧跟评分；卡片高度自然等于 max(海报 168, 文字列高)，不再有任何 minHeight。
 * 「展开」仍要独立命中，所以大行不再用 NavigationLink 包整行 —— 改成海报 / 文字列 /
 * chevron 三个等价热区，统一回调 onOpen，由列表页统一 push（行会被 LazyVStack 回收，
 * destination 挂在行上会在滚动后丢状态）。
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
    /// 大行的「进详情」回调（小行不用，仍走行内 NavigationLink）。
    var onOpen: (() -> Void)? = nil

    @ObservedObject private var progress = ProgressStore.shared
    @State private var rowFrame: CGRect = .zero
    /* 第八批第 2 步：简介默认截断 3 行，点「展开」在行内展开全文。
     * 只是这一行的渲染状态，不写任何存储 —— 换页回来就是收起的。 */
    @State private var introOpen = false

    private var done: Bool { progress.isDone(storageKey, item.id) }

    /* ---- B 档批次 1：尺寸常量跟随系统 Dynamic Type ----
     * `@ScaledMetric` 是属性包装器，只能声明成存储属性，所以先在下面这些基准值上挂包装器，
     * 再由计算属性派生 —— 大行 / 小行的比例关系（17/14、12/11 …）一点没丢。
     * 每个计算属性都夹了「至少等于原值」的下限：小档位（xSmall / Small）下 @ScaledMetric
     * 会返回比基准更小的数，不夹的话角标 / 小字会掉回 HIG 下限以下（A 档刚把角标补到 11pt）。
     * 基准取小行的原值（14 / 11 / 19 / 12 / 15），大行按原设计比例放大。
     *
     * ⚠️ 下面这些派生值**已经缩放过**，交给 `.scaledFont(unscaled:)` —— 不能用 `.scaledFont(_:)`，
     * 那个会当成未缩放基准再乘一次系数（AX3 下实测过度放大约 1.91 倍）。
     *
     * ⚠️ 海报宽高**故意不在这个清单里**：见下方 posterW / posterH 的注释。 */
    @ScaledMetric(relativeTo: .body) private var baseTitleSize: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var baseMetaSize: CGFloat = 11
    @ScaledMetric(relativeTo: .caption2) private var badgeBase: CGFloat = 12
    @ScaledMetric(relativeTo: .body) private var baseCircleSize: CGFloat = 19
    @ScaledMetric(relativeTo: .body) private var baseChevronSize: CGFloat = 12
    @ScaledMetric(relativeTo: .title2) private var placeholderBase: CGFloat = 34

    /* 大行尺寸：112×168 = 2:3，跟推荐页 3 列网格卡在 390pt 宽下的 114×171 基本对齐
     * （差 2pt 是为了不把标题栏挤到换行）。比例由 `17/14`、`12/11` 这类原比值表达，
     * 默认档位下算出来仍是原值。 */
    /// 大行按原设计比例放大、小行用原值。比例写成 `CGFloat(112) / 42` 这样的整数构造，
    /// 不写 2.6667 之类的小数近似（那是拍脑袋数），也不依赖 Double ↔ CGFloat 的隐式转换。
    private func sized(_ base: CGFloat, ratio: CGFloat) -> CGFloat { large ? base * ratio : base }

    /* ⚠️ 海报宽高**不跟随 Dynamic Type**（批次 1 修复，AX3 截图实测）。
     *
     * 批次 1 一开始给海报也挂了 @ScaledMetric，AX3 下海报从 112pt 涨到 241pt，
     * 把文字列从 171pt 挤到 42pt —— 40pt 的片名只够放一个汉字，整行变成竖排单字、
     * 字形横向被切掉一半（实测墨迹宽 18pt / 高 32.3pt，正常汉字应近似方形）。
     *
     * Dynamic Type 是给文字的：海报是图片，放大它不增加任何可读性，只会把文字挤没。
     * 改回固定值后 AX3 文字列恢复到 171pt，40pt 字号下约 4 字/行，布局回到完好状态。
     * 默认档位本来就是 112×168 / 42×60，这次改动对默认档位零影响。
     *
     * 这条口径对批次 2–6 同样适用：图片容器、头像、角标底色块等非文字元素
     * 一律不挂 @ScaledMetric。 */
    private var posterW: CGFloat { large ? 112 : 42 }
    private var posterH: CGFloat { large ? 168 : 60 }
    private var titleSize: CGFloat { sized(max(14, baseTitleSize), ratio: CGFloat(17) / 14) }
    /* 正文类最小 11pt（HIG 下限）。默认档位 11 / 12，大行仍是 +1 的层级差。 */
    private var metaSize: CGFloat { sized(max(11, baseMetaSize), ratio: CGFloat(12) / 11) }
    /* 角标字号：默认 12（大行）/ 11（小行）。**任何档位都不得低于 11pt** ——
     * `@ScaledMetric` 在小档位会返回更小的数，A 档刚把这里从 9 补到 11，不能被缩回去。 */
    private var badgeSize: CGFloat { max(11, large ? badgeBase : badgeBase - 1) }
    private var circleSize: CGFloat { sized(max(19, baseCircleSize), ratio: CGFloat(22) / 19) }
    private var chevronSize: CGFloat { sized(max(12, baseChevronSize), ratio: CGFloat(14) / 12) }
    /* 占位符首字：原内联三元 `large ? 34 : 15`（比例 34/15 ≈ 2.27），
     * 基准取的是大行的 34，所以小行要乘 15/34 而不是用 sized() 的放大方向。 */
    private var placeholderSize: CGFloat {
        large ? max(15, placeholderBase) : max(15, placeholderBase * CGFloat(15) / 34)
    }

    /// 季集结构：存档里的覆盖优先（与 HomeDetailView.seasons 同一口径），其次内置数据。
    private var seasons: [[String: Int]] {
        if let ov = progress.seasons[storageKey]?[item.id], !ov.isEmpty { return ov }
        return item.seasonList
    }

    private var epTotal: Int { SeasonMath.total(seasons) }

    private var epDone: Int {
        guard epTotal > 0 else { return 0 }
        /* 修复 1（2026-12-16）：整部已看（行尾打勾）时显示总集数，如 6/6。
         * 派生口径，不写逐集记录 —— 取消打勾后回到打勾前的逐集进度。 */
        return progress.effectiveEpisodeStats(storageKey, item.id, seasons: seasons).done
    }

    /// 有真实季集数据才显示集数行；「我的片单」里没有季集的老条目就只显示「剧集」形态。
    private var showsEpisodes: Bool { item.isSeries && epTotal > 0 }

    private var seasonsLine: String {
        item.seasonsText.contains("集") ? item.seasonsText : "共 \(epTotal) 集"
    }

    // MARK: - 第八批第 2 步：推荐理由 / 简介（只有大行显示）

    /// 简介：第 1 步导出时从豆瓣补的，没补到的就是空串（整段不显示，不留空位）。
    private var introText: String {
        (item.intro ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 推荐理由：**先用小程序 topics-data 里现成的 why**（86 条有真值，是人工写的）；
    /// 没有 why 的条目只按已有字段拼一句事实描述，不编剧情。
    /// 拼的是「档位 + 豆瓣分 + 类型 + 主演」—— 每一项都能在数据里对上，没有推断成分。
    private var reasonText: String {
        let w = item.why.trimmingCharacters(in: .whitespacesAndNewlines)
        if !w.isEmpty { return w }
        var parts: [String] = []
        if !item.tierLabel.isEmpty { parts.append(item.tierLabel) }
        if !item.d.isEmpty { parts.append("豆瓣 " + RateText.one(item.d)) }
        let gs = (item.genres ?? []).prefix(2).joined(separator: " / ")
        if !gs.isEmpty { parts.append(gs) }
        let cs = (item.cast ?? []).prefix(2).joined(separator: "、")
        if !cs.isEmpty { parts.append("主演 " + cs) }
        return parts.isEmpty ? "" : parts.joined(separator: "，") + "。"
    }

    private var hasFooter: Bool { !reasonText.isEmpty || !introText.isEmpty }

    /// 行脚：推荐理由 → 简介（截断 3 行 + 展开）。**放在文字列里面、紧跟评分** ——
    /// 「简介放最后」是顺序最后，不是位置贴底。间距与上方信息行一致（5pt）。
    @ViewBuilder
    private var footer: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !reasonText.isEmpty {
                Text(reasonText)
                    .scaledFont(12)
                    .foregroundColor(Theme.sub)
                    .lineSpacing(1)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("item-reason")
            }
            if !introText.isEmpty {
                Text(introText)
                    .scaledFont(12)
                    .foregroundColor(Theme.dimText)
                    .lineSpacing(2)
                    .lineLimit(introOpen ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("item-intro")
                Button {
                    withAnimation(.easeInOut(duration: 0.12)) { introOpen.toggle() }
                } label: {
                    Text(introOpen ? "收起" : "展开")
                        .scaledFont(11, weight: .medium)
                        .foregroundColor(Theme.redText)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("intro-toggle")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 文字列

    /// 片名（长片名 2 行）。
    /// 修复 2（2026-12-16）：标题是**唯一需要避让右上「>」/ 打勾圈**的一行，
    /// 其余文字（元信息 / 季集 / 已看集数 / 评分 / 简介）不再为右上控件让出整列宽度。
    private var titleText: some View {
        Text(item.title)
            .scaledFont(unscaled: titleSize, weight: .medium)
            .foregroundColor(done ? Theme.dimText : Theme.text)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// 标题以下的信息行：年份·类型·片长 → 季集 → 已看进度 → 评分+必看/选看。
    /// 大行与小行共用，只有间距不同（大行 5pt）。
    private var infoLines: some View {
        VStack(alignment: .leading, spacing: large ? 5 : 3) {
            if !item.metaBase.isEmpty {
                Text(item.metaBase)
                    .scaledFont(unscaled: metaSize)
                    .foregroundColor(Theme.dimText)
                    .lineLimit(1)
            }
            /* 季集单独一行：这一行不再和片长抢宽度，「3 季 · 26 集」能显示完整。 */
            if showsEpisodes {
                Text(seasonsLine)
                    .scaledFont(unscaled: metaSize)
                    .foregroundColor(Theme.dimText)
                    .lineLimit(1)
                Text("已看 \(epDone) / \(epTotal) 集")
                    .scaledFont(unscaled: metaSize, weight: .medium)
                    .foregroundColor(epDone > 0 ? Theme.redText : Theme.sub)
                    .monospacedDigit()
            }
            HStack(spacing: 8) {
                Text("豆瓣 \(RateText.one(item.douban))")
                    .scaledFont(unscaled: metaSize)
                    .foregroundColor(Theme.sub)
                    .monospacedDigit()
                if showsTierLabel && !item.tierLabel.isEmpty {
                    tierBadge
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 小行的整列文字（标题 + 信息行）；大行拆成 titleLine / infoLines 两段，见 largeRow。
    private var infoColumn: some View {
        VStack(alignment: .leading, spacing: large ? 5 : 3) {
            titleText
            infoLines
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 打卡圆圈：唯一能改打卡状态的地方，固定在行最右。
    private var checkCircle: some View {
        Button {
            toggle()
        } label: {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .scaledFont(unscaled: circleSize)
                .foregroundColor(done ? Theme.red : Theme.dim)
                /* 热区是 Apple 的硬下限，不跟字号缩：用 minWidth/minHeight，
                 * 字号放大时热区跟着变大，但任何档位都不小于 44×44。 */
                .frame(minWidth: 44, minHeight: 44)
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
        .accessibilityLabel(done ? "打卡：取消已看" : "打卡：标记已看")
        .accessibilityAddTraits(done ? .isSelected : [])
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .scaledFont(unscaled: chevronSize, weight: .semibold)
            .foregroundColor(Theme.dim)
            .frame(width: large ? 18 : 16, height: large ? 28 : 24, alignment: .top)
            .contentShape(Rectangle())
    }

    /// 大行的一个「进详情」热区。三个热区（海报 / 文字列 / chevron）等价，
    /// 都不包 footer —— 这样「展开」才能独立命中。
    private func openArea<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Button { onOpen?() } label: { content() }
            .buttonStyle(.plain)
    }

    var body: some View {
        Group {
            if large { largeRow } else { smallRow }
        }
        .padding(.horizontal, large ? 14 : 12)
        .padding(.vertical, large ? 12 : 9)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: large ? 12 : 10, style: .continuous))
        .padding(.horizontal, 16)
        .onPreferenceChange(RowFrameKey.self) { rowFrame = $0 }
    }

    /// 小行：清单 tab / 我的片单的老样子 —— 整行一个 NavigationLink，没有 footer。
    private var smallRow: some View {
        HStack(alignment: .center, spacing: 8) {
            NavigationLink {
                HomeDetailView(item: item, listKey: storageKey)
            } label: {
                HStack(alignment: .center, spacing: 11) {
                    poster
                    infoColumn
                    chevron
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("item-detail-link")

            checkCircle
        }
    }

    /// 大行：海报 + **一列连续文字**（信息 → 推荐理由 → 简介），全部顶对齐、间距 5pt。
    /// 卡片高 = max(海报 168, 文字列高)：不写 minHeight，列里也没有任何往下推的 Spacer。
    ///
    /// 修复 2（2026-12-16）：原来「>」和打勾圈与整列文字并排，HStack 里的 Spacer 与
    /// 撑满宽度的文字列平分剩余空间，导致简介提前换行、右上控件下方留出整列空白。
    /// 现在只有**标题行**与两个右上控件并排，其余文字 / 简介横向用满卡片可用宽度；
    /// 打勾圈仍是独立按钮（点圆圈只打卡、点其它区域进详情，口径不变）。
    private var largeRow: some View {
        HStack(alignment: .top, spacing: 15) {
            openArea { poster }

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 8) {
                    openArea {
                        titleText
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("item-detail-link")
                    openArea { chevron }
                    checkCircle
                }
                openArea {
                    infoLines
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("item-detail-link")
                if hasFooter { footer }
            }
        }
    }

    private func toggle() {
        let p: CGPoint? = rowFrame == .zero ? nil : CGPoint(x: rowFrame.midX, y: rowFrame.midY)
        progress.toggle(storageKey, item.id, at: p)
    }

    /// 档位角标：必看 / 选看（星战是数据里的主线 / 衍生）。
    /// must 用主色、其余用灰；扁平清单的「待看」也走这一套，不再是一行灰字。
    private var tierBadge: some View {
        /* 前景与背景必须分开取色：同一个变量会让底色跟着前景一起变亮，净对比度不动。
         * 前景用提亮色（redText / sub），底色用原色（red / dim）@0.14 ——
         * 合成后 5.02 / 4.92，都过 4.5:1；用亮色做底只有 4.43 / 4.47。 */
        let isMust = item.tier == "must"
        return Text(item.tierLabel)
            .scaledFont(unscaled: badgeSize, weight: .medium)
            .foregroundColor(isMust ? Theme.redText : Theme.sub)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background((isMust ? Theme.red : Theme.dim).opacity(0.14))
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
                        .scaledFont(unscaled: placeholderSize, weight: .semibold)
                        .foregroundColor(Theme.dimText)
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
