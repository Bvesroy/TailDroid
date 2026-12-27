import SwiftUI

/// Native SwiftUI recreation of `taildroid_continuous_logo_morph.html` — a 6-state continuous
/// geometric morphing logo (`Warp Bridge` → `Tri-Bridge Ring` → `Orbit Warp Link` →
/// `Orbital Iso Core` → `Hex Orbit Lattice` → `Orbit Node`).
struct TailDroidMorphLogoView: View {
    var size: CGFloat = 28
    var cornerRadius: CGFloat = 8
    var showBackground: Bool = true
    var interactivePause: Bool = false

    @ObservedObject private var pauseState = MorphPauseState()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: pauseState.isPaused)) { context in
            let elapsedMs = pauseState.elapsedMilliseconds(at: context.date)
            Canvas { ctx, canvasSize in
                let side = min(canvasSize.width, canvasSize.height)
                let scale = side / 512.0
                ctx.scaleBy(x: scale, y: scale)

                if showBackground {
                    ctx.fill(
                        Path(CGRect(x: 0, y: 0, width: 512, height: 512)),
                        with: .color(Color(red: 11 / 255, green: 13 / 255, blue: 17 / 255))
                    )
                }

                Self.drawFrame(in: &ctx, elapsedMs: elapsedMs)
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onTapGesture {
                if interactivePause {
                    pauseState.toggle(at: context.date)
                }
            }
        }
    }

    @MainActor
    private final class MorphPauseState: ObservableObject {
        @Published var isPaused: Bool = false
        private let origin = Date()
        private var accumulatedMs: Double = 0
        private var lastResumeDate: Date? = Date()

        func elapsedMilliseconds(at date: Date) -> Double {
            if isPaused || lastResumeDate == nil {
                return accumulatedMs
            }
            let total = accumulatedMs + date.timeIntervalSince(lastResumeDate ?? origin) * 1000.0
            let period = Double(TailDroidMorphLogoView.states.count) * TailDroidMorphLogoView.stepMs
            return total.truncatingRemainder(dividingBy: period)
        }

        func toggle(at date: Date) {
            if isPaused {
                isPaused = false
                lastResumeDate = date
            } else {
                accumulatedMs = elapsedMilliseconds(at: date)
                lastResumeDate = nil
                isPaused = true
            }
        }
    }

    // MARK: - Morph Geometry & Timing

    private static let stepMs: Double = 1050.0
    private static let centerX: Double = 256.0
    private static let centerY: Double = 256.0

    private static let whiteRGB = (244.0, 245.0, 247.0)
    private static let tealRGB  = (45.0, 212.0, 191.0)
    private static let slateRGB = (35.0, 43.0, 53.0)
    private static let ringColor = Color(red: 43 / 255, green: 50 / 255, blue: 61 / 255)

    private struct NodeSpec {
        let x: Double
        let y: Double
        let r: Double
        let rgb: (Double, Double, Double)
    }

    private struct ArcSpec {
        let s: Double
        let span: Double
        let r: Double
        let w: Double
    }

    private struct MorphState {
        let bl: NodeSpec
        let tr: NodeSpec
        let c: NodeSpec
        let n: [NodeSpec]
        let bridgeFull: Double
        let bridgeCenterOverlay: Double
        let arcs: [ArcSpec]
    }

    private struct InterpolatedNode {
        let x: Double
        let y: Double
        let r: Double
        let color: Color
    }

    private static func hexX(_ deg: Double) -> Double {
        centerX + 84.0 * cos(deg * .pi / 180.0)
    }

    private static func hexY(_ deg: Double) -> Double {
        centerY + 84.0 * sin(deg * .pi / 180.0)
    }

    private static let states: [MorphState] = [
        // 0: Warp Bridge
        MorphState(
            bl: NodeSpec(x: 126, y: 386, r: 54, rgb: whiteRGB),
            tr: NodeSpec(x: 386, y: 126, r: 54, rgb: tealRGB),
            c:  NodeSpec(x: 256, y: 256, r: 54, rgb: whiteRGB),
            n: [
                NodeSpec(x: 256, y: 386, r: 54, rgb: whiteRGB),
                NodeSpec(x: 126, y: 256, r: 54, rgb: slateRGB),
                NodeSpec(x: 386, y: 256, r: 54, rgb: slateRGB),
                NodeSpec(x: 126, y: 126, r: 54, rgb: slateRGB),
                NodeSpec(x: 256, y: 126, r: 54, rgb: slateRGB),
                NodeSpec(x: 386, y: 386, r: 54, rgb: slateRGB)
            ],
            bridgeFull: 1,
            bridgeCenterOverlay: 0,
            arcs: [
                ArcSpec(s: -20, span: 0, r: 158, w: 0),
                ArcSpec(s: 90,  span: 0, r: 158, w: 0),
                ArcSpec(s: 160, span: 0, r: 158, w: 0),
                ArcSpec(s: 270, span: 0, r: 158, w: 0)
            ]
        ),
        // 1: Tri-Bridge Ring
        MorphState(
            bl: NodeSpec(x: 132, y: 380, r: 52, rgb: whiteRGB),
            tr: NodeSpec(x: 380, y: 132, r: 52, rgb: tealRGB),
            c:  NodeSpec(x: 256, y: 256, r: 52, rgb: whiteRGB),
            n: [
                NodeSpec(x: 256, y: 256, r: 0, rgb: whiteRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB)
            ],
            bridgeFull: 1,
            bridgeCenterOverlay: 52,
            arcs: [
                ArcSpec(s: -20, span: 94, r: 158, w: 11),
                ArcSpec(s: 92,  span: 26, r: 158, w: 11),
                ArcSpec(s: 160, span: 94, r: 158, w: 11),
                ArcSpec(s: 272, span: 26, r: 158, w: 11)
            ]
        ),
        // 2: Orbit Warp Link
        MorphState(
            bl: NodeSpec(x: 152, y: 360, r: 46, rgb: whiteRGB),
            tr: NodeSpec(x: 360, y: 152, r: 46, rgb: tealRGB),
            c:  NodeSpec(x: 256, y: 256, r: 54, rgb: whiteRGB),
            n: [
                NodeSpec(x: 256, y: 256, r: 0, rgb: whiteRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB)
            ],
            bridgeFull: 1,
            bridgeCenterOverlay: 0,
            arcs: [
                ArcSpec(s: -20, span: 132, r: 148, w: 12),
                ArcSpec(s: 112, span: 0,   r: 148, w: 12),
                ArcSpec(s: 160, span: 132, r: 148, w: 12),
                ArcSpec(s: 292, span: 0,   r: 148, w: 12)
            ]
        ),
        // 3: Orbital Iso Core
        MorphState(
            bl: NodeSpec(x: 256, y: 308, r: 29, rgb: whiteRGB),
            tr: NodeSpec(x: 360, y: 152, r: 27, rgb: tealRGB),
            c:  NodeSpec(x: 256, y: 204, r: 29, rgb: whiteRGB),
            n: [
                NodeSpec(x: 256, y: 256, r: 0,  rgb: whiteRGB),
                NodeSpec(x: 204, y: 256, r: 29, rgb: whiteRGB),
                NodeSpec(x: 308, y: 256, r: 29, rgb: whiteRGB),
                NodeSpec(x: 256, y: 256, r: 0,  rgb: slateRGB),
                NodeSpec(x: 256, y: 256, r: 0,  rgb: slateRGB),
                NodeSpec(x: 256, y: 256, r: 0,  rgb: slateRGB)
            ],
            bridgeFull: 0,
            bridgeCenterOverlay: 0,
            arcs: [
                ArcSpec(s: -24, span: 318, r: 146, w: 11),
                ArcSpec(s: 294, span: 0,   r: 146, w: 11),
                ArcSpec(s: 294, span: 0,   r: 146, w: 11),
                ArcSpec(s: 294, span: 0,   r: 146, w: 11)
            ]
        ),
        // 4: Hex Orbit Lattice
        MorphState(
            bl: NodeSpec(x: 256, y: 256, r: 36, rgb: whiteRGB),
            tr: NodeSpec(x: hexX(-30), y: hexY(-30), r: 36, rgb: tealRGB),
            c:  NodeSpec(x: 256, y: 256, r: 36, rgb: whiteRGB),
            n: [
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB),
                NodeSpec(x: hexX(-150), y: hexY(-150), r: 36, rgb: slateRGB),
                NodeSpec(x: hexX(30),   y: hexY(30),   r: 36, rgb: slateRGB),
                NodeSpec(x: hexX(-90),  y: hexY(-90),  r: 36, rgb: slateRGB),
                NodeSpec(x: hexX(90),   y: hexY(90),   r: 36, rgb: slateRGB),
                NodeSpec(x: hexX(150),  y: hexY(150),  r: 36, rgb: slateRGB)
            ],
            bridgeFull: 0,
            bridgeCenterOverlay: 0,
            arcs: [
                ArcSpec(s: -32, span: 154, r: 146, w: 11),
                ArcSpec(s: 122, span: 0,   r: 146, w: 11),
                ArcSpec(s: 148, span: 154, r: 146, w: 11),
                ArcSpec(s: 302, span: 0,   r: 146, w: 11)
            ]
        ),
        // 5: Orbit Node
        MorphState(
            bl: NodeSpec(x: 256, y: 256, r: 56, rgb: whiteRGB),
            tr: NodeSpec(x: 360, y: 152, r: 28, rgb: tealRGB),
            c:  NodeSpec(x: 256, y: 256, r: 56, rgb: whiteRGB),
            n: [
                NodeSpec(x: 256, y: 256, r: 0, rgb: whiteRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB),
                NodeSpec(x: 256, y: 256, r: 0, rgb: slateRGB)
            ],
            bridgeFull: 0,
            bridgeCenterOverlay: 0,
            arcs: [
                ArcSpec(s: -24, span: 318, r: 146, w: 11),
                ArcSpec(s: 294, span: 0,   r: 146, w: 11),
                ArcSpec(s: 294, span: 0,   r: 146, w: 11),
                ArcSpec(s: 294, span: 0,   r: 146, w: 11)
            ]
        )
    ]

    private static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    private static func lerpColor(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ t: Double) -> Color {
        Color(
            red: lerp(a.0, b.0, t) / 255.0,
            green: lerp(a.1, b.1, t) / 255.0,
            blue: lerp(a.2, b.2, t) / 255.0
        )
    }

    private static func lerpNode(_ a: NodeSpec, _ b: NodeSpec, _ t: Double) -> InterpolatedNode {
        InterpolatedNode(
            x: lerp(a.x, b.x, t),
            y: lerp(a.y, b.y, t),
            r: lerp(a.r, b.r, t),
            color: lerpColor(a.rgb, b.rgb, t)
        )
    }

    /// Evaluates cubic-bezier(0.42, 0.0, 0.58, 1.0) matching the HTML canvas animation.
    private static func easeInOutCubicBezier(_ x: Double) -> Double {
        let p1x = 0.42, p1y = 0.0
        let p2x = 0.58, p2y = 1.0
        let cx = 3.0 * p1x
        let bx = 3.0 * (p2x - p1x) - cx
        let ax = 1.0 - cx - bx
        let cy = 3.0 * p1y
        let by = 3.0 * (p2y - p1y) - cy
        let ay = 1.0 - cy - by

        func sampleX(_ t: Double) -> Double { ((ax * t + bx) * t + cx) * t }
        func sampleY(_ t: Double) -> Double { ((ay * t + by) * t + cy) * t }
        func sampleDX(_ t: Double) -> Double { (3.0 * ax * t + 2.0 * bx) * t + cx }

        var t = x
        for _ in 0..<6 {
            let err = sampleX(t) - x
            if abs(err) < 1e-5 { break }
            let d = sampleDX(t)
            if abs(d) < 1e-6 { break }
            t -= err / d
        }
        t = max(0.0, min(1.0, t))
        return sampleY(t)
    }

    private static func drawCircle(in ctx: inout GraphicsContext, node: InterpolatedNode, radiusOverride: Double? = nil) {
        let r = radiusOverride ?? node.r
        guard r > 0.25 else { return }
        let rect = CGRect(x: node.x - r, y: node.y - r, width: r * 2.0, height: r * 2.0)
        ctx.fill(Path(ellipseIn: rect), with: .color(node.color))
    }

    private static func drawArcs(in ctx: inout GraphicsContext, _ arcsA: [ArcSpec], _ arcsB: [ArcSpec], _ t: Double) {
        for i in 0..<4 {
            let a = arcsA[i]
            let b = arcsB[i]
            let s = lerp(a.s, b.s, t)
            let span = lerp(a.span, b.span, t)
            let r = lerp(a.r, b.r, t)
            let w = lerp(a.w, b.w, t)
            guard span > 0.4, w > 0.25 else { continue }

            var path = Path()
            path.addArc(
                center: CGPoint(x: centerX, y: centerY),
                radius: r,
                startAngle: .degrees(s),
                endAngle: .degrees(s + span),
                clockwise: false
            )
            ctx.stroke(path, with: .color(ringColor), style: StrokeStyle(lineWidth: w, lineCap: .butt))
        }
    }

    private static func drawMetaballBridge(in ctx: inout GraphicsContext, n1: InterpolatedNode, n2: InterpolatedNode, strength: Double) {
        guard strength > 0.005, n1.r > 1, n2.r > 1 else { return }
        let dx = n2.x - n1.x
        let dy = n2.y - n1.y
        let d = hypot(dx, dy)
        guard d > abs(n1.r - n2.r) + 2 else { return }

        let ux = dx / d
        let uy = dy / d
        let nx = -uy
        let ny = ux

        let s = max(0.0, min(1.0, strength))
        let attachAngle = 0.62 * s
        let waistHalf = min(n1.r, n2.r) * 0.34 * s
        let ctrlOffset = d * 0.14

        let p1 = CGPoint(
            x: n1.x + n1.r * (cos(attachAngle) * ux + sin(attachAngle) * nx),
            y: n1.y + n1.r * (cos(attachAngle) * uy + sin(attachAngle) * ny)
        )
        let p2 = CGPoint(
            x: n2.x + n2.r * (-cos(attachAngle) * ux + sin(attachAngle) * nx),
            y: n2.y + n2.r * (-cos(attachAngle) * uy + sin(attachAngle) * ny)
        )
        let p3 = CGPoint(
            x: n2.x + n2.r * (-cos(attachAngle) * ux - sin(attachAngle) * nx),
            y: n2.y + n2.r * (-cos(attachAngle) * uy - sin(attachAngle) * ny)
        )
        let p4 = CGPoint(
            x: n1.x + n1.r * (cos(attachAngle) * ux - sin(attachAngle) * nx),
            y: n1.y + n1.r * (cos(attachAngle) * uy - sin(attachAngle) * ny)
        )

        let mx = (n1.x + n2.x) * 0.5
        let my = (n1.y + n2.y) * 0.5

        let c1a = CGPoint(x: mx + waistHalf * nx - ctrlOffset * ux, y: my + waistHalf * ny - ctrlOffset * uy)
        let c1b = CGPoint(x: mx + waistHalf * nx + ctrlOffset * ux, y: my + waistHalf * ny + ctrlOffset * uy)
        let c2a = CGPoint(x: mx - waistHalf * nx + ctrlOffset * ux, y: my - waistHalf * ny + ctrlOffset * uy)
        let c2b = CGPoint(x: mx - waistHalf * nx - ctrlOffset * ux, y: my - waistHalf * ny - ctrlOffset * uy)

        var path = Path()
        path.move(to: p1)
        path.addCurve(to: p2, control1: c1a, control2: c1b)
        path.addLine(to: p3)
        path.addCurve(to: p4, control1: c2a, control2: c2b)
        path.closeSubpath()

        let gradient = Gradient(stops: [
            .init(color: n1.color, location: 0.18),
            .init(color: n2.color, location: 0.82)
        ])
        ctx.fill(
            path,
            with: .linearGradient(
                gradient,
                startPoint: CGPoint(x: n1.x, y: n1.y),
                endPoint: CGPoint(x: n2.x, y: n2.y)
            )
        )
    }

    private static func drawFrame(in ctx: inout GraphicsContext, elapsedMs: Double) {
        let count = states.count
        let idx = Int(floor(elapsedMs / stepMs)) % count
        let nextIdx = (idx + 1) % count
        let rawT = elapsedMs.truncatingRemainder(dividingBy: stepMs) / stepMs
        let t = easeInOutCubicBezier(rawT)

        let stateA = states[idx]
        let stateB = states[nextIdx]

        // 1. Orbital ring arcs
        drawArcs(in: &ctx, stateA.arcs, stateB.arcs, t)

        // 2. Secondary / grid / hex / diamond nodes
        for i in 0..<6 {
            let ni = lerpNode(stateA.n[i], stateB.n[i], t)
            drawCircle(in: &ctx, node: ni)
        }

        // 3. Center core node
        let cNode = lerpNode(stateA.c, stateB.c, t)
        drawCircle(in: &ctx, node: cNode)

        // 4. Primary endpoint nodes & diagonal metaball bridge
        let blNode = lerpNode(stateA.bl, stateB.bl, t)
        let trNode = lerpNode(stateA.tr, stateB.tr, t)
        let bridgeStrength = lerp(stateA.bridgeFull, stateB.bridgeFull, t)

        drawCircle(in: &ctx, node: blNode)
        drawCircle(in: &ctx, node: trNode)
        drawMetaballBridge(in: &ctx, n1: blNode, n2: trNode, strength: bridgeStrength)

        // 5. Center cap for Tri-Bridge Ring
        let overlayR = lerp(stateA.bridgeCenterOverlay, stateB.bridgeCenterOverlay, t)
        if overlayR > 0.25 {
            drawCircle(in: &ctx, node: cNode, radiusOverride: overlayR)
        }
    }
}
