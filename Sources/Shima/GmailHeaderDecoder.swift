import Foundation
import CoreFoundation

/// RFC 2047 encoded words occur in message subjects and display names. Unknown encodings stay readable as received.
enum GmailHeaderDecoder {
    static func decode(_ input: String) -> String {
        let pattern = #"=\?([^?\s]+)\?([bBqQ])\?([^?]*)\?="#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let source = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: source.length))
        var output = "", end = 0, previousDecoded = false
        for match in matches {
            let gap = source.substring(with: NSRange(location: end, length: match.range.location - end))
            let charset = source.substring(with: match.range(at: 1))
            let mode = source.substring(with: match.range(at: 2)).lowercased()
            let text = source.substring(with: match.range(at: 3))
            let data = mode == "b" ? Data(base64Encoded: text) : quotedPrintable(text)
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            let decoded: String?
            if cfEncoding != kCFStringEncodingInvalidId, let data {
                decoded = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding)))
            } else { decoded = nil }
            if !(previousDecoded && decoded != nil && gap.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) { output += gap }
            output += decoded ?? source.substring(with: match.range)
            previousDecoded = decoded != nil
            end = match.range.location + match.range.length
        }
        output += source.substring(from: end)
        return output.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
    }
    private static func quotedPrintable(_ text: String) -> Data? {
        let bytes = Array(text.utf8)
        var result: [UInt8] = [], i = 0
        while i < bytes.count {
            if bytes[i] == 61 {
                guard i + 2 < bytes.count, let hex = String(bytes: bytes[(i + 1)...(i + 2)], encoding: .ascii), let value = UInt8(hex, radix: 16) else { return nil }
                result.append(value); i += 3
            } else {
                result.append(bytes[i] == 95 ? 32 : bytes[i]); i += 1
            }
        }
        return Data(result)
    }
}
