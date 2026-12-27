import Foundation

/// The one date format on the wire.
///
/// superjson serialises a `Date` with `toISOString()`: always UTC, always
/// three fractional digits. The encoder writes the same shape. The decoder is
/// lenient about the fraction because nothing guarantees a future server
/// keeps it.
public enum ISO8601 {
    private static let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let withoutFraction = Date.ISO8601FormatStyle()

    public static func string(_ date: Date) -> String {
        // The style cuts at the millisecond and most of them sit a hair under
        // themselves in a `Double`; half of one more turns the cut into rounding.
        (date + 0.0005).formatted(withFraction)
    }

    public static func date(_ string: String) -> Date? {
        (try? withFraction.parse(string)) ?? (try? withoutFraction.parse(string))
    }

    /// A `JSONDecoder` set up for Stoky responses.
    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = ISO8601.date(raw) else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "Not an ISO-8601 date: \(raw)")
            }
            return date
        }
        return decoder
    }

    /// A `JSONEncoder` set up for Stoky inputs.
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(ISO8601.string(date))
        }
        return encoder
    }
}
