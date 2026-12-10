import Foundation

enum DayCommand {
    case briefing, reminder(String), timer(String)

    init?(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        let briefing = #"^(?:please\s+)?(?:what(?:['’]s| is) my day looking like(?: today)?|what(?:['’]s| is) on my agenda(?: today)?|(?:show(?: me)?\s+)?(?:my\s+)?(?:daily briefing|today['’]s agenda))[?!.]*$"#
        let reminder = #"^(?:please\s+)?(?:can you\s+)?remind me\b\s*"#
        let timer = #"^(?:please\s+)?(?:(?:set|start)\s+(?:me\s+)?(?:an?\s+)?[^\n]*\btimer\b|timer\s+(?:for|in)\b)"#
        if text.range(of: briefing, options: options) != nil {
            self = .briefing
        } else if let prefix = text.range(of: reminder, options: options) {
            self = .reminder(String(text[prefix.upperBound...]))
        } else if text.range(of: timer, options: options) != nil {
            self = .timer(text)
        } else {
            return nil
        }
    }

    func alert(now: Date = .now) -> (kind: DayAlertKind, title: String, date: Date)? {
        switch self {
        case .briefing:
            return nil
        case .timer(let text):
            guard let duration = Self.duration(in: text) else { return nil }
            let name = text[..<duration.range.lowerBound].replacingOccurrences(
                of: #"^(?:please\s+)?(?:set|start)\s+(?:me\s+)?(?:an?\s+)?"#,
                with: "", options: [.regularExpression, .caseInsensitive]
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            let after = text[duration.range.upperBound...].replacingOccurrences(
                of: #"\s+timer\b.*$"#, with: "", options: [.regularExpression, .caseInsensitive]
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            let title = after.isEmpty ? (name.lowercased().contains("timer") ? "" : name) : after
            return (.timer, title.isEmpty ? "Timer" : title, now.addingTimeInterval(duration.seconds))
        case .reminder(let text):
            let match: (date: Date, range: Range<String.Index>)?
            if let relative = text.range(of: #"\bin\s+"#, options: [.regularExpression, .caseInsensitive]),
               let duration = Self.duration(in: text, after: relative.upperBound),
               duration.range.lowerBound == relative.upperBound {
                match = (now.addingTimeInterval(duration.seconds), relative.lowerBound..<duration.range.upperBound)
            } else if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
                      let result = detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                      let date = result.date, let range = Range(result.range, in: text) {
                match = (date, range)
            } else {
                match = nil
            }
            guard let match, match.date > now else { return nil }
            let before = text[..<match.range.lowerBound].replacingOccurrences(
                of: #"\s+(?:on|at|by)\s*$"#, with: "", options: [.regularExpression, .caseInsensitive]
            )
            let after = text[match.range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            let title = "\(before.trimmingCharacters(in: .whitespacesAndNewlines)) \(after)"
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?")))
                .replacingOccurrences(of: #"^(?:to|about)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
            guard !title.isEmpty, !["to", "about"].contains(title.lowercased()) else { return nil }
            return (.reminder, title, match.date)
        }
    }

    private static let durationPattern = try! NSRegularExpression(
        pattern: #"(?<![-−+\d.])\b(\d+(?:\.\d+)?)\s*\p{Pd}?\s*(hours?|hrs?|minutes?|mins?|seconds?|secs?|h|m|s)\b"#,
        options: .caseInsensitive
    )

    private static func duration(in text: String, after start: String.Index? = nil)
        -> (seconds: TimeInterval, range: Range<String.Index>)? {
        let scan = (start ?? text.startIndex)..<text.endIndex
        let matches = durationPattern.matches(in: text, range: NSRange(scan, in: text))
        var seconds: TimeInterval = 0
        var range: Range<String.Index>?
        for match in matches {
            guard let full = Range(match.range, in: text),
                  let number = Range(match.range(at: 1), in: text),
                  let unit = Range(match.range(at: 2), in: text),
                  let value = Double(text[number]) else { break }
            if let range {
                let separator = text[range.upperBound..<full.lowerBound]
                guard separator.range(of: #"^[\s,]*(?:and\s+)?$"#, options: [.regularExpression, .caseInsensitive]) != nil else { break }
            }
            let multiplier: TimeInterval = switch text[unit].lowercased().first {
            case "h": 3600
            case "m": 60
            default: 1
            }
            seconds += value * multiplier
            range = (range?.lowerBound ?? full.lowerBound)..<full.upperBound
        }
        guard let range, seconds.isFinite, seconds > 0 else { return nil }
        return (seconds, range)
    }
}

enum DayAlertKind: String {
    case timer, reminder
}
