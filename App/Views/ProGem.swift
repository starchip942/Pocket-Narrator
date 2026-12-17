import SwiftUI

/// The Pro mark: a cut gem in gold, lit from the top left. Drawn here (not an SF Symbol) so it reads as a
/// diamond at every size. Width is `size`; height is a little less, like a real cut stone.
struct ProGem: View {
    var size: CGFloat = 20

    static let aspect: CGFloat = 0.84 // height / width

    // Facet shades, lightest to darkest. All from the Pro gold, so the mark still means Pro.
    private static let shine = Color(red: 1.00, green: 0.95, blue: 0.75)
    private static let light = Color(red: 1.00, green: 0.88, blue: 0.45)
    private static let base = Theme.gold
    private static let mid = Color(red: 0.91, green: 0.68, blue: 0.12)
    private static let dark = Color(red: 0.72, green: 0.52, blue: 0.05)
    private static let deep = Color(red: 0.55, green: 0.39, blue: 0.03)

    var body: some View {
        Canvas { context, canvas in
            let w = canvas.width, h = canvas.height
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * h) }
            let girdle: CGFloat = 0.32
            // Table (top edge), girdle (widest line) and culet (bottom point).
            let t1 = p(0.24, 0), t2 = p(0.76, 0)
            let g0 = p(0, girdle), g1 = p(0.25, girdle), g2 = p(0.5, girdle), g3 = p(0.75, girdle), g4 = p(1, girdle)
            let culet = p(0.5, 1)

            let facets: [([CGPoint], Color)] = [
                // Crown
                ([g0, t1, g1], Self.base),
                ([t1, g2, g1], Self.light),
                ([t1, t2, g2], Self.shine),   // the table catches the most light
                ([t2, g3, g2], Self.light),
                ([t2, g4, g3], Self.mid),
                // Pavilion
                ([g0, g1, culet], Self.mid),
                ([g1, g2, culet], Self.base),
                ([g2, g3, culet], Self.dark),
                ([g3, g4, culet], Self.deep),
            ]
            for (points, color) in facets {
                var path = Path()
                path.addLines(points)
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }

            // Facet edges: thin dark lines give the cut its detail. Thinner at small sizes.
            let line = max(0.5, w / 55)
            var edges = Path()
            edges.addLines([g0, t1, t2, g4, culet, g0])   // outline
            edges.move(to: g0); edges.addLine(to: g4)       // girdle
            for (a, b) in [(t1, g1), (t1, g2), (t2, g2), (t2, g3), (g1, culet), (g2, culet), (g3, culet)] {
                edges.move(to: a); edges.addLine(to: b)
            }
            context.stroke(edges, with: .color(Self.deep.opacity(0.45)),
                           style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))

            // A small four-point sparkle on the table, only where there's room for it.
            if w >= 28 {
                let c = p(0.40, 0.13), r = w * 0.085
                var star = Path()
                star.move(to: CGPoint(x: c.x, y: c.y - r))
                star.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: c)
                star.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: c)
                star.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: c)
                star.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: c)
                context.fill(star, with: .color(.white.opacity(0.9)))
            }
        }
        .frame(width: size, height: size * Self.aspect)
        .accessibilityHidden(true)
    }
}
