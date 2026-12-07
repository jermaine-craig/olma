import Foundation
import os

enum PerformanceMetrics {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.othershapes.olma"
    private static let log = OSLog(subsystem: subsystem, category: "performance")

    @discardableResult
    static func begin(_ name: StaticString) -> OSSignpostID {
        let id = OSSignpostID(log: log)
        os_signpost(.begin, log: log, name: name, signpostID: id)
        return id
    }

    static func end(_ name: StaticString, _ id: OSSignpostID) {
        os_signpost(.end, log: log, name: name, signpostID: id)
    }

    static func event(_ name: StaticString) {
        os_signpost(.event, log: log, name: name)
    }

    static func measure<T>(_ name: StaticString, operation: () throws -> T) rethrows -> T {
        let id = begin(name)
        defer { end(name, id) }
        return try operation()
    }

    static func measure<T>(_ name: StaticString, operation: () async throws -> T) async rethrows -> T {
        let id = begin(name)
        defer { end(name, id) }
        return try await operation()
    }
}
