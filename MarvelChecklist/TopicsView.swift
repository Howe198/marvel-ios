import SwiftUI

/* 「专题」tab：5 个专题的目录（第八批第 5 步去重后）。
 * 对应小程序 pages/topics（专题索引页）。
 *
 * 2026-12-03 第七批第 4 步（wan：「专题栏里，应该全是专题，不是我的清单」
 * 「清单改为专题就行了，不用区分而已」）：
 *   · 不再分「专题区 / 全部清单区」，也去掉两套卡片样式 —— 一种卡、一套字号；
 *   · 先后顺序保持原样：专题在前、清单在后（这条是现有信息架构，不是新决定）；
 *   · 数据、打卡、进度口径全部不动，只动呈现。
 *
 * 2026-12-03 第八批第 5 步：按条目集合关系去重（两两关系表见 PR）。
 *   · 8 份清单里有 7 份与某个专题的条目集合相同或被完全包含 → 不再单独出卡（专题优先）；
 *   · 「我的片单」入口卡去掉（tab 栏已有「我的片单」）；
 *   · 仍是纯呈现层：清单数据、顺序、必看/选看筛选、打卡进度一概不动，
 *     点专题卡进去照样能拿到（单入口专题直接 redirect 到那份清单，点击步数不变）。
 *
 * 卡片上的口径仍与小程序 topics.js 的 renderTopics 一致：
 *   · 进度 = 该专题条目**按 id 去重**后的已看数（漫威两个子清单重叠 40 部，不能直接相加）
 *   · 「必看 X / Y」只给配置里含 must 入口的专题 —— 别的没有这个档
 *   · 「距上映还有 N 天」同样只给配了 countdown 的专题
 *   · 清单没有这两项，卡片上就不出现那一行（不摆空占位）
 * 点卡片：单子清单专题直接进清单（不是专题二级页），多子清单才进二级页。
 */
struct TopicsView: View {
    @ObservedObject private var store = DataStore.shared
    @ObservedObject private var progress = ProgressStore.shared
    /* iPad 适配（2026-12-19）：宽度决定目录卡列数（手机 1 / 竖屏 2 / 横屏 3）。 */
    @State private var pageWidth: CGFloat = 0

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()

                ScrollView {
                    LazyVStack(spacing: 12) {
                        header

                        if store.topics.isEmpty {
                            emptyState
                        }

                        /* 手机 1 列（与改造前逐条排布一致），iPad 铺成两 / 三列目录卡。 */
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12),
                                                 count: Layout.topicColumns(pageWidth)),
                                  spacing: 12) {
                            ForEach(cards) { card in
                                NavigationLink {
                                    destination(card)
                                } label: {
                                    CatalogCard(card: card)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, Layout.hPadding(pageWidth))
                    .padding(.top, 6)
                    .padding(.bottom, 24)
                    .contentColumn()
                }
            }
            .readPageWidth(into: $pageWidth)
            .navigationTitle("专题")
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(Theme.bg, for: .navigationBar)
        }
    }

    /* 目录项：专题与清单在这里长得一样，只有 id / 图标 / 进度 / 附加行不同。
     * 用两可的 topic / list 字段承接点击，避免再去按标题反查。 */
    fileprivate struct Catalog: Identifiable {
        let id: String
        let icon: String
        let tone: Color
        let title: String
        let done: Int
        let total: Int
        let meta: String
        /// 主题视觉：该专题/清单的第一张库内海报（真实片）。没有就是空串，卡片退回 emoji。
        let poster: String
        let topic: TopicDef?
        let list: ListDef?
    }

    /* 第八批第 5 步：这 7 份清单的条目集合，被同 tab 里的专题卡完全覆盖（相同或完全包含），
     * 目录里不再单独出卡 —— 保留优先级「专题 > 清单」。键名与 AppData/native-data.json 的 lists[].key 对齐。
     * 清单本体、顺序、必看/选看、打卡照旧；从专题卡进去仍在（单入口专题直接 redirect）。 */
    private static let listCardsAbsorbedByTopic: Set<String> = [
        "endgame",      // 40 部 ⊂ 漫威专题 62 部（也是「从没看过复联」的子集）
        "beginner",     // 与漫威专题同为 62 部
        "swOrder",      // 与星球大战专题同为 24 部
        "annualMovie",  // 39 部 ⊂ 2025 豆瓣年度榜单 99 部
        "annualTv",     // 60 部 ⊂ 2025 豆瓣年度榜单 99 部
        "emmy",         // 与艾美奖专题同为 20 部
        "appletv",      // 与 Apple TV+ 专题同为 92 部
    ]

    /// 专题在前、清单在后：顺序沿用第 2 步（2026-12-01）把清单搬进本 tab 时的排布。
    private var cards: [Catalog] {
        var out: [Catalog] = []

        for topic in store.topics {
            let s = summary(of: topic)
            out.append(Catalog(id: "t:" + topic.key,
                               icon: topic.icon.isEmpty ? "🎬" : topic.icon,
                               tone: Tone.color(topic.cls),
                               title: topic.title,
                               done: s.done,
                               total: s.total,
                               meta: metaLine(topic, s),
                               poster: posterOf(topic),
                               topic: topic,
                               list: nil))
        }

        /* 第八批第 5 步：清单卡只留「没被任何专题覆盖」的（当前为 0 张）；
         * 「我的片单」入口也不再出现在这里 —— tab 栏已经有同名 tab。 */
        for list in store.lists where !Self.listCardsAbsorbedByTopic.contains(list.key) {
            guard list.storageKey != WatchlistStore.storageKey else { continue }
            out.append(Catalog(id: "l:" + list.key,
                               icon: listIcon(list.key),
                               tone: listTone(list.key),
                               title: list.short.isEmpty ? list.title : list.short,
                               done: progress.count(list.storageKey),
                               total: totalOf(list),
                               meta: "",
                               poster: list.items.first?.cover ?? "",
                               topic: nil,
                               list: list))
        }
        return out
    }

    /// 专题卡的主题视觉：取第一个子清单的第一张海报（真实片，不挑不编）。
    private func posterOf(_ topic: TopicDef) -> String {
        for entry in topic.entries {
            if let cover = store.list(entry.list)?.items.first?.cover, !cover.isEmpty { return cover }
        }
        return ""
    }

    /// 该清单实际有多少条：静态清单用数据里的 count，我的片单数用户自建的那批。
    private func totalOf(_ list: ListDef) -> Int {
        list.storageKey == WatchlistStore.storageKey
            ? WatchlistStore.shared.entries.count
            : list.count
    }

    private var header: some View {
        Text("漫威补片 / 星球大战 / 年度榜单 / 艾美 / Apple TV+ 的完整清单")
            .scaledFont(12)
            .foregroundColor(Theme.sub)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 2)
    }

    /// 数据是旧版导出的（没有 topics) 时说明白，不留一片空白。
    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("这份数据里没有专题")
                .scaledFont(14, weight: .semibold)
                .foregroundColor(Theme.text)
            Text("AppData/native-data.json 是第 0 步之前导出的产物。重新跑 node tools/export-data.mjs 并重新打包即可。")
                .scaledFont(12)
                .foregroundColor(Theme.dimText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.top, 4)
    }

    /* 单子清单专题不开二级页 —— 小程序 topic.onLoad 对 entries.length === 1 直接 redirect
     * 到清单，理由写在 topics.js：「只有一个选择」的页面等于让用户白点一次。
     * 第七批第 4 步起：从专题进来的清单用大行（largeRows），从清单卡进来的仍是原尺寸。 */
    @ViewBuilder
    private func destination(_ card: Catalog) -> some View {
        if let topic = card.topic {
            if let only = topic.singleEntry, let list = store.list(only.list) {
                ListDetailView(list: list, largeRows: true)
            } else {
                TopicDetailView(topic: topic)
            }
        } else if let list = card.list {
            ListDetailView(list: list)
        }
    }

    private func summary(of topic: TopicDef) -> TopicSummary {
        let itemsOf: (String) -> [Item] = { key in store.list(key)?.items ?? [] }
        let stat = progress.topicStat(entries: topic.entries, itemsOf: itemsOf)

        // 必看进度取该专题里标了 must 的入口（漫威是 endgame）；多入口时按配置逐个取
        var mustDone = 0
        var mustTotal = 0
        for entry in topic.entries where entry.must {
            let r = progress.mustStat(entry.storageKey, itemsOf(entry.list))
            mustDone += r.done
            mustTotal += r.total
        }
        return TopicSummary(done: stat.done, total: stat.total, mustDone: mustDone, mustTotal: mustTotal)
    }

    /// 「必看 12 / 30 · 距上映还有 15 天」——两项都只对配了 must / countdown 的专题出现。
    private func metaLine(_ topic: TopicDef, _ summary: TopicSummary) -> String {
        let must = summary.mustTotal > 0 ? "必看 \(summary.mustDone) / \(summary.mustTotal)" : ""
        let cd = topic.entries.contains(where: { $0.countdown })
            ? (ProgressStore.daysToRelease.map { "距上映还有 \($0) 天" } ?? "") : ""
        return [must, cd].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// 清单自己的图标：语义按清单键映射（与第 2 步那套一致，不新造）。
    private func listIcon(_ key: String) -> String {
        switch key {
        case "endgame", "beginner": return "🦸"
        case "movies": return "🎬"
        case "swOrder": return "🌌"
        case "annualMovie": return "🏆"
        case "annualTv": return "📺"
        case "emmy": return "🎭"
        case "appletv": return "🍎"
        default: return "📄"
        }
    }

    private func listTone(_ key: String) -> Color {
        switch key {
        case "endgame", "beginner": return Theme.red
        case "movies": return Color(red: 0.35, green: 0.55, blue: 0.92)
        case "swOrder": return Color(red: 0.55, green: 0.44, blue: 0.95)
        case "annualMovie", "annualTv": return Color(red: 0.90, green: 0.65, blue: 0.25)
        case "emmy": return Color(red: 0.62, green: 0.50, blue: 0.92)
        case "appletv": return Color(red: 0.35, green: 0.72, blue: 0.50)
        default: return Theme.sub
        }
    }
}

struct TopicSummary {
    let done: Int
    let total: Int
    let mustDone: Int
    let mustTotal: Int

    var pct: Double { total == 0 ? 0 : min(1, Double(done) / Double(total)) }
}

/* 目录卡（专题与清单共用）：图标 + 标题 + 「已完成 / 总数」+ 进度条 + 可选说明行。
 * 配色跟着 Theme 走（小程序那张卡是白底，原生端从首版起就是深色卡片，不引新风格）。 */
private struct CatalogCard: View {
    let card: TopicsView.Catalog

    var body: some View {
        HStack(spacing: 12) {
            /* 主题视觉（第七批第 5 步）：46×46 的 emoji 块换成 52×78 的海报缩略图，
             * 不再是一排图标卡。海报读不到就退回 emoji —— 不贴假图。 */
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(card.tone.opacity(0.16))
                    .frame(width: 52, height: 78)
                if !card.poster.isEmpty, let img = PosterCache.shared.image(card.poster) {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 52, height: 78)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    Text(card.icon)
                        .scaledFont(26)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(card.title)
                    .scaledFont(16, weight: .semibold)
                    .foregroundColor(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(card.total == 0 ? "— / —" : "\(card.done) / \(card.total)")
                        .scaledFont(17, weight: .bold)
                        .foregroundColor(Theme.text)
                        .monospacedDigit()
                    Text(card.total == 0 ? "" : "已看")
                        .scaledFont(12)
                        .foregroundColor(Theme.sub)
                }

                if card.total > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.line)
                            Capsule().fill(Theme.red)
                                .frame(width: max(0, geo.size.width * card.pct))
                        }
                    }
                    .frame(height: 3)
                    .padding(.top, 1)
                }

                if !card.meta.isEmpty {
                    Text(card.meta)
                        .scaledFont(11)
                        .foregroundColor(card.meta.contains("距上映") ? Theme.redText : Theme.dimText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .scaledFont(13, weight: .semibold)
                .foregroundColor(Theme.dim)
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private extension TopicsView.Catalog {
    var pct: Double { total == 0 ? 0 : min(1, Double(done) / Double(total)) }
}

/* 专题卡的图标底色：取小程序 topics.js 的 tone/cls 语义（marvel 红 / sw 紫 / annual 琥珀 /
 * emmy 紫 / appletv 绿）。深色底上不用小程序那套浅色背景，改成同色系低透明度。 */
enum Tone {
    static func color(_ key: String) -> Color {
        switch key {
        case "marvel": return Theme.red
        case "sw": return Color(red: 0.55, green: 0.44, blue: 0.95)
        case "annual": return Color(red: 0.90, green: 0.65, blue: 0.25)
        case "emmy": return Color(red: 0.62, green: 0.50, blue: 0.92)
        case "appletv": return Color(red: 0.35, green: 0.72, blue: 0.50)
        case "amber": return Color(red: 0.90, green: 0.65, blue: 0.25)
        case "blue": return Color(red: 0.35, green: 0.55, blue: 0.92)
        case "violet": return Color(red: 0.60, green: 0.48, blue: 0.93)
        case "green": return Color(red: 0.35, green: 0.72, blue: 0.50)
        default: return Theme.sub
        }
    }
}
