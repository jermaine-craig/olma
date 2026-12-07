import Foundation

/// Builds the olma.app/feedback deep link, tagging the source as the app and
/// attaching diagnostics so bug reports arrive with version + OS attached.
/// Pure + side-effect free so it can be unit tested; the menu action opens it.
enum FeedbackURL {
    private static let base = "https://olma.app/feedback"

    static func build(version: String?, os: String, email: String?) -> URL? {
        var components = URLComponents(string: base)
        var items: [URLQueryItem] = [URLQueryItem(name: "source", value: "app")]
        if let version, !version.isEmpty {
            items.append(URLQueryItem(name: "v", value: version))
        }
        items.append(URLQueryItem(name: "os", value: os))
        if let email, !email.isEmpty {
            items.append(URLQueryItem(name: "email", value: email))
        }
        components?.queryItems = items
        // URLComponents leaves "+" literal, but web consumers decode "+" as a
        // space (x-www-form-urlencoded), which would corrupt plus-addressed
        // emails. Encode it explicitly so the value survives intact.
        let encodedQuery = components?.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = encodedQuery
        return components?.url
    }

    /// Convenience for the running app: the feedback URL with the current
    /// version, OS, and opt-in email (if any) attached. Reads app state, so
    /// `@MainActor`; the pure `build(...)` above stays testable on its own.
    @MainActor
    static func current() -> URL? {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osString = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        let stored = SecretsStore.shared.string(for: .userEmail)
        return build(version: version, os: osString, email: stored.isEmpty ? nil : stored)
    }
}
