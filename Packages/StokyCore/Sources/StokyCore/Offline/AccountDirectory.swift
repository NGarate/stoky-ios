import Foundation
import StokyAPI

/// Where one account's files live: a directory per server and user, so one
/// person's sign-in can never drain what another left on the device.
public enum AccountDirectory {
    public static func url(for server: ServerConfiguration, userId: String, in root: URL) -> URL {
        // Everything else is percent-encoded, capitals included: two names that
        // differ only in case are one file on some disks.
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        let name = "\(server.baseURL.absoluteString.lowercased()) \(userId)"
        return root.appendingPathComponent(name.addingPercentEncoding(withAllowedCharacters: safe)!, isDirectory: true)
    }

    /// Replaces the file whole, creating its directory if need be.
    static func write(_ data: Data, to file: URL) throws {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if canImport(Darwin)
        // Only a device can verify these two. The flag goes on the directory
        // because replacing a file drops the file's own.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var flagged = directory
        try flagged.setResourceValues(values)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }
}
