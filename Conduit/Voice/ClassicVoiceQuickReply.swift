import Foundation

struct ClassicVoiceQuickReply {
    let text: String
    let language: String

    /// Recognize only a complete, unqualified request. Another place, a
    /// correction, or an instruction after the question goes to Hermes.
    static func answer(to transcript: String, at date: Date = Date(),
                       timeZone: TimeZone = .autoupdatingCurrent) -> Self? {
        let phrase = VoiceSpokenCommands.canonicalized(transcript)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let format: (locale: String, template: String, prefix: String)
        switch phrase {
        case "现在几点", "现在几点了", "几点", "几点了":
            format = ("zh-Hans", "jm", "现在是")
        case "現在幾點", "現在幾點了", "幾點", "幾點了":
            format = ("zh-Hant", "jm", "現在是")
        case "今天几号", "今天是几号", "今天几月几号", "今天星期几", "今天是星期几", "今天日期":
            format = ("zh-Hans", "yMMMMEEEEd", "今天是")
        case "今天幾號", "今天是幾號", "今天幾月幾號", "今天星期幾", "今天是星期幾":
            format = ("zh-Hant", "yMMMMEEEEd", "今天是")
        case "what time is it", "what time is it now", "what's the time", "what is the time":
            format = ("en", "jm", "It's ")
        case "what's today's date", "what is today's date", "what day is it", "what day is it today":
            format = ("en", "yMMMMEEEEd", "Today is ")
        default:
            return nil
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: format.locale)
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate(format.template)
        let punctuation = format.locale == "en" ? "." : "。"
        return Self(text: format.prefix + formatter.string(from: date) + punctuation, language: format.locale)
    }
}
