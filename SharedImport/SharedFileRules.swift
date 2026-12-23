import Foundation

// The rules for a file handed over by the Share extension ("Share > TallySeam"). Compiled into the app and the extension,
// and nowhere else: the widgets and the watch app never see these types or the folder they describe.

/// What the person says a shared file is. It only decides which existing import opens it; nothing is recorded from it.
enum SharedFileKind: String, Codable, CaseIterable, Sendable {
    case receipt
    /// A payment confirmation, a banking app or an Apple Pay screen.
    case screenshot
    /// A bank or card statement, or a CSV export.
    case statement
    /// "Decide in TallySeam".
    case undecided

    var title: String {
        switch self {
        case .receipt: "Receipt"
        case .screenshot: "Payment or banking screenshot"
        case .statement: "Statement or CSV"
        case .undecided: "Decide in TallySeam"
        }
    }

    var systemImage: String {
        switch self {
        case .receipt: "receipt"
        case .screenshot: "rectangle.on.rectangle"
        case .statement: "doc.text"
        case .undecided: "questionmark.square.dashed"
        }
    }
}

/// The formats TallySeam takes from the share sheet, each with the limit its existing reader has.
enum SharedFileFormat: String, Codable, CaseIterable, Sendable {
    case image, pdf, csv, text

    var title: String {
        switch self {
        case .image: "Image"
        case .pdf: "PDF"
        case .csv: "CSV"
        case .text: "Text"
        }
    }

    /// The same limits as the readers in the app, so nothing is taken that couldn't be read afterwards.
    var maximumBytes: Int {
        switch self {
        case .image: 25 * 1_048_576
        case .pdf: 50 * 1_048_576
        case .csv, .text: 10 * 1_048_576
        }
    }

    /// What a file of this format can be. Only an image needs a choice.
    var kinds: [SharedFileKind] { self == .image ? [.receipt, .screenshot, .undecided] : [.statement] }

    /// A sensible start for the choice. An iPhone saves screenshots as PNG and photographs as HEIC or JPEG.
    func suggestedKind(name: String, header: Data) -> SharedFileKind {
        guard self == .image else { return .statement }
        let words = name.lowercased()
        if words.contains("screenshot") || words.contains("screen shot") { return .screenshot }
        if words.contains("receipt") { return .receipt }
        return Self.isPNG(header) ? .screenshot : .receipt
    }

    // MARK: Recognizing a file

    /// Bytes read from the start of a file to recognize it. The content is never interpreted beyond this.
    static let headerBytes = 512

    /// By the first bytes, then by the file extension or the type the sharing app declared (`declared`).
    static func detect(name: String, header: Data, declared: SharedFileFormat? = nil) -> Result<SharedFileFormat, SharedFileProblem> {
        guard !header.isEmpty else { return .failure(.empty) }
        if starts(header, "%PDF") { return .success(.pdf) }
        if isImage(header) { return .success(.image) }
        switch (name as NSString).pathExtension.lowercased() {
        case "csv", "tsv": return text(header, as: .csv)
        case "txt", "text": return text(header, as: .text)
        // Named like a document or a picture, but it isn't one: damaged, or something else renamed.
        case "pdf", "png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "gif", "webp": return .failure(.damaged)
        case "": break
        default: if declared != .csv && declared != .text { return .failure(.unsupported) }
        }
        switch declared {
        case .csv: return text(header, as: .csv)
        case .text: return text(header, as: .text)
        case .image, .pdf: return .failure(.damaged)
        case nil: return .failure(.unsupported)
        }
    }

    /// Text has no zero bytes, except UTF-16, which says so in its first two.
    private static func text(_ header: Data, as format: SharedFileFormat) -> Result<SharedFileFormat, SharedFileProblem> {
        let first = Array(header.prefix(2))
        return header.contains(0) && first != [0xFF, 0xFE] && first != [0xFE, 0xFF] ? .failure(.damaged) : .success(format)
    }

    private static func starts(_ header: Data, _ words: String) -> Bool { header.starts(with: Array(words.utf8)) }
    private static func isPNG(_ header: Data) -> Bool { header.starts(with: [0x89, 0x50, 0x4E, 0x47]) }

    private static func isImage(_ header: Data) -> Bool {
        if isPNG(header) || header.starts(with: [0xFF, 0xD8, 0xFF]) { return true }
        if starts(header, "GIF8") || header.starts(with: [0x49, 0x49, 0x2A, 0x00]) || header.starts(with: [0x4D, 0x4D, 0x00, 0x2A]) { return true }
        guard header.count >= 12 else { return false }
        let bytes = Array(header.prefix(12))
        let box = String(decoding: bytes[4..<8], as: UTF8.self), brand = String(decoding: bytes[8..<12], as: UTF8.self)
        if starts(header, "RIFF") { return brand == "WEBP" }
        // The same container holds videos, which are never taken.
        return box == "ftyp" && ["heic", "heix", "heim", "heis", "hevc", "mif1", "msf1", "avif"].contains(brand)
    }
}

/// Why a file wasn't taken, or can't be opened. Said for each file, in plain words.
enum SharedFileProblem: Error, Equatable, Sendable {
    case unsupported, empty, damaged, unreadable
    case tooLarge(maximumBytes: Int)
    case tooManyFiles
    /// The iPhone has no room for a copy.
    case noSpace
    /// The same file is already waiting in TallySeam.
    case alreadyWaiting
    /// Shared twice in the same go.
    case sameAsAnother
    /// TallySeam already holds as many waiting files as it keeps.
    case tooManyWaiting
    /// The protected folder can't be reached (a build without its App Group).
    case unavailable
    case cancelled

    var title: String {
        switch self {
        case .unsupported: "Not supported"
        case .empty: "Empty file"
        case .damaged: "Damaged file"
        case .unreadable: "Couldn't be read"
        case .tooLarge: "Too large"
        case .tooManyFiles, .tooManyWaiting: "Too many files"
        case .noSpace: "Not enough space"
        case .alreadyWaiting: "Already waiting"
        case .sameAsAnother: "Same file twice"
        case .unavailable: "Not available"
        case .cancelled: "Stopped"
        }
    }

    var message: String {
        switch self {
        case .unsupported: "TallySeam takes images, PDF, CSV and text files. Export a statement as PDF or CSV instead."
        case .empty: "There is nothing in this file."
        case .damaged: "This file is damaged, or it isn't what its name says. Share it again from where it came from."
        case .unreadable: "The app you shared from didn't hand this file over. Try again, or save it to Files first."
        case .tooLarge(let maximum): "Files of this kind can be up to \(maximum / 1_048_576) MB."
        case .tooManyFiles: "Up to \(ShareLimits.maximumFilesPerShare) files are taken at a time. Share this one separately."
        case .noSpace: "There isn't enough free space on this iPhone for a copy. Nothing was kept of it."
        case .alreadyWaiting: "The same file is already waiting in TallySeam, so it wasn't added again."
        case .sameAsAnother: "It is the same as another file here, so it's added once."
        case .tooManyWaiting: "\(ShareLimits.maximumWaiting) shared files are already waiting. Open TallySeam and review some first."
        case .unavailable: "TallySeam can't take shared files on this iPhone right now. Import this file inside TallySeam instead."
        case .cancelled: "Copying was stopped, and nothing was kept."
        }
    }

    /// The file is safe in TallySeam all the same.
    var isHarmless: Bool { self == .alreadyWaiting || self == .sameAsAnother }
}

enum ShareLimits {
    /// Files in one go. The extension's activation rule (TallySeamShare/Info.plist) has the same number.
    static let maximumFilesPerShare = 10
    /// Files waiting in TallySeam at the same time.
    static let maximumWaiting = 20
    /// A file nobody reviewed is deleted after this long.
    static let maximumAge: TimeInterval = 7 * 24 * 60 * 60
    static let maximumClockSkew: TimeInterval = 5 * 60
    /// A copy without its note after this long belongs to a share that was interrupted.
    static let abandonedAfter: TimeInterval = 60 * 60
    /// Left free on the iPhone, on top of the copy itself.
    static let freeSpaceReserve: Int64 = 50 * 1_048_576
    static let maximumNoteBytes = 4_096
    static let maximumNameLength = 120
    static let chunkBytes = 256 * 1_024
}

/// The note beside a waiting file: what the person needs to recognize it, and nothing read from it.
struct SharedFile: Codable, Equatable, Identifiable, Sendable {
    static let currentVersion = 1

    var version = SharedFile.currentVersion
    var id: UUID
    var name: String
    var format: SharedFileFormat
    var kind: SharedFileKind
    var byteCount: Int
    /// SHA-256 of the file, to notice the same file shared twice and a copy that changed.
    var sha256: String
    var sharedAt: Date
    /// When TallySeam first showed it, so the sheet opens by itself only once for a file.
    var shownAt: Date?

    var expiresAt: Date { sharedAt.addingTimeInterval(ShareLimits.maximumAge) }

    /// A file name fit to show: no folders, no control or direction characters, not too long, and its extension kept.
    static func displayName(_ raw: String, format: SharedFileFormat) -> String {
        let last = raw.split(separator: "/").last.map(String.init) ?? ""
        let shown = last.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !CharacterSet.illegalCharacters.contains($0) && $0.properties.generalCategory != .format
        }
        let name = String(String.UnicodeScalarView(shown)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != ".." else { return "Shared \(format.title)" }
        let limit = ShareLimits.maximumNameLength
        guard name.unicodeScalars.count > limit else { return name }
        let ending = (name as NSString).pathExtension
        guard !ending.isEmpty, ending.unicodeScalars.count <= 8 else { return String(name.unicodeScalars.prefix(limit)) }
        return String(name.unicodeScalars.prefix(limit - ending.unicodeScalars.count - 2)) + "….\(ending)"
    }
}
