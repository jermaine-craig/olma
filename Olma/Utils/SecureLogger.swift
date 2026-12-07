import Foundation
import OSLog

/// Thin wrapper over `OSLog` that keeps message strings public (so engineers
/// can grep `log show` for them) while marking metadata values private so
/// they're masked in any process that reads our logs out-of-band.
///
/// Previously every call rendered metadata into the public message itself —
/// Keychain status codes, network error descriptions, file paths with PII
/// all leaked plain-text into Console.app. Now metadata is interpolated as
/// `.private(mask: .hash)` so it's still useful in-process (DEBUG prints +
/// authorised Console viewing) but masked for everyone else.
enum SecureLogger {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.othershapes.olma",
        category: "Olma"
    )

    static func info(_ message: String, metadata: [String: String] = [:]) {
        let meta = formatMetadata(metadata)
        if meta.isEmpty {
            logger.info("\(message, privacy: .public)")
        } else {
            logger.info("\(message, privacy: .public) [\(meta, privacy: .private(mask: .hash))]")
        }
        #if DEBUG
        print(meta.isEmpty ? message : "\(message) [\(meta)]")
        #endif
    }

    static func error(_ message: String, metadata: [String: String] = [:]) {
        let meta = formatMetadata(metadata)
        if meta.isEmpty {
            logger.error("\(message, privacy: .public)")
        } else {
            logger.error("\(message, privacy: .public) [\(meta, privacy: .private(mask: .hash))]")
        }
        #if DEBUG
        print(meta.isEmpty ? message : "\(message) [\(meta)]")
        #endif
    }

    static func redacted(_ message: String) {
        logger.info("\(message, privacy: .public) [redacted]")
        #if DEBUG
        print("\(message) [redacted]")
        #endif
    }

    private static func formatMetadata(_ metadata: [String: String]) -> String {
        guard !metadata.isEmpty else { return "" }
        return metadata
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: " ")
    }
}
