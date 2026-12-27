import Foundation
import StokyCore

/// The app's strings, by key and with named arguments, as the web asks for
/// them. The catalogues hold the web's ICU text as written; `MessageFormat`
/// reads it.
nonisolated enum Messages {
    typealias Arguments = MessageFormat.Arguments

    /// A string of the web's, by its key in `messages/es.json`:
    /// `Messages.text("receipts.itemCount", ["count": 3])`.
    static func text(_ key: String, _ arguments: Arguments = [:]) -> String {
        MessageFormat.format(Bundle.main.localizedString(forKey: key, value: nil, table: nil), arguments)
    }

    /// A string the web does not have, from `AppOnly.xcstrings`.
    static func app(_ key: String, _ arguments: Arguments = [:]) -> String {
        MessageFormat.format(Bundle.main.localizedString(forKey: key, value: nil, table: "AppOnly"), arguments)
    }
}
