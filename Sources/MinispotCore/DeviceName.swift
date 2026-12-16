import Foundation

/// The name minispot gives Soloist, which Spotify shows in its list of devices.
public enum DeviceName {
    static let maxLength = 30
    /// What stays of the end of a Mac name cut in the middle: macOS tells two Macs apart with a « (2) » there.
    /// The start keeps the other 11 characters, enough to tell a « MacBook Pro » from a « MacBook Air ».
    static let keptEnd = 7

    public static func text(macName: String?) -> String {
        let mac = (macName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mac.isEmpty else { return "minispot" }
        let prefix = "minispot · "
        let room = maxLength - prefix.count
        guard mac.count > room else { return prefix + mac }
        return prefix + mac.prefix(room - keptEnd - 1) + "…" + mac.suffix(keptEnd)
    }
}
