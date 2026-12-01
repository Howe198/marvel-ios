import SwiftUI

/* 影片详情页 —— 对应网页版点开一部片的那张卡 + 「加入我的片单」动作。
 *
 * 两种来源：
 *   · 本地清单里的条目（首页卡片点进来）：片名/年份/评分/片长/必看选看/为什么值得看，
 *     顶部有打卡按钮；
 *   · 搜索候选（豆瓣 suggest 点进来）：片名/年份/类型 + 「加入我的片单」按钮，
 *     加入后可再点一次取消。
 *
 * 网页版的详情口径（updatePreview 那段）：片名、年份、豆瓣分、片长、彩蛋，加上「为什么值得看」
 * （小程序 why）。没有简介的条目不编一段 —— 源数据 337 条里 intro 全为空，界面上就不出这一段。
 */
struct HomeDetailView: View {
    /// 本地条目（二选一，另一路是 suggestion）
    var item: Item?
    var listKey: String?
    var suggestion: DoubanClient.Suggestion?

    @ObservedObject private var progress = ProgressStore.shared
    @ObservedObject private var watchlist = WatchlistStore.shared

    /// 详情（封面/简介/片长/类型）—— 搜索候选那条路要联网取；本地条目已有全部字段。
    /// 取不到就保持 nil，界面不留空白段、也不假装「暂无简介」是数据结论。
    @State private var detail: DoubanClient.Detail?
    @State private var detailLoading = false

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    metaRow
                    ratingsRow
                    whyBlock
                    introBlock
                    actionArea
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 30)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard item == nil, let s = suggestion, detail == nil, !detailLoading else { return }
            detailLoading = true
            detail = await DoubanClient.shared.detail(movieId: s.id)
            detailLoading = false
        }
        .toolbarBackground(Theme.bg, for: .navigationBar)
    }

    private var title: String {
        item?.title ?? suggestion?.title ?? "影片"
    }

    private var coverPath: String {
        if let i = item {
            return i.cover.isEmpty ? (i.coverRemote ?? "") : i.cover
        }
        if let d = detail, !d.cover.isEmpty { return d.cover }
        return suggestion?.cover ?? ""
    }

    private var year: String {
        if let i = item { return i.year }
        if let d = detail, !d.year.isEmpty { return d.year }
        return suggestion?.year ?? ""
    }

    private var typeText: String {
        if let i = item { return i.type }
        guard let s = suggestion else { return "" }
        return s.isSeries ? "剧集" : "电影"
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            // 详情页用完整比例显示（与首页要求一致：不裁关键画面）
            PosterView(path: coverPath, height: 168, corner: 10, fit: true)
                .frame(width: 116)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 7) {
                Text(title)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)

                let parts = [year, typeText].filter { !$0.isEmpty }
                if !parts.isEmpty {
                    Text(parts.joined(separator: " · "))
                        .font(.system(size: 12))
                        .foregroundColor(Theme.sub)
                }

                if let i = item, !i.en.isEmpty {
                    Text(i.en)
                        .font(.system(size: 11))
                        .foregroundColor(Theme.dim)
                        .lineLimit(2)
                }

                if let i = item, !i.tierLabel.isEmpty {
                    Text(i.tierLabel)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Theme.red)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.red.opacity(0.14))
                        .clipShape(Capsule())
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - 元信息

    private var metaRow: some View {
        let bits = metaBits
        return Group {
            if !bits.isEmpty {
                HStack(spacing: 14) {
                    ForEach(bits, id: \.0) { kv in
                        VStack(spacing: 2) {
                            Text(kv.1)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Theme.text)
                                .monospacedDigit()
                            Text(kv.0)
                                .font(.system(size: 9))
                                .foregroundColor(Theme.dim)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    /// 只显示**有值**的项：宁缺毋滥，不摆「—」占位（网页版也是这个取舍）
    private var metaBits: [(String, String)] {
        var out: [(String, String)] = []
        if let d = detail {
            if let m = d.minutes { out.append(("片长", "\(m) 分钟")) }
            if d.episodes > 0 { out.append(("集数", "\(d.episodes) 集")) }
            if !d.countries.isEmpty { out.append(("地区", d.countries.first ?? "")) }
            if !d.genres.isEmpty { out.append(("类型", d.genres.prefix(2).joined(separator: "/"))) }
        }
        if let i = item {
            if let m = i.min { out.append(("片长", "\(m) 分钟")) }
            if !i.seasonsText.isEmpty { out.append(("季集", i.seasonsText)) }
            if let s = i.stinger {
                out.append(("彩蛋", s == 0 ? "无片尾彩蛋" : "×\(s)"))
            }
        }
        return out
    }

    private var ratingsRow: some View {
        let has = ["豆瓣", "烂番茄", "IMDb"].enumerated().compactMap { idx, name -> (String, String)? in
            let v: String
            switch idx {
            case 0: v = item?.d ?? (detail?.rating ?? "")
            case 1: v = item?.r ?? ""
            default: v = item?.i ?? ""
            }
            return v.isEmpty ? nil : (name, v)
        }
        return Group {
            if !has.isEmpty {
                HStack(spacing: 8) {
                    ForEach(has, id: \.0) { kv in
                        Text("\(kv.0) \(kv.1)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Theme.text)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Theme.cardHi)
                            .clipShape(Capsule())
                    }
                    Spacer()
                }
            }
        }
    }

    // MARK: - 文案

    /// 「为什么值得看」= 小程序的 why（漫威/星战那批的主要文案）
    @ViewBuilder
    private var whyBlock: some View {
        if let w = item?.why, !w.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            block("为什么值得看", w)
        }
    }

    /// 简介：源数据里全空，所以正常不会显示。有就显示 —— 不编造。
    @ViewBuilder
    private var introBlock: some View {
        if let t = item?.intro, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            block("简介", t)
        } else if let t = detail?.intro, !t.isEmpty {
            block("简介", t)
        } else if detailLoading {
            HStack(spacing: 6) {
                ProgressView().scaleEffect(0.6).tint(Theme.dim)
                Text("正在取简介…").font(.system(size: 11)).foregroundColor(Theme.dim)
            }
        }
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.text)
            Text(text)
                .font(.system(size: 12))
                .foregroundColor(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - 动作区

    @ViewBuilder
    private var actionArea: some View {
        if let i = item, let key = listKey {
            VStack(spacing: 10) {
                // 本地条目：打卡（与列表上的圆圈同一条记录）
                let done = progress.isDone(key, i.id)
                Button {
                    progress.toggle(key, i.id)
                } label: {
                    Text(done ? "取消已看" : "标记已看")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(done ? Theme.sub : .white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(done ? Theme.cardHi : Theme.red)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                // 本地条目也补「加入我的片单」：与搜索候选分支走同一个 WatchlistStore，
                // 不另写一套判断/存储逻辑（第二批第 1 步第 2 条）。
                watchlistButton(title: i.title,
                                type: i.isSeries ? "剧集" : "电影",
                                year: i.year,
                                d: i.d,
                                coverRemote: i.coverRemote ?? "",
                                coverLocal: i.cover,
                                doubanId: "",
                                intro: i.intro ?? "")
            }
        } else if let s = suggestion {
            // 搜索候选：加入 / 取消加入「我的片单」
            watchlistButton(title: s.title,
                            type: s.isSeries ? "剧集" : "电影",
                            year: ((detail?.year).flatMap { $0.isEmpty ? nil : $0 } ?? s.year),
                            d: detail?.rating ?? "",
                            coverRemote: detail?.cover ?? s.cover,
                            coverLocal: "",
                            doubanId: s.id,
                            intro: detail?.intro ?? "")
        }
    }

    /// 「加入我的片单 / 已加入 · 点此移除」的唯一实现，本地条目与搜索候选共用。
    private func watchlistButton(title: String, type: String, year: String, d: String,
                                 coverRemote: String, coverLocal: String,
                                 doubanId: String, intro: String) -> some View {
        let added = watchlist.contains(title: title)
            || (!doubanId.isEmpty && watchlist.contains(doubanId: doubanId))
        return Button {
            if added {
                watchlist.remove(title: title)
            } else {
                watchlist.add(title: title, type: type, year: year, d: d,
                              cover: coverRemote, doubanId: doubanId, intro: intro,
                              coverLocal: coverLocal)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: added ? "checkmark" : "plus")
                    .font(.system(size: 13, weight: .bold))
                Text(added ? "已加入我的片单 · 点此移除" : "加入我的片单")
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundColor(added ? Theme.sub : .white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(added ? Theme.cardHi : Theme.red)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
