import Foundation

enum OlmaEvent {
    case recordingStarted
    case transcriptionStarted
    case transcriptionCompleted(text: String, duration: TimeInterval)
    case transcriptionFailed
    case transcriptionCancelled
}

/// Synchronous, MainActor-bound pub/sub. Decouples downstream observers
/// (future metering, analytics, history hooks) from the recording hot path.
/// Handlers run inline on the emitter's call site, so they must be cheap and
/// non-blocking — push expensive work into Tasks themselves.
@MainActor
final class EventBus {
    private struct Subscription {
        let id: UUID
        let handler: (OlmaEvent) -> Void
    }

    private var subscriptions: [Subscription] = []

    @discardableResult
    func subscribe(_ handler: @escaping (OlmaEvent) -> Void) -> UUID {
        let id = UUID()
        subscriptions.append(Subscription(id: id, handler: handler))
        return id
    }

    func unsubscribe(_ id: UUID) {
        subscriptions.removeAll { $0.id == id }
    }

    func emit(_ event: OlmaEvent) {
        for subscription in subscriptions {
            subscription.handler(event)
        }
    }
}
