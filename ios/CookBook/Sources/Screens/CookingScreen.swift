import SwiftUI

/// One cook in progress. Kept outside the screens so the step and crossed-off ingredients survive folding.
@MainActor @Observable
final class CookingSession: Identifiable {
    let recipe: Recipe, servings: Double
    var step = 0
    var crossed: Set<String> = []
    var showsIngredients = false

    init(recipe: Recipe, servings: Double) { (self.recipe, self.servings) = (recipe, servings) }
}

/// Big text, one step at a time, with the screen kept on.
/// Closed: the step, with ingredients a tap away. Open or folded: ingredients on one half, the step on the other.
struct CookingScreen: View {
    @Bindable var session: CookingSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        NavigationStack {
            Group {
                if width == .regular {
                    ArrangementView { CookingIngredients(session: session) } secondary: { CookingStep(session: session) }
                        .arrangementViewStyle(.split)
                } else {
                    CookingStep(session: session)
                }
            }
            .background(.paper)
            .navigationTitle(session.recipe.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Stop cooking", systemImage: "xmark") { dismiss() } }
                if width != .regular {
                    ToolbarItem(placement: .primaryAction) { Button("Ingredients", systemImage: "list.bullet") { session.showsIngredients = true } }
                }
            }
        }
        // Unfolding shows the ingredients beside the step, so the sheet isn't needed there.
        .sheet(isPresented: Binding(get: { session.showsIngredients && width != .regular }, set: { session.showsIngredients = $0 })) {
            NavigationStack {
                CookingIngredients(session: session)
                    .background(.paper)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { session.showsIngredients = false } } }
            }
            .presentationDetents([.medium, .large])
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

private struct CookingIngredients: View {
    @Bindable var session: CookingSession
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Ingredients").font(.heading(.title2))
                Text("For \(session.servings.servingsText)").foregroundStyle(.muted)
                IngredientList(ingredients: session.recipe.ingredients, servings: session.servings, original: session.recipe.servings, crossed: $session.crossed)
                    .font(.title3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
    }
}

private struct CookingStep: View {
    @Bindable var session: CookingSession
    private var last: Int { session.recipe.steps.count - 1 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Step \(session.step + 1) of \(session.recipe.steps.count)").font(.headline).foregroundStyle(.accent)
                Text(session.recipe.steps[session.step]).font(.title).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .id(session.step)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { session.step -= 1 } label: { Label("Back", systemImage: "chevron.left").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered).disabled(session.step == 0)
                Button { session.step += 1 } label: { HStack { Text("Next"); Image(systemName: "chevron.right").accessibilityHidden(true) }.frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).tint(.action).disabled(session.step == last)
            }
            .controlSize(.extraLarge)
            .padding()
        }
        .sensoryFeedback(.selection, trigger: session.step)
    }
}
