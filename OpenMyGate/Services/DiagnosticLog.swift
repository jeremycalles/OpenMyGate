import Foundation
import os

/// Keeps a small text log of arrival events in the app's Documents folder, so what
/// happened during a drive can be read afterwards (the unified log drops info lines).
/// Read it from a Mac with:
/// `xcrun devicectl device copy from --device <id> --domain-type appDataContainer
///  --domain-identifier com.jeremycalles.openmygate --source Documents/diagnostics.log --destination .`
enum DiagnosticLog {
    private static let logger = Logger(subsystem: "OpenMyGate", category: "arrival")
    private static let queue = DispatchQueue(label: "OpenMyGate.diagnostics")
    private static let maxBytes = 256 * 1024

    static let url: URL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appending(path: "diagnostics.log")

    static func write(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        let timestamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
        let line = "\(timestamp) \(message)\n"
        queue.async {
            let data = Data(line.utf8)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                let size = (try? handle.seekToEnd()) ?? 0
                if size > maxBytes {
                    // Keep the newer half.
                    try? handle.close()
                    if let old = try? Data(contentsOf: url) {
                        try? (old.suffix(maxBytes / 2) + data).write(to: url, options: .atomic)
                    }
                    return
                }
                try? handle.write(contentsOf: data)
            } else {
                // Readable after first unlock, so background launches with the phone locked can write.
                try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
    }
}
