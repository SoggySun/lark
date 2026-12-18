import Foundation
import AuthenticationServices
import Security
#if canImport(AppKit)
import AppKit
#endif

/// Sign in with Apple.
///
/// Lark keeps only Apple's opaque user ID (a random string that means nothing outside Lark) and, the first
/// time you sign in, the name Apple shares. No password ever passes through Lark, and there's no Lark server:
/// your data syncs through your own iCloud (see CloudSync).
@MainActor
final class Account: NSObject, ObservableObject {
    static let shared = Account()

    enum Status: Equatable { case notConfigured, signedOut, signingIn, signedIn, failed(String) }

    @Published private(set) var status: Status = .signedOut
    @Published private(set) var displayName: String?

    private var userID: String? { Keychain.get("apple-user-id") }

    /// Sign in with Apple and iCloud need capabilities that only an Apple Developer account can grant
    /// (they're baked into the app's signature). Until the app is signed with them, Lark shows "needs setup".
    static var isConfigured: Bool {
        Entitlements.has("com.apple.developer.applesignin") && Entitlements.has("com.apple.developer.icloud-services")
    }

    override init() {
        super.init()
        displayName = Keychain.get("apple-display-name")
        guard Self.isConfigured else { status = .notConfigured; return }
        status = userID == nil ? .signedOut : .signedIn
    }

    /// Checks with Apple that the sign-in is still valid (you can revoke it in your Apple ID settings).
    func refresh() {
        guard Self.isConfigured, let id = userID else { return }
        ASAuthorizationAppleIDProvider().getCredentialState(forUserID: id) { state, _ in
            Task { @MainActor in
                if state == .revoked || state == .notFound { self.signOut() }
            }
        }
    }

    func handle(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let auth):
            guard let cred = auth.credential as? ASAuthorizationAppleIDCredential else { return }
            Keychain.set(cred.user, for: "apple-user-id")
            if let name = cred.fullName {
                let n = PersonNameComponentsFormatter.localizedString(from: name, style: .default)
                if !n.isEmpty { Keychain.set(n, for: "apple-display-name"); displayName = n }
            }
            status = .signedIn
            Task { await CloudSync.shared.syncNow() }
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code == .canceled { status = .signedOut; return }
            status = .failed(error.localizedDescription)
        }
    }

    func signOut() {
        Keychain.set(nil, for: "apple-user-id")
        Keychain.set(nil, for: "apple-display-name")
        displayName = nil
        status = Self.isConfigured ? .signedOut : .notConfigured
        CloudSync.shared.reset()
    }

    var isSignedIn: Bool { status == .signedIn }
}

/// Reads the app's own code-signing entitlements, to know which cloud features it's allowed to use.
enum Entitlements {
    static func has(_ key: String) -> Bool {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, key as CFString, nil) != nil
        #else
        return false   // iCloud sync needs the paid developer account; the iPhone build runs without it
        #endif
    }
}
