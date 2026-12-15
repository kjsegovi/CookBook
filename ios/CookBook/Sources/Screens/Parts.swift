import SwiftUI

extension Font {
    /// The website's serif headings, using the iPhone's own serif so text sizes still follow Settings.
    static func heading(_ style: Font.TextStyle) -> Font { .system(style, design: .serif, weight: .semibold) }
}

/// A recipe photo, or a quiet placeholder until there is one. Fills whatever space it is given.
struct PhotoView: View {
    let reference: String?
    var variant = PhotoVariant.thumbnail
    @Environment(Kitchen.self) private var kitchen
    @State private var shown: (reference: String, image: UIImage)?

    private struct Attempt: Equatable { let reference: String?, number: Int }

    var body: some View {
        let image = shown?.reference == reference ? shown?.image : nil
        Rectangle()
            .fill(.wash)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else { Image(systemName: "fork.knife").foregroundStyle(.muted).imageScale(.large) }
            }
            .clipped()
            .accessibilityHidden(true)
            // Photos that couldn't load try again after the next good refresh.
            .task(id: Attempt(reference: reference, number: image == nil ? kitchen.refreshes : 0)) {
                guard let reference, shown?.reference != reference else { return }
                if let image = await kitchen.photos.image(reference, variant), !Task.isCancelled { shown = (reference, image) }
            }
    }
}

struct Stars: View {
    let rating: Int
    var body: some View {
        if rating > 0 {
            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { Image(systemName: $0 <= rating ? "star.fill" : "star") }
            }
            .font(.caption)
            .foregroundStyle(.amber)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Rated \(rating) of 5")
        }
    }
}

extension Double {
    /// "45 min" or "1 hr 20 min".
    var minutesText: String { Duration.seconds(self * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)) }
    var servingsText: String { formatted(.number.precision(.fractionLength(0...2))) + (self == 1 ? " serving" : " servings") }
}
