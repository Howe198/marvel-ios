import SwiftUI

/* 打卡烟花 —— 移植小程序 pages/list 的那一套（list.wxml 的 bursts + list.wxss 的 .fxd/.fxfall）。
 *
 * 小程序的模型（照搬的关键，别自己发明）：
 *   · 一轮 **3 枚**，左 25% / 右 75% / 中 50%，延迟 0 / 70 / 140ms 错开；
 *   · 每枚 10–18 颗星（随机，真实烟花不对称），角度均分 ±15° 抖动；
 *   · 两层合成：先径向飞出（760–980ms），再在**不旋转的坐标系里**加重力下落（+240ms），
 *     两份动画分开写 —— 把重力塞进径向那一层会把火星吸回爆点（小程序注释里踩过）；
 *   · 约三成做成纸屑（带自转）、约四成拉长拖尾；六色随机；
 *   · 另有 3–5 颗「余烬」在爆点附近慢慢飘落、闪两下才灭；
 *   · 爆点一颗白色闪光 380ms。
 *
 * 只在**打勾**时放：取消勾选是撤回，放烟花等于庆祝用户改错。
 * 用 Canvas 画，全程 pointer-events 等效于无（Canvas 不接手势），不阻塞勾选。
 * 系统开了「减少动态效果」就整段跳过。
 */
struct FireworksOverlay: View {
    /// 触发一次烟花：每次递增 generation，视图据此重新开始计时
    let generation: Int
    let origin: CGPoint

    @State private var start = Date()
    /// H-j：烟花只在真正触发后跑一轮；跑完把 TimelineView 停掉，不能 60fps 常驻。
    @State private var finished = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 一轮的总时长（径向 980 + 下落 240 + 余烬 1200 + 余量）
    private static let duration: Double = 1.9

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0,
                                paused: reduceMotion || finished || generation == 0)) { timeline in
            Canvas { ctx, size in
                let t = timeline.date.timeIntervalSince(start)
                guard t >= 0, t <= Self.duration else { return }
                draw(ctx: &ctx, size: size, t: t)
            }
            .allowsHitTesting(false)
            .ignoresSafeArea()
        }
        .task(id: generation) {
            guard generation > 0, !reduceMotion else {
                finished = true
                return
            }
            start = Date()
            finished = false
            try? await Task.sleep(nanoseconds: UInt64((Self.duration + 0.1) * 1_000_000_000))
            if !Task.isCancelled { finished = true }
        }
        // 减少动态效果 / 从未触发：整层透明，也不启动动画时钟。
        .opacity(reduceMotion || generation == 0 ? 0 : 1)
    }

    private func draw(ctx: inout GraphicsContext, size: CGSize, t: Double) {
        // 三枚的横向落点与延迟（与小程序 plan 一致）
        let plan: [(x: Double, delay: Double)] = [
            (0.25, 0.0), (0.75, 0.07), (0.50, 0.14),
        ]

        for (idx, p) in plan.enumerated() {
            let local = t - p.delay
            guard local >= 0 else { continue }
            let cx = size.width * p.x
            // 火箭升空段：0–0.22s 从底部升到爆点（爆点高度按屏幕 42% 取）
            let cy = size.height * 0.42
            if local < 0.22 {
                // 上升的火星拖尾
                let k = local / 0.22
                let y = size.height * 0.92 - (size.height * 0.92 - cy) * k
                var dot = Path(ellipseIn: CGRect(x: cx - 1.6, y: y, width: 3.2, height: 3.2))
                ctx.fill(dot, with: .color(.white.opacity(0.85 * (1 - k * 0.4))))
                // 拖尾
                var trail = Path()
                trail.move(to: CGPoint(x: cx, y: y + 2))
                trail.addLine(to: CGPoint(x: cx, y: min(size.height * 0.95, y + 26)))
                ctx.stroke(trail, with: .color(Color(white: 0.9).opacity(0.35 * (1 - k))), lineWidth: 1.2)
                _ = dot
                continue
            }

            // 爆点闪光
            if local < 0.22 + 0.38 {
                let f = (local - 0.22) / 0.38
                let r = 7 + 26 * f
                let flash = Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
                ctx.fill(flash, with: .color(.white.opacity(0.55 * (1 - f))))
            }

            let age = local - 0.22   // 炸开之后的时间
            guard age > 0 else { continue }

            // 每枚 10–18 颗；用确定性伪随机（同 generation 重绘不闪）
            let n = 10 + (idx * 7 + generation) % 9
            for i in 0..<n {
                let seed = Double((i &* 2654435761 &+ idx &* 97 &+ generation &* 31) % 997) / 997.0
                let jitter = (seed * 30 - 15)            // ±15°
                let angle = Double(i) * 360.0 / Double(n) + jitter
                let rad = angle * .pi / 180
                // 飞行距离：分五档，做远近层次
                let bucket = (i % 5)
                let dist = 52.0 + Double(bucket) * 22.0 + seed * 26.0
                let flyDur = 0.76 + seed * 0.22          // 760–980ms
                let fallDur = flyDur + 0.24
                let k = min(1, age / flyDur)

                // 径向位置（未加重力）
                let rx = cos(rad) * dist * k
                let ry = sin(rad) * dist * k
                // 重力：飞到位之后才开始下落（与小程序两层分开同一效果）
                let fallen = age > flyDur ? (age - flyDur) / fallDur : 0
                let gravity = 120.0 * fallen * fallen
                let x = cx + rx
                let y = cy + ry + gravity

                // 淡出：下落段末尾化掉，避免「停在空中」
                let fade = age > flyDur ? max(0, 1 - (age - flyDur) / fallDur) : 1.0
                guard fade > 0 else { continue }

                let color = Self.colors[(i + idx) % Self.colors.count]
                let isConfetti = seed > 0.68
                let isLong = seed < 0.38

                if isConfetti {
                    // 纸屑：小方块 + 自转
                    let s = 2.6
                    let spin = age * (2.4 + seed * 2.0)
                    var p = Path()
                    p.addRect(CGRect(x: -s / 2, y: -s / 2, width: s, height: s * 0.7))
                    let t2 = p.applying(CGAffineTransform(rotationAngle: spin))
                    ctx.drawLayer { layer in
                        layer.translateBy(x: x, y: y)
                        layer.fill(t2, with: .color(color.opacity(0.95 * fade)))
                    }
                } else if isLong {
                    // 长拖尾：从当前位置往反方向拉一小段
                    var p = Path()
                    p.move(to: CGPoint(x: x, y: y))
                    let tail = 7.0
                    p.addLine(to: CGPoint(x: x - cos(rad) * tail, y: y - sin(rad) * tail))
                    ctx.stroke(p, with: .color(color.opacity(0.9 * fade)), lineWidth: 1.8)
                } else {
                    let r = 1.9
                    let p = Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                    ctx.fill(p, with: .color(color.opacity(0.95 * fade)))
                }
            }

            // 余烬：3–5 颗在爆点附近慢慢飘落、闪两下
            let embers = 3 + (idx + generation) % 3
            for i in 0..<embers {
                let seed = Double((i &* 40503 &+ idx &* 17 &+ generation &* 11) % 613) / 613.0
                let emberStart = 0.12 + seed * 0.12
                guard age > emberStart else { continue }
                let e = (age - emberStart) / 1.1
                guard e < 1 else { continue }
                let ex = cx + (seed - 0.5) * 34
                let ey = cy + 6 + 46 * e * e
                let blink = (sin(e * .pi * 4) > 0) ? 1.0 : 0.35
                let r = 1.3
                let p = Path(ellipseIn: CGRect(x: ex - r, y: ey - r, width: r * 2, height: r * 2))
                ctx.fill(p, with: .color(.white.opacity(0.75 * (1 - e) * blink)))
            }
        }
    }

    /// 六色：白、亮金、冷灰蓝、朱红、浅灰、暖橙（小程序 FX_COLORS 的同类色域）
    private static let colors: [Color] = [
        .white,
        Color(red: 0.98, green: 0.84, blue: 0.45),
        Color(red: 0.60, green: 0.72, blue: 0.88),
        Color(red: 0.90, green: 0.30, blue: 0.28),
        Color(red: 0.78, green: 0.79, blue: 0.82),
        Color(red: 0.98, green: 0.62, blue: 0.30),
    ]
}

/* 烟花的状态宿主：放在根视图上，任何页面调用 FireworksCenter.shared.fire(at:) 即可。
 *
 * 为什么放在根部而不是每个列表各放一份：烟花要盖住整个屏幕（小程序是 fixed 定位），
 * 挂在 ScrollView 里会被裁掉；而且切页面时还该继续放完，不该被销毁。
 */
final class FireworksCenter: ObservableObject {
    static let shared = FireworksCenter()
    @Published private(set) var generation = 0
    @Published private(set) var origin: CGPoint = .zero

    private init() {}

    /// 打勾时调用。origin 用触发点的屏幕坐标；拿不到就给屏幕中心。
    func fire(at point: CGPoint?) {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
        let bounds = scene?.bounds ?? UIScreen.main.bounds
        origin = point ?? CGPoint(x: bounds.midX, y: bounds.midY)
        generation += 1
    }
}

/// 挂在 RootView 最上层的烟花层（zIndex 最高，不接手势）
struct FireworksHost: View {
    @ObservedObject private var center = FireworksCenter.shared

    var body: some View {
        FireworksOverlay(generation: center.generation, origin: center.origin)
    }
}
