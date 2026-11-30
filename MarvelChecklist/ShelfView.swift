import SwiftUI

/* 片单首页：8 个清单的概览。
 * 对应小程序 pages/shelf（448 行）的第一屏；差异是这里只做「进清单」，
 * 新建清单 / 排序 / 长按菜单都还没移植，不做假入口。 */
struct ShelfView: View {
    @ObservedObject private var store = DataStore.shared
    @ObservedObject private var progress = ProgressStore.shared

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()

                ScrollView {
                    LazyVStack(spacing: 12) {
                        if let err = store.loadError {
                            Text(err)
                                .font(.system(size: 12))
                                .foregroundColor(Theme.red)
                                .padding(.top, 40)
                        }

                        ForEach(store.lists) { list in
                            NavigationLink {
                                ListDetailView(list: list)
                            } label: {
                                ShelfCard(list: list, done: progress.count(list.storageKey))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle("片单")
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(Theme.bg, for: .navigationBar)
        }
    }
}

private struct ShelfCard: View {
    let list: ListDef
    let done: Int

    private var pct: Double {
        list.count == 0 ? 0 : min(1, Double(done) / Double(list.count))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(list.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text("\(done) / \(list.count)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(done == 0 ? Theme.dim : Theme.red)
                    .monospacedDigit()
            }

            Text(list.sub)
                .font(.system(size: 12))
                .foregroundColor(Theme.sub)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.line)
                    Capsule()
                        .fill(Theme.red)
                        .frame(width: max(0, geo.size.width * pct))
                }
            }
            .frame(height: 3)
            .padding(.top, 3)
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
