import Foundation

/// A name someone gives themselves, as it is shown and shared. The rules are the ones family snapshots have always had: one
/// line, no space around it, at most 40 characters. Any script, spaces, apostrophes, hyphens and emoji are fine.
enum PersonName {
    static let maximumLength = FamilySnapshot.maximumNameLength

    /// What is kept of a typed name. Empty when nothing is left of it.
    static func clean(_ text: String) -> String {
        // Invisible characters that change the direction of the text around them could make "Shared by" read as something
        // else. The joiners that some scripts and emoji need stay.
        let visible = String(String.UnicodeScalarView(text.unicodeScalars.filter { !isDirectionMark($0) && ($0.properties.generalCategory != .control || $0.properties.isWhitespace) }))
        let line = visible.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(line.prefix(maximumLength)).trimmingCharacters(in: .whitespaces)
    }

    private static func isDirectionMark(_ s: Unicode.Scalar) -> Bool {
        (0x202A...0x202E).contains(s.value) || (0x2066...0x2069).contains(s.value) || [0x200E, 0x200F, 0x061C].contains(s.value)
    }

    /// The first letters of the first and the last word: "AM". Empty for a name without a letter or number.
    static func initials(_ name: String) -> String {
        let words = clean(name).split(separator: " ").compactMap { word in word.first { $0.isLetter || $0.isNumber } }
        guard let first = words.first else { return "" }
        return (words.count > 1 ? [first, words[words.count - 1]] : [first]).map { String($0).uppercased() }.joined()
    }

    /// The first word, for a greeting. A name like "Dr. Lee" keeps both.
    static func short(_ name: String) -> String {
        let words = clean(name).split(separator: " ")
        guard let first = words.first else { return "" }
        return first.hasSuffix(".") && words.count > 1 ? words.prefix(2).joined(separator: " ") : String(first)
    }
}

/// What someone wants to be called, and whether shared snapshots and pictures say so. Optional, kept on this iPhone with the
/// other device preferences: not in backups, removed by Delete All Data. Currency and the first day of the week belong to
/// `AppSettings`, where they always were.
struct UserProfile: @unchecked Sendable {
    static let displayNameKey = "profile.displayName"
    static let includeNameKey = "profile.includeNameWhenSharing"

    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var displayName: String { PersonName.clean(defaults.string(forKey: Self.displayNameKey) ?? "") }
    /// Off until the person turns it on.
    var includesNameWhenSharing: Bool { defaults.bool(forKey: Self.includeNameKey) }
    /// The name a new share starts with; nil shares without one.
    var sharingName: String? { includesNameWhenSharing && !displayName.isEmpty ? displayName : nil }

    func setDisplayName(_ name: String) {
        let clean = PersonName.clean(name)
        if clean.isEmpty { removeName() } else { defaults.set(clean, forKey: Self.displayNameKey) }
    }

    func setIncludesNameWhenSharing(_ on: Bool) { defaults.set(on, forKey: Self.includeNameKey) }

    /// Without a name there is nothing to include, so a name added later isn't shared before the person says so again.
    func removeName() { reset() }

    func reset() { for key in [Self.displayNameKey, Self.includeNameKey] { defaults.removeObject(forKey: key) } }
}

/// Who a shared picture or snapshot says it is from. A label people write themselves: it proves nothing about who they are.
enum SharingAttribution {
    static func sharedBy(_ name: String?) -> String? {
        name.map(PersonName.clean).flatMap { $0.isEmpty ? nil : "Shared by \($0)" }
    }
}

/// "Good morning, Aravind" above Home. nil without a name, so nobody is greeted as nobody.
enum HomeGreeting {
    static func text(name: String, hour: Int) -> String? {
        let short = PersonName.short(name)
        guard !short.isEmpty else { return nil }
        let greeting = switch hour {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        case 17..<23: "Good evening"
        // Nobody needs telling how late it is.
        default: "Welcome back"
        }
        return "\(greeting), \(short)"
    }
}
