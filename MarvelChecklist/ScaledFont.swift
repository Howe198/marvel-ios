import SwiftUI

/* 固定字号 + 跟随系统 Dynamic Type。
 *
 * 为什么需要：全工程 301 处 `.font(.system(size:))` 把字号写死，用户在
 * 「设置 → 辅助功能 → 显示与文字大小 → 更大字体」里调任何档位，这个 App 一点反应都没有。
 * `.system(size:)` 本身不缩放；`@ScaledMetric` 才是让数值跟随系统的手段，而它只能做
 * View 的属性包装器 —— 所以形态必须是 ViewModifier，不能是 `Font` 的静态方法
 * （那样包一层等于没包，`@ScaledMetric` 也不允许写在 Font 的静态方法里）。
 *
 * `relativeTo` 决定缩放曲线：小字（caption 系）缩放得比大字（title 系）更猛，
 * 这是系统的设计，不是 bug。别为了「看起来一致」全用 .body。
 *
 * 传整数 pt：@ScaledMetric 可能返回 13.333 这类小数值，会让行高出现半像素抖动，
 * 这里统一 round 到整点。
 *
 * 本文件属于 B 档（Dynamic Type）基础设施，批次 0 只建这一支 + 根视图上限，
 * 视图层的批量替换按批次 1–6 分批做，每批都要 AX3 截图验证。
 *
 * **两个入口，别用混**（批次 1 踩过：派生值走 `scaledFont(_:)` 被缩放两遍）：
 *   · `scaledFont(_:)`          —— 传**未缩放**的字面量（12 / 11 / 13），内部负责缩放。
 *   · `scaledFont(unscaled:)`   —— 传**已经** `@ScaledMetric` 过的派生值，内部只取整。
 */
struct ScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design

    init(size: CGFloat, weight: Font.Weight = .regular,
         design: Font.Design = .default, relativeTo style: Font.TextStyle = .body) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size.rounded(), weight: weight, design: design))
    }
}

extension View {
    /// 固定字号 + 跟随系统 Dynamic Type。
    /// `relativeTo` 按字号选语义档：≤11 → .caption2，12 → .caption，13 → .footnote，
    /// 14–15 → .subheadline，16 → .callout，17 → .body，18–20 → .title3，≥21 → .title2。
    func scaledFont(_ size: CGFloat,
                    weight: Font.Weight = .regular,
                    design: Font.Design = .default,
                    relativeTo style: Font.TextStyle? = nil) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: design,
                            relativeTo: style ?? ScaledFont.defaultStyle(for: size)))
    }

    /// 字号**已经**是最终值（调用方用 `@ScaledMetric` 算过、又按比例派生过），这里不再缩放。
    ///
    /// 为什么必须单独一支：`scaledFont(_:)` 内部自己挂 `@ScaledMetric`，传进去的数会被
    /// 当成「未缩放基准」再乘一次缩放系数。批次 1 里 `titleSize` 这类派生值走
    /// `scaledFont(_:)` 等于被缩放两遍（AX3 下实测约 1.91 倍），必须走这一支。
    ///
    /// 判据只有一条：**这个数有没有经过 `@ScaledMetric`**。
    /// 没经过（字面量 12 / 11 / 13）→ 用 `scaledFont(_:)`；经过 → 用 `scaledFont(unscaled:)`。
    func scaledFont(unscaled size: CGFloat,
                    weight: Font.Weight = .regular,
                    design: Font.Design = .default) -> some View {
        font(.system(size: size.rounded(), weight: weight, design: design))
    }
}

extension ScaledFont {
    /// 字号 → 语义档的默认映射。调用方有明确理由时可以显式覆盖。
    /// 放在 `ScaledFont` 自己的扩展里而不是 `View` 的扩展里 —— 协议扩展里用 `Self.` 调静态方法
    /// 在 Swift 里容易踩「Self 只能用于类型上下文」的坑，挂到具名结构体上最稳。
    static func defaultStyle(for size: CGFloat) -> Font.TextStyle {
        switch size {
        case ..<12:    return .caption2
        case 12:       return .caption
        case 13:       return .footnote
        case 14...15:  return .subheadline
        case 16:       return .callout
        case 17:       return .body
        case 18...20:  return .title3
        default:       return .title2
        }
    }
}