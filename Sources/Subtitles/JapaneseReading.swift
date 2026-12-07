import Foundation

/// Hiragana reading of recognised Japanese, for the translator: a misheard word arrives in the wrong kanji (くち → 靴),
/// and the reading shows the sound it was written from. Uses the system tokenizer (offline, no model).
enum JapaneseReading {
    static func hiragana(_ text: String) -> String? {
        #if canImport(Darwin)
        let string = text as CFString
        let range = CFRange(location: 0, length: CFStringGetLength(string))
        guard let tokenizer = CFStringTokenizerCreate(nil, string, range, kCFStringTokenizerUnitWordBoundary, Locale(identifier: "ja") as CFLocale) else { return nil }
        var parts: [String] = []
        var type = CFStringTokenizerAdvanceToNextToken(tokenizer)
        while !type.isEmpty {
            let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let token = (text as NSString).substring(with: NSRange(location: tokenRange.location, length: tokenRange.length))
            if let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String {
                let kana = NSMutableString(string: latin)
                CFStringTransform(kana as CFMutableString, nil, kCFStringTransformLatinHiragana, false)
                parts.append(kana as String)
            } else {
                parts.append(token)
            }
            type = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }
        let reading = parts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return reading.isEmpty ? nil : reading
        #else
        return nil
        #endif
    }
}
