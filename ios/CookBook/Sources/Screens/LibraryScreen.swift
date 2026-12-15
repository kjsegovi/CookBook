import SwiftUI

/// The recipe list and, beside it when there is room, the open recipe.
struct LibraryScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @State private var search = RecipeSearch()
    @State private var selection: String?
    /// Lives here, above the split view, so folding the phone can't end a cook or lose the step.
    @State private var cooking: CookingSession?

    var body: some View {
        NavigationSplitView {
            RecipeList(search: $search, selection: $selection)
        } detail: {
            NavigationStack {
                if let selection, let recipe = kitchen.library.byID[selection] {
                    RecipeScreen(recipe: recipe, open: { self.selection = $0 }, cook: { cooking = CookingSession(recipe: recipe, servings: $0) })
                        .id(selection)
                } else if selection != nil {
                    ContentUnavailableView("This recipe was deleted", systemImage: "book.closed")
                } else {
                    ContentUnavailableView("Choose a recipe", systemImage: "book")
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .fullScreenCover(item: $cooking) { CookingScreen(session: $0) }
    }
}

private struct RecipeList: View {
    @Environment(Kitchen.self) private var kitchen
    @Binding var search: RecipeSearch
    @Binding var selection: String?
    @State private var isAskingToSignOut = false

    var body: some View {
        let results = search.results(in: kitchen.library)
        List(selection: $selection) {
            if let problem = kitchen.problem {
                Label(kitchen.hasCookbook ? "Not up to date. Showing recipes saved on this phone." : problem, systemImage: "wifi.slash")
                    .font(.callout).foregroundStyle(.muted)
                    .selectionDisabled()
            }
            Section {
                ForEach(results) { recipe in
                    RecipeRow(title: recipe.title, photo: recipe.images.first, category: recipe.categories.first,
                              minutes: recipe.totalMinutes, rating: recipe.rating, isFavorite: recipe.favorite)
                        .tag(recipe.id)
                }
            } header: {
                if !kitchen.library.recipes.isEmpty { Text("^[\(results.count) recipe](inflect: true)") }
            }
        }
        .overlay { if results.isEmpty { emptyMessage } }
        .navigationTitle("Recipes")
        .searchable(text: $search.text, prompt: "Recipe, ingredient or tag")
        .refreshable { await kitchen.refresh() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) { FilterMenu(search: $search, categories: kitchen.library.categories) }
            ToolbarItem(placement: .secondaryAction) {
                Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right") { isAskingToSignOut = true }
            }
        }
        .confirmationDialog("Sign out of CookBook?", isPresented: $isAskingToSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await kitchen.signOut() } }
        } message: {
            Text("You’re signed in as \(kitchen.email). Recipes saved on this phone are removed. Your cookbook isn’t changed.")
        }
    }

    @ViewBuilder private var emptyMessage: some View {
        if !kitchen.hasCookbook {
            if kitchen.isRefreshing { ProgressView("Opening your cookbook…") }
            else { Button("Try again", systemImage: "arrow.clockwise") { Task { await kitchen.refresh() } }.buttonStyle(.bordered) }
        } else if kitchen.library.recipes.isEmpty {
            ContentUnavailableView("No recipes yet", systemImage: "book", description: Text("Recipes you add on the website show up here."))
        } else if search.hasFilters {
            ContentUnavailableView {
                Label("No matching recipes", systemImage: "magnifyingglass")
            } actions: { Button("Clear filters") { search.clearFilters() } }
        } else {
            ContentUnavailableView.search(text: search.text)
        }
    }
}

private struct RecipeRow: View {
    let title: String, photo: String?, category: String?, minutes: Double, rating: Int, isFavorite: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // Very large text needs the full width, so the photo moves above it.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            PhotoView(reference: photo).frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.heading(.headline)).lineLimit(textSize.isAccessibilitySize ? nil : 3)
                Text([category, minutes > 0 ? minutes.minutesText : nil].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.muted)
                Stars(rating: rating)
            }
            if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
            if isFavorite { Image(systemName: "heart.fill").foregroundStyle(.accent).accessibilityLabel("Favorite") }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct FilterMenu: View {
    @Binding var search: RecipeSearch
    let categories: [String]

    var body: some View {
        Menu("Filter and sort", systemImage: search.hasFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") {
            Picker("Sort by", selection: $search.sort) { ForEach(RecipeSearch.Sort.allCases) { Text($0.rawValue) } }
            Picker("Collection", selection: $search.collection) { ForEach(RecipeSearch.Collection.allCases) { Text($0.rawValue) } }
            Picker("Category", selection: $search.category) {
                Text("All categories").tag("")
                ForEach(categories, id: \.self) { Text($0).tag($0) }
            }
            Picker("Rating", selection: $search.minimumRating) {
                Text("Any rating").tag(0)
                ForEach([5, 4, 3, 2, 1], id: \.self) { Text($0 == 5 ? "5 stars" : "\($0) stars or more").tag($0) }
            }
            Picker("Time", selection: $search.maximumMinutes) {
                Text("Any cooking time").tag(0)
                Text("Up to 15 minutes").tag(15)
                Text("Up to 30 minutes").tag(30)
                Text("Up to 1 hour").tag(60)
            }
            if search.hasFilters { Button("Clear filters", systemImage: "xmark") { search.clearFilters() } }
        }
        .pickerStyle(.menu)
    }
}
