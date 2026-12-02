import SwiftUI

/* 专题「装修」（第七批第 5 步）。
 *
 * wan：「比如漫威主题就加钢铁侠或者毁灭博士照片在专题上，然后点进去，最上面上剧照，
 * 然后下方倒计时，然后下面再是影片」「主题就要有主题的样子」。
 *
 * 这里的边界（都是红线里那几条）：
 *   · **不生成假图**：头图只从两个真实来源取 —— 库里已有的海报（AppData/img 目录下的 jpg），
 *     或者豆瓣公开接口返回的封面（走现有 DoubanClient，与搜索/热门同一条链路）；
 *   · **不乱外链**：不写死任何图片 URL，取不到就退回库内海报，再取不到就只留底色，不猜；
 *   · **日期不编**：只有漫威专题有倒计时，日期来自 MarvelCountdown（与首页同一份，
 *     源头是小程序 utils/lists.js 的 RELEASE = 2026-12-16 00:00）。
 *
 * 旗舰片的口径：
 *   · 漫威 → 《复仇者联盟 5：毁灭之日》（wan 2026-12-03 更正：不是复联 6）。
 *     它的海报不在库内（这部还没上映，数据里没有条目），所以走豆瓣 suggest 现取，
 *     取到就缓存一个月；取不到用漫威专题第一部片的海报兜底，名字由调用方写清楚。
 *   · 星战 / 年度榜单 / 艾美 / Apple TV+ → 没有可核实的定档日期，**不做倒计时**，
 *     头图用各自清单里的第一张海报（真实片，不编）。
 */
enum TopicTheme {
    /// 头图 URL 的本地缓存（只存 URL，不存图片；图走 PosterCache 的内存缓存）。
    /// 新键在这里声明：`native_topic_hero_v1` = [topicKey: url]。
    static let cacheKey = "native_topic_hero_v1"

    struct Flagship {
        let key: String          // 专题 key
        let title: String        // 展示用片名
        let query: String        // 豆瓣 suggest 的关键词
        let mustContain: [String] // 命中判据：标题含其中之一才算取对
    }

    /// 只有漫威有「确定的下一部」。
    static func flagship(_ topicKey: String) -> Flagship? {
        guard topicKey == "marvel" else { return nil }
        return Flagship(key: topicKey,
                        title: MarvelCountdown.title,
                        query: "复仇者联盟5",
                        mustContain: ["复仇者联盟5", "复仇者联盟 5", "毁灭之日"])
    }

    static func cachedHero(_ topicKey: String) -> String {
        let map = UserDefaults.standard.dictionary(forKey: cacheKey) as? [String: String] ?? [:]
        return map[topicKey] ?? ""
    }

    /// 拉一次豆瓣封面并写缓存。失败返回空串（调用方退回库内海报）。
    /// 缓存 30 天：片名与封面基本不会再变，也没必要每次进页面都打豆瓣。
    static func loadHero(_ topicKey: String) async -> String {
        guard let flag = flagship(topicKey) else { return "" }
        let hit = cachedHero(topicKey)
        if !hit.isEmpty, let at = cachedAt(topicKey), Date().timeIntervalSince(at) < 30 * 86400 {
            return hit
        }
        guard let list = try? await DoubanClient.shared.suggest(flag.query) else { return hit }
        guard let best = list.first(where: { s in flag.mustContain.contains(where: { s.title.contains($0) }) })
                ?? list.first(where: { $0.title.contains("复仇者联盟") })
        else { return hit }
        let map = UserDefaults.standard.dictionary(forKey: cacheKey) as? [String: String] ?? [:]
        var next = map
        next[topicKey] = best.cover
        UserDefaults.standard.set(next, forKey: cacheKey)
        UserDefaults.standard.set(Date(), forKey: cacheKey + "_at_" + topicKey)
        return best.cover
    }

    private static func cachedAt(_ topicKey: String) -> Date? {
        UserDefaults.standard.object(forKey: cacheKey + "_at_" + topicKey) as? Date
    }
}

/* 头图：远程封面优先 → 库内海报 → 纯底色（不画假图）。
 * 与 HotView 的 HeroWallTile 同一套取图方式（Referer 走豆瓣图床，空 Referer 会 418）。
 * 取到图后顺手算一个「主色」回调出去，页面渐变跟着头图走（wan 要的「色调跟头图」）。 */
struct TopicHeroImage: View {
    let url: String
    let fallbackPath: String
    let fallbackTitle: String
    var height: CGFloat = 240
    /// 头图主色回调（只在真的取到图时给，取不到不覆盖页面默认色）。
    var onTint: ((Color) -> Void)? = nil

    @State private var remote: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Theme.cardHi)
            if let img = remote {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if let local = PosterCache.shared.image(fallbackPath) {
                Image(uiImage: local)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Text(String(fallbackTitle.prefix(1)))
                    .font(.system(size: 72, weight: .bold))
                    .foregroundColor(Theme.dim.opacity(0.5))
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipped()
        .task(id: url) { await load() }
    }

    private func load() async {
        if let hit = PosterCache.shared.remoteImage(url) {
            remote = hit
            emitTint(hit)
            return
        }
        guard !url.isEmpty, let u = URL(string: url) else {
            emitFallbackTint()
            return
        }
        var req = URLRequest(url: u)
        req.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")
        req.timeoutInterval = 12
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let img = UIImage(data: data) else {
            emitFallbackTint()
            return
        }
        PosterCache.shared.setRemoteImage(url, img)
        remote = img
        emitTint(img)
    }

    private func emitFallbackTint() {
        guard let local = PosterCache.shared.image(fallbackPath) else { return }
        emitTint(local)
    }

    private func emitTint(_ img: UIImage) {
        guard let c = Self.averageColor(img) else { return }
        onTint?(c)
    }

    /// 1×1 重绘取平均色：不引第三方库，也不解析像素格式。
    static func averageColor(_ img: UIImage) -> Color? {
        guard let cg = img.cgImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8,
                                  bytesPerRow: 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Color(.sRGB,
                     red: Double(px[0]) / 255.0,
                     green: Double(px[1]) / 255.0,
                     blue: Double(px[2]) / 255.0,
                     opacity: 1)
    }
}