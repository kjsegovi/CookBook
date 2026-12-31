import SwiftUI

struct SignInScreen: View {
    @Environment(Kitchen.self) private var kitchen
    @State private var email = ""
    @State private var password = ""
    @State private var isWorking = false
    @FocusState private var focus: Field?
    private enum Field { case email, password }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("HealthyTracking").font(.heading(.largeTitle)).accessibilityAddTraits(.isHeader)
                Text("Your food and water, beside the recipes you cook. Use the CookBook sign-in you already have.").foregroundStyle(.muted).padding(.bottom, 8)
                TextField("Email", text: $email)
                    .textContentType(.username).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focus, equals: .email).submitLabel(.next)
                    .onSubmit { focus = .password }
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .focused($focus, equals: .password).submitLabel(.go)
                    .onSubmit(signIn)
                if let problem = kitchen.problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(.danger).font(.callout)
                }
                Button(action: signIn) {
                    Group { if isWorking { ProgressView() } else { Text("Sign in") } }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.action).controlSize(.large)
                .disabled(isWorking || email.isEmpty || password.isEmpty)
                Link("Forgot your password?", destination: Backend.website).font(.callout)
            }
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: 420)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(.paper)
    }

    private func signIn() {
        guard !isWorking, !email.isEmpty, !password.isEmpty else { return }
        isWorking = true
        Task {
            await kitchen.signIn(email: email, password: password)
            isWorking = false
        }
    }
}
