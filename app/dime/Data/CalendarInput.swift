//
//  CalendarInput.swift
//  dime
//
//  A month's days and typed times, for the Mac's calendar and tested in dimeTests.
//

import Foundation

enum MonthGrid {
    /// Six weeks of days, starting on the calendar's first weekday, that cover the month `date` is in. Always 42, so
    /// the calendar is the same height in every month.
    static func days(covering date: Date, calendar: Calendar) -> [Date] {
        guard let month = calendar.dateInterval(of: .month, for: date)?.start else { return [] }
        let leading = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        return (0 ..< 42).compactMap { calendar.date(byAdding: .day, value: $0 - leading, to: month) }
    }

    /// `day` at the time of day `time` has.
    static func date(on day: Date, at time: Date, calendar: Calendar) -> Date {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: time)
        return calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: parts.second ?? 0, of: day) ?? day
    }
}

enum TimeInput {
    /// A time as someone types it: "1:31 PM", "1.31pm", "13:31", "0930", "9" or "9p", and the region's own AM and PM.
    /// Nil for anything else.
    static func parse(_ text: String, locale: Locale = .current) -> (hour: Int, minute: Int)? {
        let formatter = DateFormatter()
        formatter.locale = locale
        var digits = ""
        var letters = ""
        var separatorAt: Int?
        for character in text.lowercased(with: locale) {
            if let digit = character.wholeNumberValue, character.isNumber {
                digits += String(digit)
            } else if ":.,٫".contains(character), !digits.isEmpty, separatorAt == nil, letters.isEmpty || character == ":" {
                separatorAt = digits.count
            } else if character.isLetter {
                letters.append(character)
            } else if !character.isWhitespace, character != ".", character != "॰", character.unicodeScalars.contains(where: { $0.properties.generalCategory != .format }) {
                return nil
            }
        }
        func lettersOnly(_ symbol: String?) -> String { (symbol ?? "").lowercased(with: locale).filter(\.isLetter) }
        let isMorning = !letters.isEmpty && (["a", "am"].contains(letters) || letters == lettersOnly(formatter.amSymbol))
        let isAfternoon = !letters.isEmpty && (["p", "pm"].contains(letters) || letters == lettersOnly(formatter.pmSymbol))
        // Some regions name the part of the day instead, such as "रात 9:45", so those are the hours shown with the word typed.
        let namedHours = letters.isEmpty || isMorning || isAfternoon || letters == "h" ? [] : hours(shownWith: letters, formatter: formatter)
        // "h" as in the French "13 h 31" isn't AM or PM.
        guard letters.isEmpty || isMorning || isAfternoon || letters == "h" || !namedHours.isEmpty else { return nil }

        let split = separatorAt ?? (digits.count > 2 ? digits.count - 2 : digits.count)
        guard (1 ... 2).contains(split), digits.count - split <= 2,
              var hour = Int(digits.prefix(split)), let minute = split == digits.count ? 0 : Int(digits.dropFirst(split)),
              separatorAt == nil || digits.count - split == 2, (0 ... 59).contains(minute) else { return nil }
        if isMorning || isAfternoon {
            guard (1 ... 12).contains(hour) else { return nil }
            hour = hour % 12 + (isAfternoon ? 12 : 0)
        } else if !namedHours.isEmpty {
            guard (1 ... 12).contains(hour), let named = namedHours.first(where: { $0 % 12 == hour % 12 }) else { return nil }
            hour = named
        }
        return (0 ... 23).contains(hour) ? (hour, minute) : nil
    }

    /// The hours whose time, as the region shows it, has exactly these letters.
    private static func hours(shownWith letters: String, formatter: DateFormatter) -> [Int] {
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return (0 ..< 24).filter { hour in
            let shown = formatter.string(from: Date(timeIntervalSince1970: Double(hour) * 3600))
            return shown.lowercased(with: formatter.locale).filter(\.isLetter) == letters
        }
    }
}
