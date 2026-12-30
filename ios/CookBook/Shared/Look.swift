import SwiftUI

extension Font {
    /// Bold headings that still follow the text size chosen in Settings.
    static func heading(_ style: Font.TextStyle) -> Font { .system(style, weight: .bold) }
}

extension Nutrient {
    /// Each macro keeps one color everywhere.
    var color: Color {
        switch self {
        case .carbs: .carbs
        case .fat: .fat
        case .protein: .protein
        default: .accent
        }
    }
    /// The order the rings and columns use.
    static let ringOrder: [Nutrient] = [.carbs, .fat, .protein]
}

extension Amounts {
    /// Each macro's part of the energy in all three, from 0 to 1. Empty when none is known.
    var macroShares: [Nutrient: Double] {
        let energy: [Nutrient: Double] = [.carbs: (self[.carbs] ?? 0) * 4, .fat: (self[.fat] ?? 0) * 9, .protein: (self[.protein] ?? 0) * 4]
        let total = energy.values.reduce(0, +)
        return total > 0 ? energy.mapValues { $0 / total } : [:]
    }
}

/// A rounded bar that fills toward a goal and no further.
struct GoalBar: View {
    let share: Double
    var tint = Color.accent
    var height: CGFloat = 8
    /// From 0 to 1, also when there is no goal or it is passed.
    nonisolated static func share(_ amount: Double, of goal: Double?) -> Double {
        guard let goal, goal > 0, amount.isFinite else { return 0 }
        return min(max(amount / goal, 0), 1)
    }
    var body: some View {
        Capsule().fill(.track)
            .overlay {
                GeometryReader { space in
                    if share > 0 { Capsule().fill(tint).frame(width: max(space.size.width * min(share, 1), height)) }
                }
            }
            .frame(height: height)
            .accessibilityHidden(true)
    }
}

/// A ring in one or more colors. Shares that don't add up to 1 leave the rest empty.
struct Ring: View {
    struct Part: Identifiable { let id: String, share: Double, color: Color }
    let parts: [Part]
    var width: CGFloat = 8

    /// Where each part starts and ends around the ring.
    nonisolated static func arcs(_ shares: [Double]) -> [ClosedRange<Double>] {
        var end = 0.0
        return shares.map { share in
            let start = end
            end = min(start + max(share, 0), 1)
            return start...end
        }
    }
    var body: some View {
        let arcs = Self.arcs(parts.map(\.share)), gap = parts.filter { $0.share > 0 }.count > 1 ? 0.006 : 0
        ZStack {
            Circle().stroke(.track, lineWidth: width)
            ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                let arc = arcs[index]
                if arc.upperBound - arc.lowerBound > gap * 2 {
                    Circle().trim(from: arc.lowerBound + gap, to: arc.upperBound - gap).stroke(part.color, style: StrokeStyle(lineWidth: width, lineCap: parts.count == 1 ? .round : .butt))
                }
            }
        }
        .rotationEffect(.degrees(-90))
        .padding(width / 2)
        .accessibilityHidden(true)
    }
}
extension Ring {
    init(share: Double, tint: Color = .accent, width: CGFloat = 8) { self.init(parts: [Part(id: "all", share: share, color: tint)], width: width) }
    init(macrosOf amounts: Amounts, width: CGFloat = 8) {
        let shares = amounts.macroShares
        self.init(parts: Nutrient.ringOrder.map { Part(id: $0.id, share: shares[$0] ?? 0, color: $0.color) }, width: width)
    }
}

/// The small rounded buttons at the end of a row.
struct PillStyle: ButtonStyle {
    var isFilled = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold)).lineLimit(1)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .foregroundStyle(isFilled ? Color.white : Color.accent)
            .background(isFilled ? Color.action : Color.wash, in: .capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
            .frame(minHeight: 44).contentShape(.rect)
    }
}
extension ButtonStyle where Self == PillStyle {
    static var pill: PillStyle { PillStyle() }
    static var filledPill: PillStyle { PillStyle(isFilled: true) }
}
