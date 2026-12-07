#if DEBUG
import Foundation

struct DevConfig {
    static let shared = DevConfig()

    let forceShowOnboarding: Bool?

    /// DEBUG-only: loop the recording pill through its states (recording →
    /// transcribing → formatting) with sound cues so the transition styling can
    /// be tuned without recording. See `PillStateSimulator`. `nil`/false = off.
    let simulatePillStates: Bool?

    private init() {
        let filePath = (
            URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent() // Utils
                .deletingLastPathComponent() // Olma
                .deletingLastPathComponent() // project root
                .appendingPathComponent("dev_config.json")
        ).path

        guard FileManager.default.fileExists(atPath: filePath),
              let data = FileManager.default.contents(atPath: filePath),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            forceShowOnboarding = nil
            simulatePillStates = nil
            return
        }

        forceShowOnboarding = json["forceShowOnboarding"] as? Bool
        simulatePillStates = json["simulatePillStates"] as? Bool
    }
}
#endif
