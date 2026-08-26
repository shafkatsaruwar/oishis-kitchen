import SwiftUI

/// Signs the admin in. Under row-level security every write needs the admin's
/// token — the same account used on the website.
///
/// The website account signs in with Google, which means it may have no
/// password at all. So the default here is an emailed 6-digit code: Supabase
/// matches the existing user by email, whichever way that user was created.
/// A password field is kept as an alternative for accounts that have one.
struct AdminLoginView: View {
    @EnvironmentObject var service: SupabaseService

    private enum Step { case enterEmail, enterCode, password }

    @State private var step: Step = .enterEmail
    @State private var email = ""
    @State private var code = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var sentTo: String?

    private let gold = Color(red: 0.788, green: 0.659, blue: 0.298)

    var body: some View {
        VStack(spacing: 22) {
            Spacer()

            VStack(spacing: 8) {
                Image("OishiLogo")
                    .resizable().scaledToFit()
                    .frame(width: 84, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                Text("Oishi's Kitchen")
                    .font(.custom("Georgia", size: 26)).bold()
                    .foregroundColor(gold)
                Text("Admin sign in")
                    .font(.caption).foregroundColor(.secondary)
            }

            VStack(spacing: 12) {
                switch step {
                case .enterEmail:
                    emailField
                    primaryButton("Email me a code") { sendCode() }
                    Text("We'll send a 6-digit code to your admin email.")
                        .font(.caption2).foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Use a password instead") { step = .password }
                        .font(.caption).foregroundColor(.secondary)

                case .enterCode:
                    Text("Code sent to \(sentTo ?? email)")
                        .font(.caption).foregroundColor(.secondary)
                    TextField("6-digit code", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .multilineTextAlignment(.center)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .padding()
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(12)
                    primaryButton("Sign in") { verifyCode() }
                    HStack(spacing: 16) {
                        Button("Send again") { sendCode() }
                        Button("Change email") {
                            step = .enterEmail
                            code = ""
                        }
                    }
                    .font(.caption).foregroundColor(.secondary)

                case .password:
                    emailField
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .padding()
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(12)
                    primaryButton("Sign in") { signInWithPassword() }
                    Button("Email me a code instead") { step = .enterEmail }
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 28)

            Spacer()
            Spacer()
        }
        .alert("Couldn't Sign In", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "Unknown error")
        }
        .interactiveDismissDisabled()
    }

    private var emailField: some View {
        TextField("Email", text: $email)
            .textContentType(.username)
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding()
            .background(Color(.secondarySystemBackground))
            .cornerRadius(12)
    }

    @ViewBuilder
    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Spacer()
                if isWorking {
                    ProgressView().tint(.white)
                } else {
                    Text(title).fontWeight(.bold)
                }
                Spacer()
            }
            .padding(.vertical, 15)
            .background(canSubmit ? gold : Color(.tertiaryLabel))
            .foregroundColor(.white)
            .cornerRadius(12)
        }
        .buttonStyle(.plain)
        .disabled(!canSubmit)
    }

    private var canSubmit: Bool {
        if isWorking { return false }
        switch step {
        case .enterEmail: return email.contains("@")
        case .enterCode:  return code.count >= 6
        case .password:   return email.contains("@") && password.count >= 6
        }
    }

    private var trimmedEmail: String {
        email.trimmingCharacters(in: .whitespaces).lowercased()
    }

    private func sendCode() {
        isWorking = true
        Task {
            do {
                try await service.sendEmailCode(email: trimmedEmail)
                sentTo = trimmedEmail
                step = .enterCode
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func verifyCode() {
        isWorking = true
        Task {
            do {
                try await service.verifyEmailCode(
                    email: sentTo ?? trimmedEmail,
                    code: code.trimmingCharacters(in: .whitespaces)
                )
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func signInWithPassword() {
        isWorking = true
        Task {
            do {
                try await service.signIn(email: trimmedEmail, password: password)
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}
