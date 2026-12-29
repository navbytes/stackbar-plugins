import StackbarKit
import Foundation

// MARK: - Understanding dates in what the user types

/// Turns "Call the dentist tomorrow at 2pm" into a title and a due date.
/// Each phrase it understands is taken out of the title; anything in double
/// quotes is left alone.
enum Phrase {
    struct Parsed: Equatable {
        var title: String
        var due: Date?
        var hasTime = false
        var repeats: Repeat?
        var important = false
    }

    static let weekdayNames = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    static let fullWeekday = "(sunday|monday|tuesday|wednesday|thursday|friday|saturday)"
    static let shortWeekday = "(sun|mon|tues?|wed|thu(?:rs?)?|fri|sat)"
    static let month = "(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"
    static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    static let lead = #"(?:\b(?:on|by|due|for)\s+)?"#
    static let numbers = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30, "forty-five": 45]

    static func parse(_ input: String, now: Date, calendar: Calendar) -> Parsed {
        var result = Parsed(title: "")
        // Quoted words are kept as written: swap them out while parsing.
        var kept: [String] = []
        var text = ""
        let pieces = input.components(separatedBy: "\"")
        for (index, piece) in pieces.enumerated() {
            if index % 2 == 1 && index < pieces.count - 1 {
                text += " \u{E000}" + String(repeating: "q", count: kept.count + 1) + "\u{E001} "
                kept.append(piece)
            } else {
                text += piece
            }
        }
        text = " " + text + " "

        /// The first match of `pattern` in the text whose groups pass `accept`:
        /// the groups ("" for a group that did not take part), and where it is.
        func find(_ pattern: String, accept: ([String]) -> Bool = { _ in true }) -> (groups: [String], range: NSRange)? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
            let string = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: string.length)) {
                let groups = (0..<match.numberOfRanges).map { index -> String in
                    let range = match.range(at: index)
                    return range.location == NSNotFound ? "" : string.substring(with: range).lowercased()
                }
                if accept(groups) { return (groups, match.range) }
            }
            return nil
        }

        func remove(_ range: NSRange) {
            text = (text as NSString).replacingCharacters(in: range, with: " ")
        }

        /// Takes the first match of `pattern` out of the text and returns
        /// its groups ("" for a group that did not take part).
        func take(_ pattern: String) -> [String]? {
            guard let found = find(pattern) else { return nil }
            remove(found.range)
            return found.groups
        }

        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }
        func weekdayIndex(_ name: String) -> Int {
            (weekdayNames.firstIndex { $0.hasPrefix(String(name.prefix(3))) } ?? 0) + 1
        }
        /// The next `weekday` (1 is Sunday) after today, or from today on.
        func upcoming(_ weekday: Int, includingToday: Bool) -> Date {
            let current = calendar.component(.weekday, from: today)
            var offset = (weekday - current + 7) % 7
            if offset == 0 && !includingToday { offset = 7 }
            return day(offset)
        }
        func count(_ word: String) -> Int? { Int(word) ?? numbers[word] }

        var date: Date?
        var exact: Date?
        var hour: Int?
        var minute = 0
        /// "morning", "afternoon", "evening" or "night", when the text names one.
        var partOfDay: String?
        /// The hour came with am or pm.
        var amPm = false
        /// The hour came bare, like "at 8".
        var bareHour = false

        if take(#"(?:^|\s)!{1,3}(?=\s|$)"#) != nil { result.important = true }

        // Repeats.
        if let groups = take(#"\bevery\s+(day|night|morning|evening|weekday|week|month|year|\#(fullWeekday)|\#(shortWeekday))\b"#) {
            switch groups[1] {
            case "day": result.repeats = .daily
            case "night": result.repeats = .daily; hour = 21; partOfDay = "night"
            case "morning": result.repeats = .daily; hour = 9; partOfDay = "morning"
            case "evening": result.repeats = .daily; hour = 18; partOfDay = "evening"
            case "weekday": result.repeats = .weekdays
            case "week": result.repeats = .weekly
            case "month": result.repeats = .monthly
            case "year": result.repeats = .yearly
            default:
                result.repeats = .weekly
                date = upcoming(weekdayIndex(groups[1]), includingToday: true)
            }
        } else if let groups = take(#"\b(daily|weekly|monthly|yearly|annually)\b"#) {
            result.repeats = ["daily": .daily, "weekly": .weekly, "monthly": .monthly][groups[1]] ?? .yearly
        }

        // In a while.
        if take(#"\bin\s+half\s+an?\s+hour\b"#) != nil {
            exact = now.addingTimeInterval(1800)
        } else if let groups = take(#"\bin\s+(\d+|an?|one|two|three|four|five|six|seven|eight|nine|ten|fifteen|twenty|thirty|forty-five)\s*(minutes?|mins?|hours?|hrs?|h|days?|weeks?|months?)\b"#),
                  let amount = count(groups[1]) {
            switch groups[2].prefix(1) {
            case "m" where groups[2].hasPrefix("mi"): exact = now.addingTimeInterval(Double(amount) * 60)
            case "h": exact = now.addingTimeInterval(Double(amount) * 3600)
            case "d": date = day(amount)
            case "w": date = day(amount * 7)
            default: date = calendar.date(byAdding: .month, value: amount, to: today)
            }
        }

        // Calendar dates.
        if date == nil, let groups = take(#"\b(\d{4})-(\d{1,2})-(\d{1,2})\b"#) {
            date = calendar.date(from: DateComponents(year: Int(groups[1]), month: Int(groups[2]), day: Int(groups[3])))
        }
        func monthDay(_ monthName: String, _ dayText: String, _ yearText: String) -> Date? {
            guard let monthNumber = months.firstIndex(of: String(monthName.prefix(3))).map({ $0 + 1 }), let dayNumber = Int(dayText), (1...31).contains(dayNumber) else { return nil }
            if let year = Int(yearText) { return calendar.date(from: DateComponents(year: year, month: monthNumber, day: dayNumber)) }
            let year = calendar.component(.year, from: today)
            guard let candidate = calendar.date(from: DateComponents(year: year, month: monthNumber, day: dayNumber)) else { return nil }
            return candidate < today ? calendar.date(byAdding: .year, value: 1, to: candidate) : candidate
        }
        // "14/11" is 14 November, and so is "11/14" where the day comes second.
        // "1/2 the book" stays text unless the numbers are led by on, by or due, or have a year.
        // "24/7" means always, and "#12/13" is a reference, so neither is a date.
        func numericDate(_ groups: [String]) -> Date? {
            guard let a = Int(groups[2]), let b = Int(groups[3]) else { return nil }
            guard a > 12 || b > 12 || !groups[1].isEmpty || !groups[4].isEmpty, !(a == 24 && b == 7) else { return nil }
            let localeDayFirst = (DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: .current) ?? "M/d").first(where: { $0 == "d" || $0 == "M" }) == "d"
            let dayFirst = a > 12 || (b <= 12 && localeDayFirst)
            let (month, day) = dayFirst ? (b, a) : (a, b)
            guard (1...12).contains(month), (1...31).contains(day) else { return nil }
            let year = Int(groups[4]).map { $0 < 100 ? 2000 + $0 : $0 }
            // Checked against the calendar, so a day the month lacks ("31/4") is not rolled into May.
            guard let date = monthDay(months[month - 1], String(day), year.map { String($0) } ?? ""),
                  calendar.component(.month, from: date) == month, calendar.component(.day, from: date) == day else { return nil }
            return date
        }
        let numeric = #"(\b(?:on|by|due)\s+)?(?<![#\w])(\d{1,2})/(\d{1,2})(?:/(\d{2}|\d{4}))?\b"#
        if date == nil, let found = find(numeric, accept: { numericDate($0) != nil }) {
            remove(found.range)
            date = numericDate(found.groups)
        }
        if date == nil, let groups = take(lead + #"\b"# + month + #"\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b(?:,?\s+(\d{4})\b)?"#) {
            date = monthDay(groups[1], groups[2], groups[3])
        }
        if date == nil, let groups = take(lead + #"\b(?:the\s+)?(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?"# + month + #"\b(?:,?\s+(\d{4})\b)?"#) {
            date = monthDay(groups[2], groups[1], groups[3])
        }
        if date == nil, let groups = take(lead + #"(?:\bthe\s+|\bon\s+)(\d{1,2})(?:st|nd|rd|th)\b"#), let dayNumber = Int(groups[1]), (1...31).contains(dayNumber) {
            var parts = calendar.dateComponents([.year, .month], from: today)
            parts.day = dayNumber
            if let candidate = calendar.date(from: parts) {
                date = candidate < today ? calendar.date(byAdding: .month, value: 1, to: candidate) : candidate
            }
        }

        // Day words. A part of the day said after one ("tomorrow evening") sets the hour.
        if date == nil {
            if let groups = take(lead + #"\b(?:the\s+)?day\s+after\s+tomorrow(?:\s+(morning|afternoon|evening|night))?\b"#) {
                date = day(2)
                if !groups[1].isEmpty { partOfDay = groups[1] }
            } else if let groups = take(lead + #"\b(?:tomorrow|tmrw|tmr|tmw)(?:\s+(morning|afternoon|evening|night))?\b"#) {
                date = day(1)
                if !groups[1].isEmpty { partOfDay = groups[1] }
            } else if let groups = take(lead + #"\btoday(?:\s+(morning|afternoon|evening|night))?\b"#) {
                date = today
                if !groups[1].isEmpty { partOfDay = groups[1] }
            } else if let groups = take(#"\btonight(?:\s+(morning|afternoon|evening|night))?\b"#) {
                date = today
                partOfDay = groups[1].isEmpty ? "night" : groups[1]
            } else if let groups = take(lead + #"\b(this\s+|next\s+)?weekend\b"#) {
                let saturday = upcoming(7, includingToday: true)
                let weekday = calendar.component(.weekday, from: today)
                date = groups[1].hasPrefix("next") && weekday != 1 ? calendar.date(byAdding: .day, value: 7, to: saturday) : (weekday == 1 ? today : saturday)
            } else if take(lead + #"\bnext\s+week\b"#) != nil {
                date = upcoming(2, includingToday: false)
            } else if take(lead + #"\bnext\s+month\b"#) != nil {
                var parts = calendar.dateComponents([.year, .month], from: today)
                parts.day = 1
                date = calendar.date(from: parts).flatMap { calendar.date(byAdding: .month, value: 1, to: $0) }
            } else if let groups = take(lead + #"\b(this\s+|next\s+)?"# + fullWeekday + #"(?:\s+(morning|afternoon|evening|night))?\b"#) ?? take(lead + #"\b(this\s+|next\s+|on\s+)"# + shortWeekday + #"(?:\s+(morning|afternoon|evening|night))?\b"#) {
                let weekday = weekdayIndex(groups[2])
                if !groups[3].isEmpty { partOfDay = groups[3] }
                if groups[1].hasPrefix("next") {
                    // In the week after this one (weeks start on Monday).
                    let monday = upcoming(2, includingToday: false)
                    let offset = (weekday - 2 + 7) % 7
                    date = calendar.date(byAdding: .day, value: offset, to: monday)
                } else {
                    date = upcoming(weekday, includingToday: groups[1].hasPrefix("this"))
                }
            }
        }

        // A part of the day comes out of the title only where it is used as one: after this,
        // in the, tomorrow, tonight or a weekday, or as the last word. "Evening class at 6"
        // keeps its title. The day words above take their own part of the day.
        if partOfDay == nil, let groups = take(#"\b(?:this|in\s+the|tomorrow|tonight|monday|tuesday|wednesday|thursday|friday|saturday|sunday|mon|tues?|wed|thu(?:rs?)?|fri|sat|sun)\s+(morning|afternoon|evening)\b|\b(morning|afternoon|evening)\s*$"#) {
            partOfDay = groups[1].isEmpty ? groups[2] : groups[1]
        }

        // Times of day.
        if exact == nil {
            if let groups = take(#"(?:(?:\bat|\bby|@)\s*)?\b(\d{1,2})(?:[:.](\d{2}))?\s*([ap])\.?m\.?(?=\W|$)"#), let value = Int(groups[1]), (1...12).contains(value) {
                hour = value % 12 + (groups[3] == "p" ? 12 : 0)
                minute = Int(groups[2]) ?? 0
                amPm = true
            } else if let groups = take(#"(?:(?:\bat|\bby|@)\s*)?\b([01]?\d|2[0-3]):([0-5]\d)\b"#) {
                // "3:30" is half past three in the afternoon; "03:30" is not.
                let value = Int(groups[1]) ?? 0
                hour = groups[1].count == 1 && (1...6).contains(value) ? value + 12 : value
                minute = Int(groups[2]) ?? 0
            } else if let groups = take(#"(?:\bat|@)\s*(\d{1,2})\b(?![:.]?\d|\s*(?:%|st|nd|rd|th|minutes?|mins?|hours?|days?|kg|lbs?|km|mi(?:les?)?|pages?|people|percent|points?|x\b))"#)
                        // "by 5" is a time only at the end of a task, and not after a verb that makes it an operator.
                        ?? take(#"(?<!divide )(?<!divided )(?<!multiply )(?<!multiplied )(?<!split )(?<!group )(?<!sort )(?<!scale )\bby\s*(\d{1,2})\b(?=\s*$)"#),
                      let value = Int(groups[1]), (0...23).contains(value) {
                hour = (1...6).contains(value) ? value + 12 : value
                bareHour = true
            } else if let groups = take(#"(?:\bat\s+)?\b(noon|midday)\b"#), !groups.isEmpty {
                hour = 12
            } else if take(#"(?:\b(?:at|by)\s+)?\bmidnight\b"#) != nil {
                hour = 23
                minute = 59
            }
        }

        // An hour with no am or pm takes the part of the day: "at 7 this evening" is 7 pm.
        // A part of the day with no hour takes its usual hour. Said with am or pm, the hour is kept.
        if let partOfDay {
            if let h = hour {
                if partOfDay != "morning", h < 12, !amPm { hour = h + 12 }
                // "tonight at 12" is midnight, the end of the evening, so it is the next one.
                else if h == 12, !amPm, partOfDay == "night" || partOfDay == "evening" { hour = 0 }
            } else {
                hour = ["morning": 9, "afternoon": 14, "evening": 18, "night": 20][partOfDay]
            }
        }

        if let exact {
            result.due = exact
            result.hasTime = true
        } else if let hour {
            var base = date ?? today
            var due = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
            // "tonight at 1am" is after midnight, so once that 1 am has passed it is tomorrow's.
            let afterMidnight = (partOfDay == "night" || partOfDay == "evening") && hour < 6
            if (date == nil || afterMidnight) && due <= now {
                // A bare "at 8" that has already passed today means 8 pm, if that is still to come.
                if bareHour, partOfDay == nil, result.repeats == nil, (7...11).contains(hour),
                   let evening = calendar.date(bySettingHour: hour + 12, minute: minute, second: 0, of: today), evening > now {
                    due = evening
                } else {
                    // A time already gone today means the next one.
                    base = result.repeats == .weekdays ? nextWeekday(after: today, calendar: calendar) : day(1)
                    due = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
                }
            }
            result.due = due
            result.hasTime = true
        } else if let date {
            result.due = date
        } else if let repeats = result.repeats {
            result.due = repeats == .weekdays && calendar.isDateInWeekend(today) ? nextWeekday(after: today, calendar: calendar) : today
        }
        if result.repeats == .weekdays, let due = result.due, calendar.isDateInWeekend(due) {
            result.due = nextWeekday(after: due, calendar: calendar)
        }

        // What is left is the title.
        var title = text
        for (index, piece) in kept.enumerated() {
            title = title.replacingOccurrences(of: "\u{E000}" + String(repeating: "q", count: index + 1) + "\u{E001}", with: piece)
        }
        var words = title.split(whereSeparator: \.isWhitespace).map(String.init)
        let dangling: Set<String> = ["at", "on", "by", "due", "in", "every", "this", "next", "the", "-", "–", "—", ",", "@"]
        while let last = words.last, dangling.contains(last.lowercased()) { words.removeLast() }
        while let first = words.first, ["-", "–", "—", ",", ":"].contains(first) { words.removeFirst() }
        result.title = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–—"))
        return result
    }

    static func nextWeekday(after date: Date, calendar: Calendar) -> Date {
        var day = calendar.date(byAdding: .day, value: 1, to: date) ?? date
        while calendar.isDateInWeekend(day) { day = calendar.date(byAdding: .day, value: 1, to: day) ?? day }
        return day
    }

    /// The next time a repeating task is due once it is done: past both its
    /// current date and now.
    static func next(after due: Date, repeats: Repeat, hasTime: Bool, now: Date, calendar: Calendar) -> Date {
        var date = due
        let floor = hasTime ? now : calendar.startOfDay(for: now)
        repeat {
            switch repeats {
            case .daily: date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
            case .weekdays: date = nextWeekday(after: date, calendar: calendar)
            case .weekly: date = calendar.date(byAdding: .day, value: 7, to: date) ?? date
            case .monthly: date = calendar.date(byAdding: .month, value: 1, to: date) ?? date
            case .yearly: date = calendar.date(byAdding: .year, value: 1, to: date) ?? date
            }
        } while date <= floor
        return date
    }
}

