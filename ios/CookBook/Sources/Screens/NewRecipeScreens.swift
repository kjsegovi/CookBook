import SwiftUI

/// A new recipe, the way the website does it: from a link, from text, or by hand. It is always checked before it is saved.
struct NewRecipeSheet: View {
    let saved: (Recipe) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            NewRecipeScreen(saved: saved)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
    }
}

struct NewRecipeScreen: View {
    var category = "Entrées"
    let saved: (Recipe) -> Void
    @State private var link = ""
    @State private var words = ""

    private var url: String? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines), full = text.contains("://") ? text : "https://" + text
        return URL(string: full).flatMap { $0.host()?.contains(".") == true && ["http", "https"].contains($0.scheme?.lowercased()) ? full : nil }
    }
    var body: some View {
        Form {
            Section {
                TextField("https://", text: $link).keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityLabel("Link")
                NavigationLink("Read this link") { OpenLinkScreen(link: url ?? link, category: category, saved: saved) }.disabled(url == nil)
            } header: { Text("From a link") } footer: { Text("A recipe page, or a YouTube, TikTok or Instagram video.") }
            Section {
                LinesField("Recipe text", example: "Paste a recipe", text: $words)
                NavigationLink("Have Claude sort it out") { ReadTextScreen(text: words, category: category, saved: saved) }.disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).count < 40)
            } header: { Text("From text") } footer: { Text("The text you paste is sent to Claude, made by Anthropic, and nothing else.") }
            Section { NavigationLink("Write it yourself") { RecipeEditor(draft: .blank(category: category), saved: saved) } }
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("New recipe")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Reads a page or video, then shows what it found to check.
struct OpenLinkScreen: View {
    let link: String
    var category = "Entrées"
    let saved: (Recipe) -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var draft: RecipeDraft?
    @State private var problem: String?
    @State private var id = UUID().uuidString.lowercased()

    var body: some View {
        if let draft { RecipeEditor(draft: draft, saved: saved) }
        else {
            List {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted)
                    Button("Try again") { self.problem = nil }
                    NavigationLink("Write it yourself") { RecipeEditor(draft: .blank(link: link, category: category), saved: saved) }
                } else {
                    HStack { Spacer(); ProgressView("Reading the recipe…"); Spacer() }.listRowBackground(Color.clear)
                        .task {
                            do { draft = try await kitchen.server.openLink(link, id: id) }
                            catch { if !Task.isCancelled { problem = CookbookServer.explain(error) } }
                        }
                }
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .navigationTitle("New recipe")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct ReadTextScreen: View {
    let text: String, category: String
    let saved: (Recipe) -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var draft: RecipeDraft?
    @State private var problem: String?

    var body: some View {
        if let draft { RecipeEditor(draft: draft, saved: saved) }
        else {
            List {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted)
                    Button("Try again") { self.problem = nil }
                } else {
                    HStack { Spacer(); ProgressView("Claude is reading it…"); Spacer() }.listRowBackground(Color.clear)
                        .task {
                            do {
                                var new = RecipeDraft.blank(category: category)
                                new.fill(try await kitchen.server.readRecipe(text))
                                new.source = text
                                draft = new
                            } catch { if !Task.isCancelled { problem = CookbookServer.explain(error) } }
                        }
                }
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .navigationTitle("New recipe")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Everything about a new recipe, open for changes. Saving adds it for everyone at home.
struct RecipeEditor: View {
    @State var draft: RecipeDraft
    let saved: (Recipe) -> Void
    @Environment(Kitchen.self) private var kitchen
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?
    @State private var working: Work?
    private enum Work { case saving, reading, discarding }

    private var isMissingRecipe: Bool { draft.ingredients.isEmpty || draft.steps.isEmpty }
    private var canRead: Bool { isMissingRecipe && draft.source.count >= 40 }
    /// The server's advice about pasting into the website doesn't help here.
    private var warnings: [String] {
        let useful = draft.warnings.filter { !$0.contains("connected assistant") }
        return useful.isEmpty && !draft.warnings.isEmpty && isMissingRecipe ? ["The recipe couldn’t be read from this link. You can type it in, or go back and paste its text."] : useful
    }
    private var categories: [String] {
        let own = kitchen.library.categories
        return (draft.category.isEmpty || own.contains(draft.category) ? [] : [draft.category]) + own
    }
    var body: some View {
        Form {
            if let problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
            if canRead {
                Section {
                    Button(working == .reading ? "Claude is reading it…" : "Have Claude read the recipe", systemImage: "sparkles", action: read)
                } footer: { Text("This link has the recipe only in its description or captions. That text is sent to Claude, made by Anthropic, and nothing else.") }
            }
            if !canRead, !warnings.isEmpty {
                Section("Please check") { ForEach(warnings, id: \.self) { Text($0).font(.callout) } }
            }
            Section {
                TextField("Name", text: $draft.title, axis: .vertical).font(.heading(.title3))
                Picker("Category", selection: $draft.category) { ForEach(categories, id: \.self) { Text($0).tag($0) } }
                NumberField("Servings", value: $draft.servings)
                NumberField("Preparation", value: $draft.prepMinutes, unit: "min")
                NumberField("Cooking", value: $draft.cookMinutes, unit: "min")
            }
            Section { LinesField("Ingredients", example: "2 cups rice, rinsed", text: $draft.ingredients) } header: { Text("Ingredients") } footer: { Text("One on each line, with the amount first.") }
            Section { LinesField("Steps", example: "Rinse the rice.", text: $draft.steps) } header: { Text("Steps") } footer: { Text("One on each line.") }
            Section {
                NumberField("Calories", value: $draft.calories)
                NumberField("Protein", value: $draft.protein, unit: "g")
            } header: { Text("One serving, if you know it") } footer: { Text("Meals are matched to your goals with these. You can also work them out from the ingredients later, on the recipe’s page.") }
            Section("Your kitchen notes") { LinesField("Notes", example: "Notes", text: $draft.notes) }
            if !draft.source.isEmpty { Section { DisclosureGroup("What the source said") { Text(draft.source).font(.footnote).textSelection(.enabled) } } }
            if let link = draft.recipe.sourceLink { Section { Link(destination: link) { Label(link.host() ?? "Original", systemImage: "link") } } }
            Button(working == .saving ? "Saving…" : "Save recipe", action: save).wideAction().disabled(!draft.canSave)
            if let id = draft.draftID {
                Section {
                    Button("Discard it", role: .destructive) { discard(id) }
                } footer: { Text("If you leave without saving, it waits as a draft on the website.") }
            }
        }
        .disabled(working != nil)
        .scrollDismissesKeyboard(.immediately)
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle(draft.recipe.title.isEmpty && draft.source.isEmpty ? "New recipe" : "Check the recipe")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(working != nil)
    }

    private func run(_ work: Work, _ job: @escaping () async throws -> Void) {
        (working, problem) = (work, nil)
        Task {
            do { try await job() } catch { problem = CookbookServer.explain(error) }
            working = nil
        }
    }
    private func save() { run(.saving) { saved(try await kitchen.save(draft)) } }
    private func read() { run(.reading) { draft.fill(try await kitchen.server.readRecipe(draft.source)) } }
    private func discard(_ id: String) {
        run(.discarding) {
            try await kitchen.server.command("draft.delete", ["id": id])
            dismiss()
        }
    }
}

/// Recipes from the web and from videos that fit one meal. Claude searches when asked.
struct FindRecipesScreen: View {
    let slot: String
    let saved: (Recipe) -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var wish = ""
    @State private var ideas: [RecipeIdea]?
    @State private var problem: String?
    @State private var searching: Task<Void, Never>?

    var body: some View {
        List {
            if let problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
            if searching != nil {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Claude is looking for recipes…")
                    Text("This can take up to a minute.").font(.footnote).foregroundStyle(.muted)
                }
                .frame(maxWidth: .infinity).padding(.vertical).listRowBackground(Color.clear).accessibilityElement(children: .combine)
                Button("Cancel") { searching?.cancel(); searching = nil }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } else {
                if let ideas {
                    Section {
                        if ideas.isEmpty { Text("Nothing new this time. Try other words.").foregroundStyle(.muted) }
                        ForEach(ideas) { idea in NavigationLink { OpenLinkScreen(link: idea.url, category: slot == "Breakfast" ? "Breakfast" : "Entrées", saved: saved) } label: { IdeaRow(idea: idea) } }
                    } header: { if !ideas.isEmpty { Text("Tap one to look it over") } } footer: { if !ideas.isEmpty { Text("Found by Claude. Check the recipe itself for anything you can’t eat.") } }
                }
                Section {
                    TextField("Something warm with chicken", text: $wish, axis: .vertical).lineLimit(1...4).accessibilityLabel("What you feel like")
                } header: { Text("What do you feel like? (optional)") } footer: {
                    Text("Claude, made by Anthropic, gets what you type here, the calories and protein for this meal, foods you leave out and a few recipe titles you like. It searches recipe sites and YouTube.")
                }
                Button(ideas == nil ? "Ask Claude" : "Ask again", action: search).wideAction()
            }
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle("Find something new")
        .navigationBarTitleDisplayMode(.inline)
    }
    private func search() {
        problem = nil
        searching = Task {
            do {
                let found = try await kitchen.server.findRecipes(for: slot, goals: kitchen.diary.log.goals.values, choices: kitchen.planner.saved.choices ?? PlanChoices(), wish: wish)
                if !Task.isCancelled { ideas = found }
            } catch { if !Task.isCancelled { problem = CookbookServer.explain(error) } }
            if !Task.isCancelled { searching = nil }
        }
    }
}

struct IdeaRow: View {
    let idea: RecipeIdea
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(idea.title).font(.headline)
            HStack(spacing: 5) {
                Image(systemName: idea.isVideo ? "play.rectangle" : "globe").accessibilityHidden(true)
                Text(idea.from)
            }
            .font(.footnote).foregroundStyle(.muted)
            let facts = [idea.calories.map { "\(Nutrient.calories.text($0)) calories" }, idea.protein.map { "\(Nutrient.protein.text($0)) protein" }, idea.minutes.map(\.minutesText)].compactMap(\.self)
            if !facts.isEmpty { Text(facts.joined(separator: ", ")).font(.footnote).foregroundStyle(.muted) }
            if !idea.why.isEmpty { Text(idea.why).font(.footnote) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A box for several lines. In a text field, Return would close the keyboard instead of starting the next line.
struct LinesField: View {
    let name: String, example: String
    @Binding var text: String
    init(_ name: String, example: String, text: Binding<String>) { (self.name, self.example, _text) = (name, example, text) }

    var body: some View {
        TextEditor(text: $text)
            .frame(minHeight: 96)
            .scrollDisabled(true)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, -5)
            .overlay(alignment: .topLeading) {
                if text.isEmpty { Text(example).foregroundStyle(.tertiary).padding(.top, 8).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .accessibilityLabel(name)
    }
}
