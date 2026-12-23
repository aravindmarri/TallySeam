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
// - iPhone → Watch: a `WatchReceipt` for each capture, so the watch says what really happened to it. A capture may
//   arrive more than once (a retry, a restart, two ways of sending); its id makes sure it becomes one draft.
//
// WatchConnectivity carries both between the paired devices, encrypted by the system. Nothing goes to a server.

enum WatchLinkKeys {
    /// iPhone → Watch, in the application context: an encoded `TallyGlance`.
    static let glance = "glance"
    /// iPhone → Watch, in the application context: forget the glance.
    static let erase = "erase"
    /// iPhone → Watch, in every application context after Delete All Data: seconds since 1970. Captures noted before it
    /// are forgotten too. It stays in the context, so a watch that was out of reach at the time still learns of it.
    static let eraseBefore = "eraseBefore"
    /// iPhone → Watch, in the application context: the currency TallySeam uses, for the keypad.
    static let currency = "currency"
    /// iPhone → Watch: encoded `[WatchReceipt]`, as user info or as the reply to a capture.
    static let receipts = "receipts"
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

/// What the iPhone did with a capture.
struct WatchReceipt: Codable, Equatable, Hashable, Sendable {
    enum Outcome: String, Codable, Sendable {
        /// Kept on the iPhone. It goes into the Financial Inbox the next time TallySeam is open and unlocked.
        case received
        /// It is an unfinished entry in the Financial Inbox now, or was one and has been finished or discarded since.
        case inInbox
        /// The iPhone can't keep it right now (too many are waiting there). The watch keeps it and tries again.
        case full
        /// It can't be used: too old, or not readable. Trying again won't help.
        case refused
    }

    static let maximumBytes = 8_192
    static let maximumPerMessage = 50

    var id: UUID
    var outcome: Outcome
}

enum WatchCaptureRules {
    /// A capture older than this is refused: it waited too long to be trusted as today's note.
    static let maximumAge: TimeInterval = 7 * 24 * 60 * 60
    /// A capture dated further ahead than this is refused (a clock that's wrong, or not from the watch app).
    static let maximumClockSkew: TimeInterval = 5 * 60
    /// Once it is on the iPhone it waits longer than that for TallySeam to be opened.
    static let keptOnPhone: TimeInterval = 30 * 24 * 60 * 60

    /// The capture with its text cleaned, or nil when it couldn't have come from TallySeam's watch app.
    static func validated(_ capture: WatchCapture, now: Date, maximumAge: TimeInterval = maximumAge) -> WatchCapture? {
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

/// The keypad on the watch: digits and one point, and after it at most as many digits as the currency has.
struct WatchAmountEntry: Equatable, Sendable {
    private(set) var text = ""
    /// 0 to 3.
    let fractionDigits: Int

    init(fractionDigits: Int = 3) { self.fractionDigits = min(3, max(0, fractionDigits)) }

    mutating func type(_ key: Character) {
        if key == "." {
            guard fractionDigits > 0, !text.contains("."), text.count < WatchCapture.maximumAmountTextLength - 1 else { return }
            text = text.isEmpty ? "0." : text + "."
            return
        }
        guard key.isASCII, key.isNumber else { return }
        if let point = text.firstIndex(of: ".") {
            guard text[text.index(after: point)...].count < fractionDigits else { return }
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

    /// When everything noted earlier is to be forgotten, or nil.
    static func eraseBefore(in context: [String: Any]) -> Date? {
        guard let seconds = context[WatchLinkKeys.eraseBefore] as? Double, seconds.isFinite, seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    /// The currency for the keypad, only when it is a currency code.
    static func currency(in context: [String: Any]) -> String? {
        guard let code = context[WatchLinkKeys.currency] as? String, code.count == 3, code.allSatisfy({ $0.isASCII && $0.isUppercase }) else { return nil }
        return code
    }

    static func message(for receipts: [WatchReceipt]) -> [String: Any] {
        guard let data = try? encode(Array(receipts.prefix(WatchReceipt.maximumPerMessage))) else { return [:] }
        return [WatchLinkKeys.receipts: data]
    }

    static func receipts(from message: [String: Any]) -> [WatchReceipt] {
        guard let data = message[WatchLinkKeys.receipts] as? Data else { return [] }
        return Array((decode([WatchReceipt].self, from: data, maximumBytes: WatchReceipt.maximumBytes) ?? []).prefix(WatchReceipt.maximumPerMessage))
    }

    /// The id of a capture that can't be used, so the watch can be told. nil when not even that can be read.
    static func captureId(from message: [String: Any]) -> UUID? {
        struct Id: Decodable { var id: UUID }
        guard let data = message[WatchLinkKeys.capture] as? Data else { return nil }
        return decode(Id.self, from: data, maximumBytes: WatchCapture.maximumBytes)?.id
    }

    /// A capture from the watch, checked. nil when it's missing, too large or not valid.
    static func capture(from userInfo: [String: Any], now: Date) -> WatchCapture? {
        guard let data = userInfo[WatchLinkKeys.capture] as? Data,
              let capture = decode(WatchCapture.self, from: data, maximumBytes: WatchCapture.maximumBytes) else { return nil }
        return WatchCaptureRules.validated(capture, now: now)
    }
}
