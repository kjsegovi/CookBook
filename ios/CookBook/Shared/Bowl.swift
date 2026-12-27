import SwiftUI

extension Font {
    /// The website's serif headings, using the iPhone's own serif so text sizes still follow Settings.
    static func heading(_ style: Font.TextStyle) -> Font { .system(style, design: .serif, weight: .semibold) }
}

/// The day's food as a filling bowl: protein at the bottom, then carbs, then fat.
struct BowlView: View {
    let amounts: Amounts, goal: Double?

    /// Each layer's share of the bowl, bottom first.
    static func layers(_ amounts: Amounts, goal: Double?) -> [(color: Color, share: Double)] {
        guard let calories = amounts[.calories], calories > 0 else { return [] }
        // Without a goal the bowl shows only the mix, always filled to the same height.
        let level = goal.map { min(calories / $0, 1) } ?? 0.7
        let energy: [(Color, Double)] = [(Color.accent, (amounts[.protein] ?? 0) * 4), (Color.grain, (amounts[.carbs] ?? 0) * 4), (Color.cream, (amounts[.fat] ?? 0) * 9)]
        let total = energy.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return [(Color.grain, level)] }
        return energy.map { (color: $0.0, share: $0.1 / total * level) }
    }

    var body: some View {
        let layers = Self.layers(amounts, goal: goal)
        VStack(spacing: 0) {
            Capsule().fill(.accent).frame(height: 6)
            HalfBowl().fill(.wash)
                .overlay {
                    GeometryReader { space in
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            ForEach(layers.indices.reversed(), id: \.self) { index in
                                Rectangle().fill(layers[index].color).frame(height: space.size.height * layers[index].share)
                            }
                        }
                    }
                    .clipShape(HalfBowl())
                }
                .overlay { HalfBowl().stroke(.accent, lineWidth: 3) }
                .aspectRatio(1.9, contentMode: .fit)
                .padding(.horizontal, 8)
            Capsule().fill(.accent).frame(width: 64, height: 5).padding(.top, 3)
        }
        .accessibilityHidden(true)
    }
}
private struct HalfBowl: Shape {
    func path(in rect: CGRect) -> Path {
        // How far a quarter circle's control points sit from its ends.
        let bend: CGFloat = 0.5523, sideways: CGFloat = rect.width / 2 * bend, down: CGFloat = rect.minY + rect.height * bend
        let bottom = CGPoint(x: rect.midX, y: rect.maxY)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addCurve(to: bottom, control1: CGPoint(x: rect.maxX, y: down), control2: CGPoint(x: rect.midX + sideways, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.minX, y: rect.minY), control1: CGPoint(x: rect.midX - sideways, y: rect.maxY), control2: CGPoint(x: rect.minX, y: down))
        path.closeSubpath()
        return path
    }
}
