import Foundation
import os
import MDCore

// Where EventLog lines go, and the watchdog that reports a blocked main thread.

public enum Diagnostics {

    private static let logger = Logger(subsystem: "app.mdwatch.MDWatch", category: "events")
    private static let lock = NSLock()

    /// Routes `EventLog` to stderr (prefixed, one line each) and the unified log.
    public static func install() {
        EventLog.sink = { line in
            logger.info("\(line, privacy: .public)")
            lock.lock(); defer { lock.unlock() }
            FileHandle.standardError.write(Data(("@mdw " + line + "\n").utf8))
        }
    }
}

/// Reports every time the main thread fails to answer within `threshold`.
///
/// A background timer asks the main queue to stamp the time; the delay between asking
/// and the stamp is how long the main thread was busy. It is the measurement behind
/// "the window never blocks".
public final class MainThreadWatchdog {

    private let queue = DispatchQueue(label: "app.mdwatch.watchdog", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private let threshold: TimeInterval
    private var waitingSince: Date?
    public private(set) var longestStallMs = 0

    public init(threshold: TimeInterval = 0.1) { self.threshold = threshold }

    public func start() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(50))
        t.setEventHandler { [weak self] in
            guard let self, self.waitingSince == nil else { return }
            let asked = Date()
            self.waitingSince = asked
            DispatchQueue.main.async {
                let stall = Date().timeIntervalSince(asked)
                self.queue.async {
                    self.waitingSince = nil
                    guard stall > self.threshold else { return }
                    let ms = Int(stall * 1000)
                    self.longestStallMs = max(self.longestStallMs, ms)
                    EventLog.emit("main.stall", ["ms": ms])
                }
            }
        }
        timer = t
        t.resume()
    }

    /// Longest stall seen so far, then reset — so a test can measure one window of time.
    public func takeLongestStallMs() -> Int {
        queue.sync { let v = longestStallMs; longestStallMs = 0; return v }
    }
}
