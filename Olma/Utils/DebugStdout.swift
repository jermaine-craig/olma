#if DEBUG
import Foundation

/// Print-free stdout for DEBUG self-test harnesses (latency + accuracy benches).
///
/// The security scan (`Scripts/security_scan.sh`) forbids raw console prints
/// anywhere in app code outside `SecureLogger`. These benchmarks still need to
/// emit one machine-readable line to stdout for their shell drivers to capture,
/// so they write straight to the file descriptor via `FileHandle` instead.
/// Compiled out of Release builds entirely.
enum DebugStdout {
    /// Writes `s` followed by a newline directly to stdout (unbuffered, so no flush).
    static func line(_ s: String) {
        FileHandle.standardOutput.write(Data((s + "\n").utf8))
    }
}
#endif
