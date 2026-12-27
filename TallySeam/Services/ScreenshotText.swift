import Foundation
import CoreGraphics

// Momentum Phase 8: Tally Screenshot Intelligence. "Screenshot. Extract. Review. Record once."
//
// This file turns on-device OCR output into positioned lines and cleans them before any rule reads
// them. Text from a screenshot is untrusted: it is bounded in size, lines that hold one-time codes or
// passwords are dropped, and lines that read like instructions are kept away from names and from the
// optional on-device model. Nothing here reads the photo library, the clipboard or another app.

/// One line of text read from a screenshot. Positions are fractions of the image (0...1) with the
/// origin at the top-left, so a smaller `midY` is higher on the screen.
struct ScreenshotTextLine: Equatable, Sendable {
    var text: String
    var midY: Double
    var minX: Double
    /// Height of the tallest text on the line, as a fraction of the image height. Payment apps show the
    /// amount much larger than everything else around it.
    var height: Double
    /// The separate pieces of text on the line, left to right, where they are known. In a list, the amount can sit
    /// between the two lines of a long merchant name.
    var pieces: [Piece] = []

    struct Piece: Equatable, Sendable {
        var text: String
        var midY: Double
        var minX: Double
        var height: Double
    }

    init(text: String, midY: Double, minX: Double = 0.05, height: Double = 0.02, pieces: [Piece] = []) {
        self.text = text
        self.midY = midY
        self.minX = minX
        self.height = height
        self.pieces = pieces
    }
}

/// Text recognition with positions, for screenshots. Implemented by `VisionReceiptOCRService`, so
/// screenshots and receipts share one on-device OCR pipeline; tests use a fake.
protocol ScreenshotTextRecognizing: Sendable {
    /// Every piece of text with its box. Throws `ReceiptOCRError.noTextFound` when there is none.
    func recognizeFragments(in image: CGImage) async throws -> [OCRFragment]
}

extension VisionReceiptOCRService: ScreenshotTextRecognizing {
    func recognizeFragments(in image: CGImage) async throws -> [OCRFragment] {
        let token = logger.begin(.receiptOCR)
        do {
            let fragments = try await Task.detached(priority: .userInitiated) { () throws -> [OCRFragment] in
                try Self.fragments(in: image)
            }.value
            guard !fragments.isEmpty else { throw ReceiptOCRError.noTextFound }
            logger.end(token)
            return fragments
        } catch {
            logger.end(token, error: error)
            throw error
        }
    }
}

/// Rebuilds lines from OCR fragments, keeping where each line sits. Same grouping as
/// `OCRLineAssembler` (fragments whose vertical centres are within half a line height share a line).
enum ScreenshotLineAssembler {
    /// Bounds applied before any parsing, so a crafted image can't feed unbounded text to the rules.
    static let maximumFragments = 2_000
    static let maximumLines = 400
    static let maximumLineLength = 300

    static func lines(from fragments: [OCRFragment]) -> [ScreenshotTextLine] {
        let usable = fragments.prefix(maximumFragments).filter { f in
            !f.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && f.midY.isFinite && f.minX.isFinite && f.height.isFinite
        }
        let sorted = usable.sorted { $0.midY > $1.midY }
        var groups: [[OCRFragment]] = []
        for f in sorted {
            if let last = groups.last, let first = last.first {
                let average = last.map(\.midY).reduce(0, +) / Double(last.count)
                let tolerance = max(first.height, f.height) * 0.5
                if abs(average - f.midY) <= tolerance {
                    groups[groups.count - 1].append(f)
                    continue
                }
            }
            groups.append([f])
        }
        return groups.prefix(maximumLines).map { group in
            let ordered = group.sorted { $0.minX < $1.minX }
            let text = ordered.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: "  ")
            let mid = group.map(\.midY).reduce(0, +) / Double(group.count)
            return ScreenshotTextLine(text: String(text.prefix(maximumLineLength)), midY: clamp(1 - mid),
                                      minX: clamp(ordered.first?.minX ?? 0), height: clamp(group.map(\.height).max() ?? 0),
                                      pieces: ordered.map { f in
                                          ScreenshotTextLine.Piece(text: String(f.text.prefix(maximumLineLength)), midY: clamp(1 - f.midY),
                                                                   minX: clamp(f.minX), height: clamp(f.height))
                                      })
        }
    }

    /// Plain lines (tests and simple sources): evenly spaced, all the same height.
    static func lines(fromText text: [String]) -> [ScreenshotTextLine] {
        let count = max(text.count, 1)
        return text.prefix(maximumLines).enumerated().map { i, t in
            ScreenshotTextLine(text: String(t.prefix(maximumLineLength)), midY: (Double(i) + 0.5) / Double(count))
        }
    }

    private static func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
}

/// Phrase checks on normalized text, plus the safety filters every screenshot line passes through.
enum ScreenshotTextRules {
    /// Lowercased, accents folded, punctuation turned into spaces, single-spaced, with a space at each
    /// end so whole-word checks are a plain `contains(" word ")`.
    static func normalized(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        let spaced = String(folded.map { $0.isLetter || $0.isNumber ? $0 : " " })
        return " " + spaced.split(separator: " ").joined(separator: " ") + " "
    }

    /// True when any phrase appears as whole words in `normalizedText` (from `normalized`).
    static func contains(_ normalizedText: String, _ phrases: [String]) -> Bool {
        phrases.contains { normalizedText.contains(" \($0) ") }
    }

    static func firstMatch(_ normalizedText: String, _ phrases: [String]) -> String? {
        phrases.first { normalizedText.contains(" \($0) ") }
    }

    /// One-time codes, passwords, PINs and security codes: such a line is dropped before anything else
    /// reads it, so it is never extracted, shown again or stored.
    static let secretPhrases = ["otp", "one time password", "one time passcode", "one time code", "passcode", "password", "pin",
                                "upi pin", "cvv", "cvc", "security code", "verification code", "login code", "auth code",
                                "authentication code", "seed phrase", "recovery phrase"]

    /// Wording that tries to instruct a reader. A screenshot can't instruct TallySeam: these lines are
    /// never used as a merchant, recipient or sender name, and never passed to the on-device model.
    static let instructionPhrases = ["ignore previous", "ignore all", "ignore the above", "disregard", "you are now", "system prompt",
                                     "as an ai", "assistant", "instructions", "instruction", "do not tell", "pretend",
                                     "mark this as", "mark as paid", "categorize this as", "set the amount", "record this as",
                                     "approve all", "delete all", "execute", "run the"]

    static func isSecret(_ line: String) -> Bool { contains(normalized(line), secretPhrases) }

    static func isInstructionLike(_ line: String) -> Bool { contains(normalized(line), instructionPhrases) }

    /// The lines the rules may read, and what was set aside.
    struct Cleaned: Equatable, Sendable {
        var lines: [ScreenshotTextLine]
        var droppedSecretLines: Int
        var instructionLineIndexes: Set<Int>
    }

    static func clean(_ lines: [ScreenshotTextLine]) -> Cleaned {
        var kept: [ScreenshotTextLine] = []
        var dropped = 0
        var instructions = Set<Int>()
        for line in lines {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if isSecret(text) { dropped += 1; continue }
            if isInstructionLike(text) { instructions.insert(kept.count) }
            var l = line
            l.text = text
            kept.append(l)
        }
        return Cleaned(lines: kept, droppedSecretLines: dropped, instructionLineIndexes: instructions)
    }
}
