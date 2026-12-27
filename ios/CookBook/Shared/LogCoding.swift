import Foundation

/// Reads and writes the log's dates, which carry fractions of a second.
enum LogCoding {
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Self.text(date))
        }
        return encoder
    }
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer(), text = try container.decode(String.self)
            guard let date = Self.date(text) else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a time: \(text)") }
            return date
        }
        return decoder
    }
    static func text(_ date: Date) -> String { date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
    /// The database writes up to six decimals and "+00:00", so both are taken apart by hand.
    static func date(_ text: String) -> Date? {
        let text = text.hasSuffix("+00:00") ? text.dropLast(6) + "Z" : Substring(text)
        guard let dot = text.firstIndex(of: ".") else { return try? Date(String(text), strategy: .iso8601) }
        let rest = text[text.index(after: dot)...], digits = rest.prefix(while: \.isNumber)
        guard let whole = try? Date(String(text[..<dot] + rest.dropFirst(digits.count)), strategy: .iso8601), let fraction = Double("0.\(digits)") else { return nil }
        return whole.addingTimeInterval(fraction)
    }
}
