import SwiftUI

/* 条目卡片的唯一实现：清单详情与专题详情共用。
 *
 * 为什么抽出来：专题页要求「在专题里勾选后回清单详情能看到同一条目已勾」，
 * 两处若各写一份卡片，勾选口径迟早会漂成两套。这里只有一份，状态永远按
 * (storageKey, item.id) 问 ProgressStore —— storageKey 由调用方传入，
 * 所以同一个 id 在专题和清单里走的**就是同一条记录**。
 */
struct ItemRowView: View {
    let item: Item
    /// 该条目所属清单的存储键（mcu_endgame_v1 等）。专题页传的是子清单的键，不是专题自己的。
    let storageKey: String
    /// 清单本身有分档时，档位标签由分组标题表达，行内不重复显示。
    /// 用 var 而不是 let：let + 默认值会被排除在 memberwise init 之外，调用方就传不进来了。
    var showsTierLabel: Bool = true

    @ObservedObject private var progress = ProgressStore.shared
    @State private var rowFrame: CGRect = .zero

    private var done: Bool { progress.isDone(storageKey, item.id) }

    var body: some View {
        Button {
            let p: CGPoint? = rowFrame == .zero ? nil : CGPoint(x: rowFrame.midX, y: rowFrame.midY)
            progress.toggle(storageKey, item.id, at: p)
        } label: {
            HStack(spacing: 11) {
                poster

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
                        if showsTierLabel && !item.tierLabel.isEmpty {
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
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 16)
        }
        .buttonStyle(.plain)
        .onPreferenceChange(RowFrameKey.self) { rowFrame = $0 }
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
