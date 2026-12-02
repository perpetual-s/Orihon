import Foundation

/// Seconds since boot, on a clock that keeps counting while the device sleeps and that the user
/// cannot set. The wall clock would let someone skip a wait by changing the date in Settings.
protocol UptimeClock: Sendable {
    func now() -> TimeInterval
}

struct SystemUptimeClock: UptimeClock {
    func now() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }
}

/// Slows passcode guessing. A short numeric passcode has few possible values, so after a run of
/// wrong passcodes every further try has to wait, longer each time.
///
/// The count lives in a plaintext file in the vault directory, so the limit holds only against
/// someone who cannot write to the app's container. That is true of App Store and TestFlight
/// builds on a phone that is not jailbroken. It is not true of a development-signed install:
/// anyone who can pair a Mac with the phone can overwrite the file there, or attach a debugger,
/// and no in-app limit survives that (docs/design.md, known gaps).
struct UnlockThrottle {
    struct Record: Codable, Equatable {
        /// Wrong passcodes in a row, including a try that is being checked right now.
        var failedAttempts: Int
        /// The clock's reading when the latest counted try began.
        var lastAttemptUptime: TimeInterval
    }

    /// Every count from nine up waits the same, so nothing is lost by stopping here, and a
    /// damaged file holding a huge count cannot overflow the next increment.
    static let countCeiling = 1_000

    private let url: URL
    private let clock: any UptimeClock

    init(vaultDirectory: URL, clock: any UptimeClock) {
        url = vaultDirectory.appendingPathComponent("throttle.json", isDirectory: false)
        self.clock = clock
    }

    /// How long every further try must wait after `failures` wrong passcodes in a row.
    static func delay(afterFailures failures: Int) -> TimeInterval {
        switch failures {
        case ..<5: 0
        case 5: 60
        case 6: 5 * 60
        case 7, 8: 15 * 60
        default: 60 * 60
        }
    }

    /// Whole seconds until the next try is allowed, rounded up; 0 when it is allowed now.
    func remainingSeconds() -> Int {
        guard let record = load() else { return 0 }
        let now = clock.now()
        // The clock restarts at boot. A reading below the recorded one proves a reboot, and then
        // only the time since boot is known to have passed. A reading above it is taken as the
        // same boot. So the wait is never shortened by more than the time that really went by;
        // after a reboot it can run up to twice as long, which errs on the safe side. Telling
        // boots apart by name would fix that, but would clear a running wait if the name ever
        // changed without the clock restarting.
        let waited = now >= record.lastAttemptUptime ? now - record.lastAttemptUptime : now
        return Int(max(0, Self.delay(afterFailures: record.failedAttempts) - waited).rounded(.up))
    }

    /// Counts a try before its passcode is checked, so killing the app during the slow check
    /// cannot dodge the count. Returns the record as it was, for ``restore(_:)``.
    /// Throws when the count cannot be saved; the passcode must then not be checked.
    func beginAttempt() throws -> Record? {
        let previous = load()
        try save(Record(
            failedAttempts: min(previous?.failedAttempts ?? 0, Self.countCeiling) + 1,
            lastAttemptUptime: clock.now()))
        return previous
    }

    /// Takes back a try that never tested the passcode (missing device secret, damaged keybag).
    func restore(_ previous: Record?) {
        guard let previous else { return reset() }
        try? save(previous)
    }

    /// Forgets all failures, after the right passcode or when a new passcode is set.
    func reset() {
        try? FileManager.default.removeItem(at: url)
    }

    /// Removes a temporary file left by a crash during a save.
    func removeLeftover() {
        try? FileManager.default.removeItem(at: pendingURL)
    }

    private var pendingURL: URL {
        url.appendingPathExtension("new")
    }

    /// A missing file is no failures. So is an unreadable one: damage must not lock the owner out
    /// for good, and whoever can damage the file could delete it anyway.
    private func load() -> Record? {
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(Record.self, from: data),
              record.failedAttempts > 0, record.lastAttemptUptime.isFinite
        else { return nil }
        return record
    }

    /// Replaces the file atomically, so a crash leaves the old count or the new one.
    private func save(_ record: Record) throws {
        removeLeftover()
        do {
            try FileSystem.write(JSONEncoder().encode(record), to: pendingURL, protected: true)
            try FileSystem.renameReplacing(pendingURL, to: url)
        } catch {
            removeLeftover()
            throw error
        }
        // Without this a forced restart could drop the newest count. The rename already
        // happened, so a failed flush is not a failed save.
        try? FileSystem.flushDirectory(url.deletingLastPathComponent())
    }
}
