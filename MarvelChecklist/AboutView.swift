import SwiftUI

/* 「关于」与「隐私说明」——对应小程序 pages/about。
 *
 * 小程序里的备案号（粤ICP备2026154953号）是给微信小程序主体用的，原生 App 不适用，
 * 这里不搬过来（照抄会变成一句假信息）。剩下的用户协议 / 隐私政策 / 免责声明按原文搬。
 */
enum BuildInfo {
    /// 构建标记：用户手上这份是不是最新代码，看这里就能自证（小程序 utils/build.js 同一用途）。
    /// 铁律：用户看得见的行为变了，这里就要动一下。
    static let id = "p25 · " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知版本") + " (" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?") + ")"
    static let note = "本地 JSON、iOS 备份、弹幕签名、原生播放器布局、双主题与 Tab 一致性"
}

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    block("版本") {
                        Text("\(BuildInfo.id)")
                            .scaledFont(12)
                            .foregroundColor(Theme.sub)
                        Text("本次改动：\(BuildInfo.note)")
                            .scaledFont(11)
                            .foregroundColor(Theme.dimText)
                    }
                    block("在线弹幕") {
                        Text("支持弹弹play开放弹幕网络；使用自己申请的开发者凭据。")
                            .scaledFont(12).foregroundColor(Theme.sub)
                        if let url = URL(string: "https://www.dandanplay.com") {
                            Link("弹弹play官方网站", destination: url).scaledFont(12)
                        }
                    }
                    block("免责声明") {
                        Text("本 App 是一款个人作品，用于整理漫威影视作品的补片进度与私人待看清单，不内置播放源或提供影视下载；播放只使用用户自己配置的合法接口，也不与漫威、迪士尼、豆瓣、哔哩哔哩等任何平台存在官方关联；作品名称、Logo 及角色名归各自权利人所有。")
                            .scaledFont(12)
                            .foregroundColor(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("作品信息、评分、简介来自第三方公开数据，仅供个人记录与参考，不构成任何推荐或评价。")
                            .scaledFont(12)
                            .foregroundColor(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
        }
    }

    @ViewBuilder
    private func block<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .scaledFont(13, weight: .semibold)
                .foregroundColor(Theme.text)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct PrivacyView: View {
    @Environment(\.dismiss) private var dismiss

    private let items: [(String, String)] = [
        ("1. 数据存储", "所有数据（已看记录、自建片单、缓存的资料）都存在你的手机上（UserDefaults 与本地 JSON），不上传到任何服务器。卸载 App 会一并删除，请先导出存档。"),
        ("2. 剪贴板", "本 App 不读取剪贴板。"),
        ("3. 个人信息收集", "不要求注册或登录，不收集昵称、头像、手机号、位置、通讯录等任何个人信息。"),
        ("4. 第三方服务", "「推荐」模块会向豆瓣（movie.douban.com / m.douban.com）的公开接口发起请求以获取热门与短评；这些请求只带常规网络信息，与本 App 之间不存在账号或身份关联。"),
        ("5. 数据共享", "不向任何第三方共享、出售或交易你的数据。"),
        ("6. 第三方内容", "作品名称、评分、简介来自第三方公开接口；据此跳转到第三方平台后的行为受该平台条款约束。"),
    ]

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(items, id: \.0) { kv in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(kv.0)
                                .scaledFont(12, weight: .semibold)
                                .foregroundColor(Theme.text)
                            Text(kv.1)
                                .scaledFont(11)
                                .foregroundColor(Theme.sub)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(13)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("隐私说明")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
        }
    }
}
