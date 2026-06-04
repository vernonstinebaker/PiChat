import Foundation
import os.log

/// Lightweight test logger backed by os_log.
/// Replaces print() in integration tests for structured, filterable output.
enum TestLog {
    private static let subsystem = "plus.agility.PiChat"
    private static let log = Logger(subsystem: subsystem, category: "Tests")

    static func info(_ message: String) {
        log.info("\(message, privacy: .public)")
    }

    static func debug(_ message: String) {
        log.debug("\(message, privacy: .public)")
    }

    static func error(_ message: String) {
        log.error("\(message, privacy: .public)")
    }
}
