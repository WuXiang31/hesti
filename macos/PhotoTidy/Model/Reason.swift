import Foundation

/// Reasons are stored in English (they're also matched in code); this shows them in the
/// person's language.
enum Reason {
    static func localized(_ reason: String) -> String {
        switch reason {
        case "Nearly black": return String(localized: "Nearly black")
        case "Blurry": return String(localized: "Blurry")
        case "Looks accidental": return String(localized: "Looks accidental")
        default: break
        }
        let numbers = reason.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        if reason.hasPrefix("Similar shot"), numbers.count == 2 {
            return String(localized: "Similar shot \(numbers[0]) of \(numbers[1])")
        }
        if reason.hasPrefix("Like photos you deleted"), let n = numbers.first {
            return String(localized: "Like photos you deleted · \(n)%")
        }
        return reason
    }
}
