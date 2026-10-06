import Foundation

/// The one date format on the wire.
///
/// Prisma hands tRPC `Date` objects and superjson serialises them with
/// `toISOString()`: always UTC, always three fractional digits. Our encoder
/// writes the same shape so the server's canonical request hash for a
/// replayed mutation (`stoky/src/server/trpc/replay.ts`) sees the same bytes
/// whether the op was composed on the web or here. The decoder is lenient
/// about the fraction because nothing guarantees a future server keeps it.
public enum ISO8601 {
    nonisolated(unsafe) private static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }()

    nonisolated(unsafe) private static let withoutFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }()

    public static func string(_ date: Date) -> String {
        withFraction.string(from: date)
    }

    public static func date(_ string: String) -> Date? {
        withFraction.date(from: string) ?? withoutFraction.date(from: string)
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
