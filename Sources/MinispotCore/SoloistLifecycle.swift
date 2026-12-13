import Foundation

public enum SupervisorEffect: Sendable, Equatable { case relaunch, none }

public struct SoloistSupervisor: Sendable, Equatable {
    static let expiredExitCode: Int32 = 10

    public private(set) var health: SoloistHealth = .running
    private var relaunchUsed = false
    private var stopping = false

    public init() {}

    public mutating func processExited(code: Int32) -> SupervisorEffect {
        if stopping { return .none }
        if code == Self.expiredExitCode {
            health = .expired
            return .none
        }
        return crashed()
    }

    /// A signal number is not an exit code: signal 10 (SIGBUS) is a crash, not an expired build.
    public mutating func processKilled(signal: Int32) -> SupervisorEffect {
        stopping ? .none : crashed()
    }

    public mutating func launchFailed() -> SupervisorEffect {
        crashed()
    }

    private mutating func crashed() -> SupervisorEffect {
        if relaunchUsed {
            health = .stopped
            return .none
        }
        relaunchUsed = true
        return .relaunch
    }

    public mutating func userRestart() -> SupervisorEffect {
        stopping = false
        relaunchUsed = false
        health = .running
        return .relaunch
    }

    public mutating func connected() {
        relaunchUsed = false
        health = .running
    }

    public mutating func stopRequested() {
        stopping = true
    }
}

public enum SoloistLog {
    public static func daysLeft(in line: String) -> Int? {
        guard let range = line.range(of: #"expires in (\d+) day"#, options: .regularExpression) else { return nil }
        return Int(line[range].split(separator: " ")[2])
    }
}

public struct SoloistBuild: Sendable, Equatable {
    public var version: String
    public var day: String

    public init?(versionOutput: String) {
        let words = versionOutput.split(separator: " ")
        guard words.count >= 2, words[0] == "soloist",
              let day = words.first(where: { $0.count == 10 && $0.hasPrefix("(") && $0.dropFirst().dropLast().allSatisfy(\.isNumber) })
        else { return nil }
        version = String(words[1])
        self.day = String(day.dropFirst().dropLast())
    }

    public func isOlder(thanServerCopyModifiedAt date: Date) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd"
        return formatter.string(from: date) > day
    }
}

public enum HTTPDate {
    public static func parse(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value)
    }
}

public enum UpdatePolicy {
    public static func canInstallNow(player: PlayerState) -> Bool {
        player.status != .playing && player.status != .buffering
    }
}

public enum ExpiryBadge {
    static let warningDays = 7

    /// With automatic updates on, the pill only shows once an update has failed; off, it is the way to update.
    public static func text(daysLeft: Int?, updateFailed: Bool, automaticUpdates: Bool = true) -> String? {
        guard updateFailed || !automaticUpdates, let daysLeft, daysLeft <= warningDays else { return nil }
        return "\(daysLeft) j"
    }

    public static func tooltip(daysLeft: Int) -> String {
        "Soloist expire dans \(daysLeft) jour\(daysLeft > 1 ? "s" : "")"
    }
}
