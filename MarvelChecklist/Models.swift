import Foundation

/* 与 tools/export-data.mjs 的产物一一对应。
 * 字段全部非可选（导出时已归一化成字符串/整型），避免原生端到处解包；
 * 只有 min 允许为空——源数据里本来就有取不到片长的条目。 */
struct NativeData: Codable {
    let generatedAt: String
    let source: String
    let release: String
    let listCount: Int
    let itemCount: Int
    let lists: [ListDef]
}

struct Hero: Codable {
    let h1: String
    let sub: String
    let date: String
    let note: String
}

struct TierLabels: Codable {
    let must: String
    let opt: String
}

struct ListDef: Codable, Identifiable {
    let key: String
    let storageKey: String
    let title: String
    let short: String
    let sub: String
    let tiers: Bool
    let tierLabels: TierLabels
    let flatTitle: String
    let addable: Bool
    let hero: Hero
    let count: Int
    let items: [Item]

    var id: String { key }
}

struct Item: Codable, Identifiable {
    let id: String
    let title: String
    let en: String
    let year: String
    let type: String
    let tier: String
    let tierLabel: String
    let order: Int
    let why: String
    let d: String
    let r: String
    let i: String
    let min: Int?
    let seasonsText: String
    let cover: String

    /// 卡片第二行：年份 · 形态 · 片长/季集。空字段直接跳过，不留「·  ·」。
    var meta: String {
        var parts: [String] = []
        if !year.isEmpty { parts.append(year) }
        if !type.isEmpty { parts.append(type) }
        if let m = min { parts.append("\(m) 分钟") }
        if !seasonsText.isEmpty { parts.append(seasonsText) }
        return parts.joined(separator: " · ")
    }

    var douban: String { d.isEmpty ? "—" : d }
}
