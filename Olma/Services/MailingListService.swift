import Foundation

/// Posts an opt-in email to Olma's mailing list (Loops, via the site's
/// `/api/waitlist` route). Used by onboarding's optional email step.
///
/// Best-effort and fire-and-forget: the user opted into product updates, not a
/// transaction, so a failure is logged but never surfaced or retried, and never
/// blocks onboarding. Routes through `SecureHTTPClient` per the security gate
/// (never the shared session in Services). Tags the contact `source: "App"` so it's
/// distinguishable from website waitlist signups.
enum MailingListService {
    /// The site's `/api/waitlist` route (Loops). The app posts
    /// `{ email, source: "App" }` so app-captured contacts are distinguishable
    /// from website waitlist signups.
    static let endpoint: URL = URL(string: "https://olma.app/api/waitlist")!

    private struct SubscribeBody: Encodable {
        let email: String
        let source: String
    }

    /// Subscribe `email` to the mailing list, tagged as an in-app capture.
    static func subscribe(email: String, http: SecureHTTPClient = .shared) async {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10
        do {
            request.httpBody = try JSONEncoder().encode(SubscribeBody(email: trimmed, source: "App"))
            // Accept the route's structured 4xx bodies too so a rejected email
            // doesn't read as a transport failure worth retrying.
            _ = try await http.data(for: request, acceptedStatuses: 200..<500, maxResponseBytes: 64_000)
        } catch {
            // No email in the log line — only the transport error.
            SecureLogger.error("Mailing-list subscribe failed", metadata: ["error": "\(error)"])
        }
    }
}
