import SwiftUI
import Supabase

/// Signs the admin in. Under row-level security every write needs the admin's
/// token — the same account used on the website.
///
/// The website account signs in with Google, so it has no password until one is
/// set in Supabase. The password comes first: the emailed 6-digit code goes
/// through Supabase's built-in mailer, which allows 2 emails an hour for the
/// whole project and then answers "rate limit exceeded" to everything. The code
/// stays as the fallback — Supabase matches the existing user by email, whichever
/// way that user was created.
struct AdminLoginView: View {
    @EnvironmentObject var service: SupabaseService

    private enum Step { case enterEmail, enterCode, password }

    @State private var step: Step = .password
    @State private var email = ""
    @State private var code = ""
    @State private var password = ""
    @State private var showPassword = false
    @FocusState private var passwordFocused: Bool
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
                    passwordField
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

    /// Hidden by default, with an eye to check it. A mistyped password on a touch
    /// keyboard is invisible, and the server answers it exactly as it answers a
    /// wrong email: "invalid credentials".
    private var passwordField: some View {
        HStack(spacing: 0) {
            Group {
                if showPassword {
                    TextField("Password", text: $password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField("Password", text: $password)
                }
            }
            .textContentType(.password)
            .focused($passwordFocused)
            .submitLabel(.go)
            .onSubmit { if canSubmit { signInWithPassword() } }
            .padding(.vertical, 16)

            Button {
                showPassword.toggle()
                // The field is rebuilt as the other kind of control, which drops the cursor.
                DispatchQueue.main.async { passwordFocused = true }
            } label: {
                Image(systemName: showPassword ? "eye.slash" : "eye")
                    .foregroundColor(.secondary)
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showPassword ? "Hide password" : "Show password")
        }
        .padding(.leading, 16)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(12)
    }

    private static func authCode(_ error: Error) -> ErrorCode? {
        guard case .api(_, let code, _, _)? = error as? AuthError else { return nil }
        return code
    }

    /// Supabase answers in its own words, and two of its answers send the cashier
    /// the wrong way when shown raw: "rate limit exceeded" reads like a fault to
    /// wait out, and "invalid credentials" does not say a typo is the likely cause.
    private func friendly(_ error: Error) -> String {
        switch Self.authCode(error) {
        case .overEmailSendRateLimit:
            return "Sign-in emails are capped at 2 an hour and that is used up. Sign in with your password instead."
        case .invalidCredentials:
            return "That email and password don't match. Tap the eye to check what you typed."
        default:
            return error.localizedDescription
        }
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
                errorMessage = friendly(error)
                // Another code cannot be sent this hour, so do not leave them here.
                if Self.authCode(error) == .overEmailSendRateLimit { step = .password }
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
                errorMessage = friendly(error)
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
                errorMessage = friendly(error)
            }
            isWorking = false
        }
    }
}
