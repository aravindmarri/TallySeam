import Foundation

// Momentum Phase 16: what travels between TallySeam on iPhone and TallySeam on Apple Watch. Compiled into the app,
// the watch app and the extensions, so it depends on Foundation only.
//
// - iPhone → Watch: the same privacy-filtered `TallyGlance` the widgets get (app lock on means nothing but that fact;
//   amounts only after the user turns them on), or an instruction to forget it (Delete All Data, or Apple Watch
//   turned off in TallySeam).
// - Watch → iPhone: a `WatchCapture`, a quick note of a payment. It never becomes a transaction on its own: the
//   iPhone saves it as an unfinished draft in the Financial Inbox, only while TallySeam is open and unlocked, and the
//   user finishes it there.
//
// WatchConnectivity carries both between the paired devices, encrypted by the system. Nothing goes to a server.

enum WatchLinkKeys {
    /// iPhone → Watch, in the application context: an encoded `TallyGlance`.
    static let glance = "glance"
    /// iPhone → Watch, in the application context: forget the glance and any waiting captures' wording.
    static let erase = "erase"
    /// Watch → iPhone, as user info: an encoded `WatchCapture`.
    static let capture = "capture"
}

/// A payment noted on Apple Watch. The amount stays the text the user typed, so the iPhone reads it with the same
/// rules as every other entry.
struct WatchCapture: Codable, Equatable, Sendable, Identifiable {
    static let currentVersion = 1
    static let maximumNoteLength = 60
    static let maximumAmountTextLength = 17
    static let maximumBytes = 2_048

    var version = WatchCapture.currentVersion
    var id: UUID
    var createdAt: Date
    var isIncome: Bool
    /// Digits with at most one ".", such as "12.50". Empty when the user only said what it was for.
    var amountText: String
    var currencyCode: String
    var note: String

    init(id: UUID = UUID(), createdAt: Date, isIncome: Bool, amountText: String, currencyCode: String, note: String) {
        self.id = id
        self.createdAt = createdAt
        self.isIncome = isIncome
        self.amountText = amountText
        self.currencyCode = currencyCode
        self.note = note
    }
}

enum WatchCaptureRules {
    /// A capture older than this is refused: it waited too long to be trusted as today's note.
    static let maximumAge: TimeInterval = 7 * 24 * 60 * 60
    /// A capture dated further ahead than this is refused (a clock that's wrong, or not from the watch app).
    static let maximumClockSkew: TimeInterval = 5 * 60

    /// The capture with its text cleaned, or nil when it couldn't have come from TallySeam's watch app.
    static func validated(_ capture: WatchCapture, now: Date) -> WatchCapture? {
        guard capture.version == WatchCapture.currentVersion else { return nil }
        guard capture.currencyCode.count == 3, capture.currencyCode.allSatisfy({ $0.isASCII && $0.isUppercase }) else { return nil }
        guard capture.createdAt <= now.addingTimeInterval(maximumClockSkew), now.timeIntervalSince(capture.createdAt) <= maximumAge else {
            return nil
        }
        var c = capture
        c.amountText = c.amountText.trimmingCharacters(in: .whitespaces)
        guard c.amountText.isEmpty || isAmountText(c.amountText) else { return nil }
        c.note = clean(c.note)
        guard c.note.count <= WatchCapture.maximumNoteLength else { return nil }
        guard !c.amountText.isEmpty || !c.note.isEmpty else { return nil }
        return c
    }

    /// 1 to 13 digits, then optionally "." and 1 to 3 digits. Nothing else, so no locale can misread it.
    static func isAmountText(_ text: String) -> Bool {
        guard text.count <= WatchCapture.maximumAmountTextLength else { return false }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let whole = parts.first, (1...13).contains(whole.count),
              whole.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        if parts.count == 2 {
            let fraction = parts[1]
            guard (1...3).contains(fraction.count), fraction.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        }
        return true
    }

    /// Control characters become spaces; runs of spaces collapse; ends are trimmed.
    static func clean(_ text: String) -> String {
        text.components(separatedBy: .controlCharacters).joined(separator: " ")
            .split(whereSeparator: { $0 == " " }).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The keypad on the watch: digits and one point, at most three digits after it.
struct WatchAmountEntry: Equatable, Sendable {
    private(set) var text = ""

    mutating func type(_ key: Character) {
        if key == "." {
            guard !text.contains("."), text.count < WatchCapture.maximumAmountTextLength - 1 else { return }
            text = text.isEmpty ? "0." : text + "."
            return
        }
        guard key.isASCII, key.isNumber else { return }
        if let point = text.firstIndex(of: ".") {
            guard text[text.index(after: point)...].count < 3 else { return }
        } else {
            guard text.count < 13 else { return }
            if text == "0" { text = String(key); return }
        }
        text.append(key)
    }

    mutating func deleteLast() {
        guard !text.isEmpty else { return }
        text.removeLast()
        if text == "0" { text = "" }
    }

    mutating func clear() { text = "" }

    /// What's sent: complete amount text, or empty. "12." is sent as "12".
    var amountText: String {
        var t = text
        if t.hasSuffix(".") { t.removeLast() }
        return WatchCaptureRules.isAmountText(t) && t.contains(where: { $0 != "0" && $0 != "." }) ? t : ""
    }
}

enum WatchLinkCoding {
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    /// nil when the data is larger than `maximumBytes` or isn't a `T`.
    static func decode<T: Decodable>(_ type: T.Type, from data: Data, maximumBytes: Int) -> T? {
        guard data.count <= maximumBytes else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(type, from: data)
    }

    /// A glance from the iPhone, with the privacy rules applied again on arrival.
    static func glance(from context: [String: Any]) -> TallyGlance? {
        guard let data = context[WatchLinkKeys.glance] as? Data,
              let glance = decode(TallyGlance.self, from: data, maximumBytes: TallyGlanceStore.maximumBytes),
              glance.version == TallyGlance.currentVersion else { return nil }
        return glance.applyingPrivacyRules()
    }

    /// A capture from the watch, checked. nil when it's missing, too large or not valid.
    static func capture(from userInfo: [String: Any], now: Date) -> WatchCapture? {
        guard let data = userInfo[WatchLinkKeys.capture] as? Data,
              let capture = decode(WatchCapture.self, from: data, maximumBytes: WatchCapture.maximumBytes) else { return nil }
        return WatchCaptureRules.validated(capture, now: now)
    }
}
