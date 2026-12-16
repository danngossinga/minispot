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

    /// The date of the copy minispot installed settles it when known. The build's day is only a guess: a build uploaded
    /// after midnight would look newer than itself for ever, and a second build on the same day would go unseen.
    public func isOlder(thanServerCopyModifiedAt date: Date, installedCopyModifiedAt installed: Date? = nil) -> Bool {
        if let installed { return date > installed }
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

    /// The pill only shows once an update has failed: until then minispot takes care of it.
    public static func text(daysLeft: Int?, updateFailed: Bool) -> String? {
        guard updateFailed, let daysLeft, daysLeft <= warningDays else { return nil }
        return "\(daysLeft) j"
    }

    public static func tooltip(daysLeft: Int) -> String {
        "Soloist expire dans \(daysLeft) jour\(daysLeft > 1 ? "s" : "")"
    }
}

public enum StartingVolume {
    /// Soloist does not start at all with a volume outside 0 to 100.
    public static func percent(remembered: Int?) -> Int {
        guard let remembered, (0...100).contains(remembered) else { return 80 }
        return remembered
    }
}
