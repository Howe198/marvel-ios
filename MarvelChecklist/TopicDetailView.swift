import SwiftUI

/* 专题二级页：一个专题下的若干子清单入口。
 * 对应小程序 pages/topic（单数）。只有多子清单的专题会走到这里 ——
 * 单子清单的专题在专题目录页就被直接送去清单了（判据见 TopicsView.destination）。
 *
 * 2026-12-03 第七批第 5 步「装修」（wan：上面大大的剧照，下面倒计时，再下面影片）：
 *   · 顶部一整幅通栏图（旗舰片海报 / 该专题第一张真实海报），底部渐变融进背景；
 *   · 标题压在图上，说明跟在标题下；
 *   · 只有漫威有倒计时（复联 5，2026-12-16，见 MarvelCountdown），其余专题不编日期；
 *   · 再往下才是子清单入口卡，顺序与进度口径完全不动。
 *
 * 每个入口显示：图标（插画优先，次字符）+ 标题 + 「已看 N / M」+ 说明 + 进度条。
 * 点进去是清单详情（第七批第 4 步起用大行），不是专题自己的列表 ——
 * 小程序 onEnter 同样是 navigateTo(list)。
 */
struct TopicDetailView: View {
    let topic: TopicDef

    @ObservedObject private var store = DataStore.shared
    @ObservedObject private var progress = ProgressStore.shared

    /// 头图 URL（只有配了旗舰的专题会去豆瓣取；其余恒为空，直接用库内海报）。
    @State private var heroURL: String = ""
    /// 头图主色（页面渐变跟着头图走；取不到图时保持背景色，不编色）。
    @State private var heroTint: Color = Theme.bg

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero

                    VStack(alignment: .leading, spacing: 12) {
                        if TopicTheme.flagship(topic.key) != nil {
                            countdownBlock
                        }

                        /* 第七批第 4 步：从专题进清单用大行（largeRows），并且给入口卡一个稳定标识 ——
                         * 截图测试要靠它拍「专题里的影片行」，不靠片名文字去碰运气。 */
                        ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
                            NavigationLink {
                                if let list = store.list(row.entry.list) {
                                    ListDetailView(list: list, largeRows: true)
                                }
                            } label: {
                                EntryCard(row: row)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("topic-entry-\(idx)")
                        }

                        Text("各清单进度独立记录，不会互相影响；数据都存在本机。")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.dimText)
                            .padding(.top, 6)
                            .padding(.horizontal, 2)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 28)
                }
            }
        }
        .navigationTitle(topic.navTitle.isEmpty ? topic.title : topic.navTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .task { heroURL = await TopicTheme.loadHero(topic.key) }
    }

    // MARK: - 头图

    /// 通栏头图 + 渐变 + 压在图上的标题。
    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            TopicHeroImage(url: heroURL,
                           fallbackPath: fallbackPoster,
                           fallbackTitle: topic.title,
                           height: 250,
                           onTint: { heroTint = $0 })
                .accessibilityIdentifier("topic-hero")

            LinearGradient(colors: [.clear, heroTint.opacity(0.55), Theme.bg],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 250)
                .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 6) {
                Text(topic.title)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(Theme.text)
                    .lineLimit(2)
                if !topic.tip.isEmpty {
                    Text(topic.tip)
                        .font(.system(size: 12))
                        .foregroundColor(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    /// 没有旗舰图时的兜底：该专题第一张库内海报（真实片）。
    private var fallbackPoster: String {
        for entry in topic.entries {
            if let cover = store.list(entry.list)?.items.first?.cover, !cover.isEmpty { return cover }
        }
        return ""
    }

    // MARK: - 倒计时

    /// 旗舰倒计时。口径与首页同一个 MarvelCountdown：
    /// 目标《复仇者联盟 5：毁灭之日》2026-12-16 00:00（来源：小程序 utils/lists.js 的 RELEASE）。
    /// 到点后 remaining 返回 nil，整块隐藏（与首页一致，不显示 0、不指向编出来的下一部）。
    private var countdownBlock: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            if let left = MarvelCountdown.remaining(now: ctx.date) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Text("旗舰")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.red)
                            .clipShape(Capsule())
                        Text(MarvelCountdown.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.text)
                            .lineLimit(1)
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(left.days)")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundColor(Theme.text)
                            .monospacedDigit()
                        Text("天")
                            .font(.system(size: 12))
                            .foregroundColor(Theme.sub)
                        Text(String(format: "%02d:%02d:%02d", left.hours, left.minutes, left.seconds))
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(Theme.text)
                            .monospacedDigit()
                    }

                    Text("\(MarvelCountdown.releaseText) · 日期与首页、小程序同一份")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.dimText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    // MARK: - 入口

    private struct Row: Identifiable {
        let entry: TopicEntry
        let done: Int
        let total: Int
        let mustDone: Int
        let mustTotal: Int
        var id: String { entry.list }
    }

    private var rows: [Row] {
        topic.entries.map { entry in
            let items = store.list(entry.list)?.items ?? []
            let must = progress.mustStat(entry.storageKey, items)
            return Row(entry: entry,
                       done: progress.count(entry.storageKey),
                       total: items.count,
                       mustDone: must.done,
                       mustTotal: must.total)
        }
    }

    private struct EntryCard: View {
        let row: Row

        private var pct: Double {
            row.total == 0 ? 0 : min(1, Double(row.done) / Double(row.total))
        }

        var body: some View {
            HStack(spacing: 12) {
                icon

                VStack(alignment: .leading, spacing: 4) {
                    Text(row.entry.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 4) {
                        Text("\(row.done)")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(Theme.text)
                            .monospacedDigit()
                        Text("/ \(row.total) 已看")
                            .font(.system(size: 12))
                            .foregroundColor(Theme.sub)
                    }

                    metaText

                    if row.total > 0 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.line)
                                Capsule().fill(Theme.red)
                                    .frame(width: max(0, geo.size.width * pct))
                            }
                        }
                        .frame(height: 3)
                        .padding(.top, 2)
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.dim)
            }
            .padding(14)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        /// 「必看 12 / 30 · 62 部全部按上映时间穿插 · 距上映还有 15 天」——
        /// 顺序与小程序 topic.js 一致：必看 → 配置里的 meta → 倒计时。
        @ViewBuilder
        private var metaText: some View {
            let parts = [
                row.mustTotal > 0 ? "必看 \(row.mustDone) / \(row.mustTotal)" : "",
                row.entry.meta,
                row.entry.countdown ? (ProgressStore.daysToRelease.map { "距上映还有 \($0) 天" } ?? "") : ""
            ].filter { !$0.isEmpty }
            if !parts.isEmpty {
                Text(parts.joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dimText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        /* 有插画用插画（漫威两张抠好的 PNG），没有就用配置里的字符图标。
         * 插画读不到就退回字符 —— 不留空块。 */
        @ViewBuilder
        private var icon: some View {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Tone.color(row.entry.tone).opacity(0.16))
                    .frame(width: 44, height: 44)
                if let img = PosterCache.shared.image(row.entry.img) {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 32, height: 32)
                } else {
                    Text(row.entry.icon.isEmpty ? "📄" : row.entry.icon)
                        .font(.system(size: 20))
                }
            }
        }
    }
}
