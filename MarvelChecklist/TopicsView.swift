import SwiftUI

/* 「专题」tab：五个专题的入口卡。
 * 对应小程序 pages/topics（专题索引页）。
 *
 * 卡片上的口径与小程序 topics.js 的 renderTopics 一致：
 *   · 进度 = 该专题条目**按 id 去重**后的已看数（漫威两个子清单重叠 40 部，不能直接相加）
 *   · 「必看 X / Y」只给漫威（配置里必须是 must 的入口）—— 别的专题没有这个档
 *   · 「距上映还有 N 天」同样只给漫威主线
 * 点卡片：单子清单专题直接进清单（不是专题二级页），多子清单才进二级页。
 */
struct TopicsView: View {
    @ObservedObject private var store = DataStore.shared
    @ObservedObject private var progress = ProgressStore.shared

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

                        ForEach(store.topics) { topic in
                            NavigationLink {
                                destination(topic)
                            } label: {
                                TopicCard(topic: topic, summary: summary(of: topic))
                            }
                            .buttonStyle(.plain)
                        }

                        /* 8 个清单从首页移到这里（2026-12-01 第 2 步）：与 5 个专题并列。
                         * 专题卡在上、清单卡在下，是因为专题是对外的「入口」（漫威/星战这些，
                         * 点进去是二级页），而清单是具体的待看进度。
                         * 结构上不推翻现有实现：还是这一个 ScrollView + 同一套卡片样式。 */
                        if !store.lists.isEmpty {
                            listSection
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle("专题")
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(Theme.bg, for: .navigationBar)
        }
    }

    /// 清单区块：与专题卡同样的视觉，只是图标用清单自己的 emoji 语义（按清单键映射）。
    /// 点进去是清单详情（不是专题二级页）—— 与小程序「片单」tab 的行为一致。
    private var listSection: some View {
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("全部清单")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.text)
                Spacer()
                Text("\(store.lists.count) 份")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
                    .monospacedDigit()
            }
            .padding(.top, 10)

            ForEach(store.lists) { list in
                NavigationLink {
                    ListDetailView(list: list)
                } label: {
                    ListCard(list: list,
                             done: progress.count(list.storageKey),
                             total: totalOf(list))
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 该清单实际有多少条：静态清单用数据里的 count，我的片单数用户自建的那批。
    private func totalOf(_ list: ListDef) -> Int {
        list.storageKey == WatchlistStore.storageKey
            ? WatchlistStore.shared.entries.count
            : list.count
    }

    private var header: some View {
        Text("漫威补片 / 星球大战 / 年度榜单 / 艾美 / Apple TV+ 的完整清单")
            .font(.system(size: 12))
            .foregroundColor(Theme.sub)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 2)
    }

    /// 数据是旧版导出的（没有 topics) 时说明白，不留一片空白。
    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("这份数据里没有专题")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Theme.text)
            Text("AppData/native-data.json 是第 0 步之前导出的产物。重新跑 node tools/export-data.mjs 并重新打包即可。")
                .font(.system(size: 12))
                .foregroundColor(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.top, 4)
    }

    /* 单子清单专题不开二级页 —— 小程序 topic.onLoad 对 entries.length === 1 直接 redirect
     * 到清单，理由写在 topics.js：「只有一个选择」的页面等于让用户白点一次。 */
    @ViewBuilder
    private func destination(_ topic: TopicDef) -> some View {
        if let only = topic.singleEntry, let list = store.list(only.list) {
            ListDetailView(list: list)
        } else {
            TopicDetailView(topic: topic)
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
}

struct TopicSummary {
    let done: Int
    let total: Int
    let mustDone: Int
    let mustTotal: Int

    var pct: Double { total == 0 ? 0 : min(1, Double(done) / Double(total)) }
}

/* 专题目录卡：图标 + 标题 + 「已完成 / 总数」+ 进度条 + 说明行。
 * 配色跟着 Theme 走（小程序那张卡是白底，原生端从首版起就是深色卡片，不引新风格）。 */
private struct TopicCard: View {
    let topic: TopicDef
    let summary: TopicSummary

    /// 小程序里专题卡的底色取 topics.js 的 home.cls（marvel / sw / annual / emmy / appletv），
    /// 这里别再拿 key 当前缀判断 —— 直接用导出的 cls，两端读的是同一个字段。
    private var toneColor: Color { Tone.color(topic.cls) }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(toneColor.opacity(0.16))
                    .frame(width: 46, height: 46)
                Text(topic.icon.isEmpty ? "🎬" : topic.icon)
                    .font(.system(size: 22))
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(topic.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(summary.total == 0 ? "— / —" : "\(summary.done) / \(summary.total)")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(Theme.text)
                        .monospacedDigit()
                    Text(summary.total == 0 ? "" : "已看")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.sub)
                }

                if summary.total > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.line)
                            Capsule().fill(Theme.red)
                                .frame(width: max(0, geo.size.width * summary.pct))
                        }
                    }
                    .frame(height: 3)
                    .padding(.top, 1)
                }

                metaLine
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

    /// 「必看 12 / 30 · 距上映还有 15 天」——两项都只对配了 must / countdown 的专题出现。
    @ViewBuilder
    private var metaLine: some View {
        let must = summary.mustTotal > 0 ? "必看 \(summary.mustDone) / \(summary.mustTotal)" : ""
        let cd = topic.entries.contains(where: { $0.countdown })
            ? "距上映还有 \(ProgressStore.daysToRelease) 天" : ""
        let text = [must, cd].filter { !$0.isEmpty }.joined(separator: " · ")
        if !text.isEmpty {
            Text(text)
                .font(.system(size: 11))
                .foregroundColor(cd.isEmpty ? Theme.dim : Theme.red.opacity(0.85))
                .lineLimit(1)
        }
    }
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


/* 清单卡：与专题卡同构（图标块 + 标题 + 进度 + 进度条 + 右箭头），
 * 只是图标用 emoji、颜色按清单键取。这样「专题」页里两类卡片一眼能分开，
 * 又不至于像两个页面拼起来的。 */
private struct ListCard: View {
    let list: ListDef
    let done: Int
    /// 条目总数。「我的片单」的条目是用户后加的，不在 list.count 里（那边恒为 0），
    /// 所以由调用方算好传进来 —— 否则卡片会显示 0 / 0，看着像「这份清单空了」。
    let total: Int

    private var pct: Double {
        total == 0 ? 0 : min(1, Double(done) / Double(total))
    }

    private var icon: String {
        switch list.key {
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

    private var tone: Color {
        switch list.key {
        case "endgame", "beginner": return Theme.red
        case "movies": return Color(red: 0.35, green: 0.55, blue: 0.92)
        case "swOrder": return Color(red: 0.55, green: 0.44, blue: 0.95)
        case "annualMovie", "annualTv": return Color(red: 0.90, green: 0.65, blue: 0.25)
        case "emmy": return Color(red: 0.62, green: 0.50, blue: 0.92)
        case "appletv": return Color(red: 0.35, green: 0.72, blue: 0.50)
        default: return Theme.sub
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tone.opacity(0.16))
                    .frame(width: 46, height: 46)
                Text(icon).font(.system(size: 21))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(list.short.isEmpty ? list.title : list.short)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 5) {
                    Text("\(done) / \(total)")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(Theme.text)
                        .monospacedDigit()
                    Text("已看")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.sub)
                }

                if total > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.line)
                            Capsule().fill(tone)
                                .frame(width: max(0, geo.size.width * pct))
                        }
                    }
                    .frame(height: 3)
                    .padding(.top, 1)
                }
            }

            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.dim)
        }
        .padding(13)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
