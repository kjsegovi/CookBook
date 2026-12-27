import PhotosUI
import SwiftUI

/// Works out a meal from one picture. Everything is checked by the person before it's logged.
struct MealPhotoScreen: View {
    let day: Day
    @State var meal: Meal
    let done: () -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var photo: PhotoMeal
    @State private var picked: PhotosPickerItem?
    @State private var isTaking = false
    @State private var fixing: PhotoMeal.Item?
    @State private var isAdding = false

    init(day: Day, meal: Meal, server: CookbookServer, done: @escaping () -> Void) {
        (self.day, self.done) = (day, done)
        _meal = State(initialValue: meal)
        _photo = State(initialValue: PhotoMeal { try await server.searchFoods($0) })
    }

    var body: some View {
        List {
            if let picture = photo.picture {
                Image(uiImage: picture).resizable().scaledToFill().frame(height: 220).frame(maxWidth: .infinity).clipShape(.rect(cornerRadius: 16))
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).accessibilityLabel("Your picture")
            }
            if let problem = photo.problem { Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.muted) }
            switch photo.phase {
            case .choosing: choosing
            case .reading: HStack { Spacer(); ProgressView("Looking at your meal…"); Spacer() }.listRowBackground(Color.clear)
            case .checking: checking
            }
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle(photo.phase == .checking ? "Check before you add" : "Photo of your meal")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task { photo.open(try? await item.loadTransferable(type: Data.self)) }
        }
        .fullScreenCover(isPresented: $isTaking) {
            CameraScreen { data in
                isTaking = false
                if let data { photo.open(data) }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $fixing) { item in FixFoodSheet(item: item) { new in photo.change(item.id) { $0 = new } } remove: { photo.items.removeAll { $0.id == item.id } } }
        .sheet(isPresented: $isAdding) { NavigationStack { FoodFinder(title: "Add something I missed") { photo.add($0); isAdding = false } } }
        .onDisappear { if !isTaking && fixing == nil && !isAdding { photo.startOver() } }
    }

    @ViewBuilder private var choosing: some View {
        if let obstacle = photo.reader.obstacle {
            ContentUnavailableView("Pictures can’t be read right now", systemImage: "camera", description: Text(obstacle + " You can still search, scan a barcode, or add calories yourself."))
                .listRowBackground(Color.clear)
        } else {
            Section {
                if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("Take a picture", systemImage: "camera") { isTaking = true } }
                PhotosPicker(selection: $picked, matching: .images) { Label("Choose a picture", systemImage: "photo") }
            } footer: {
                Text("Your iPhone works out what’s in the picture by itself. The picture isn’t saved or sent anywhere. Only the names of the foods are looked up.")
            }
        }
    }
    @ViewBuilder private var checking: some View {
        Section {
            ForEach(photo.items) { item in
                Button { fixing = item } label: { row(item) }.buttonStyle(.plain)
                    .swipeActions { Button("Remove", systemImage: "trash", role: .destructive) { photo.items.removeAll { $0.id == item.id } } }
            }
            Button("Add something I missed", systemImage: "plus") { isAdding = true }
        } header: { Text("I found these. Tap one to fix it.") }
        Section {
            AmountSummary(amounts: photo.total).padding(.vertical, 4)
            MealPicker(meal: $meal)
        } footer: {
            Text((photo.unknownCount > 0 ? "Foods without numbers aren’t counted. Tap one to choose a match. " : "") + "An estimate from one photo. Amounts are the hardest part.")
        }
        Button("Add to \(meal.rawValue)") {
            for food in photo.entries(meal) { kitchen.diary.save(.food(food), on: day) }
            done()
        }
        .wideAction()
        .disabled(photo.isLooking || photo.entries(meal).isEmpty)
        Button("Use another picture") { photo.startOver() }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
    }
    private func row(_ item: PhotoMeal.Item) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                Text([item.amountText, item.isGuess ? "a guess for cooking" : nil, item.food.flatMap { $0.name == item.name ? nil : "counted as " + $0.name }].compactMap(\.self).joined(separator: ", "))
                    .font(.footnote).foregroundStyle(.muted)
            }
            Spacer(minLength: 8)
            switch item.match {
            case .looking: ProgressView()
            case .unknown: Text("Choose a match").foregroundStyle(.accent)
            case .found: Text(item.amounts?[.calories].map(Nutrient.calories.text) ?? "Not known").fontWeight(.semibold)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens it to change or remove")
    }
}

/// Changes how much there was, or which food it is.
private struct FixFoodSheet: View {
    @State var item: PhotoMeal.Item
    let save: (PhotoMeal.Item) -> Void, remove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var count: Double?
    @State private var isChoosing = false

    init(item: PhotoMeal.Item, save: @escaping (PhotoMeal.Item) -> Void, remove: @escaping () -> Void) {
        (self.save, self.remove) = (save, remove)
        _item = State(initialValue: item)
        _count = State(initialValue: item.count)
    }
    private var changed: PhotoMeal.Item { var item = item; item.count = count ?? 0; return item }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(item.name).font(.heading(.title2)).accessibilityAddTraits(.isHeader)
                    if let amounts = changed.amounts { AmountSummary(amounts: amounts).padding(.vertical, 4) }
                }
                Section {
                    NumberField("How many", value: $count)
                    Picker("Measure", selection: $item.portion) { ForEach(measures, id: \.self) { Text($0.label).tag($0) } }
                }
                Section {
                    Button(item.food == nil ? "Choose a match" : "Choose another food", systemImage: "magnifyingglass") { isChoosing = true }
                    Button("Remove from this meal", systemImage: "trash", role: .destructive) { remove(); dismiss() }
                } footer: { if let food = item.food { Text("Counted as \(food.name).") } }
            }
            .scrollContentBackground(.hidden)
            .background(.paper)
            .navigationTitle("Fix this food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(changed); dismiss() }.disabled((count ?? 0) <= 0) }
            }
            .navigationDestination(isPresented: $isChoosing) {
                FoodFinder(title: "Choose a match", text: item.name.prefix { $0 != "," }.description) { food in
                    // A weight still means the same for another food; a household measure doesn't.
                    if item.portion.quantity != 1 { (item.portion, count) = (.init(label: "1 \(food.basis.rawValue)", quantity: 1), changed.quantity) }
                    (item.match, item.name, item.isGuess) = (.found(food), food.name, false)
                    isChoosing = false
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
    private var measures: [Food.Portion] {
        let choices = item.food?.choices ?? []
        return choices.contains(item.portion) ? choices : [item.portion] + choices
    }
}

/// Searches the food databases and hands back one food.
private struct FoodFinder: View {
    let title: String
    @State var text = ""
    let choose: (Food) -> Void
    @Environment(Kitchen.self) private var kitchen
    @State private var results: [Food] = []
    @State private var message: String?
    @State private var searched: String?

    var body: some View {
        List {
            if let message { Text(message).foregroundStyle(.muted) }
            ForEach(results) { food in
                Button { choose(food) } label: {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(food.name)
                            if !food.brand.isEmpty { Text(food.brand).font(.footnote).foregroundStyle(.muted) }
                        }
                        Spacer(minLength: 8)
                        Text(food.per100[.calories].map { "\(Nutrient.calories.text($0)) in 100 \(food.basis.rawValue)" } ?? "Not known").font(.footnote).foregroundStyle(.muted)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .scrollContentBackground(.hidden)
        .background(.paper)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Food or brand")
        .onSubmit(of: .search) { searched = text.trimmingCharacters(in: .whitespaces) }
        .task { if text.count >= 2 { searched = text } }
        .task(id: searched) {
            guard let searched, searched.count >= 2 else { return }
            message = "Looking for foods…"
            do {
                results = try await kitchen.server.searchFoods(searched)
                message = results.isEmpty ? "No foods found. Try fewer words." : nil
            } catch { if !Task.isCancelled { message = (error as? ServerError)?.message ?? ServerError.offline.message } }
        }
    }
}

/// The camera, for one picture that is never saved.
private struct CameraScreen: UIViewControllerRepresentable {
    let taken: (Data?) -> Void
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(taken: taken) }
    @MainActor final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let taken: (Data?) -> Void
        init(taken: @escaping (Data?) -> Void) { self.taken = taken }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            taken((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9))
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { taken(nil) }
    }
}
