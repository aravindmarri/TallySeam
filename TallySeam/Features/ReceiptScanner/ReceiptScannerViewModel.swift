import Foundation
import Observation

/// Everything the review screen needs for one imported image.
struct ReceiptReviewState: Identifiable {
    let id = UUID()
    var receipt: ReceiptImport
    var draft: TransactionDraft
    var parsed: ParsedReceipt?
    var ocrFailed: Bool
    var suggestion: CategorySuggestion?
    /// Set when the receipt is already stored as pending (saved for later in the Financial Inbox).
    /// Saving then records that stored receipt instead of writing a new image.
    var storedReceiptId: UUID?
}

extension ReceiptReviewState {
    /// Rebuilds the review for a stored receipt. Its stored text is parsed again on this iPhone, so the
    /// fields and their confidence come back; OCR isn't run again and nothing is written. Values read
    /// from a receipt stay suggestions the user checks.
    static func stored(id: UUID, jpegData: Data, fingerprint: String?, text: String?, currencyCode: String?, defaultCurrency: String,
                       suggester: any CategorySuggesting, categories: [CategoryOption], history: [TransactionRecord]) -> ReceiptReviewState {
        let lines = (text ?? "").components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let parsed = lines.isEmpty ? nil : ReceiptParserService().parse(lines: lines, defaultCurrency: currencyCode ?? defaultCurrency)
        var draft = ReceiptScannerViewModel.makeDraft(from: parsed, defaultCurrency: currencyCode ?? defaultCurrency)
        let suggestion = suggester.suggest(merchant: parsed?.merchant?.value, receiptText: text, kind: .expense, categories: categories, history: history)
        draft.categoryId = suggestion?.categoryId
        return ReceiptReviewState(receipt: ReceiptImport(jpegData: jpegData, fingerprint: fingerprint, recognizedText: text, parsed: parsed),
                                  draft: draft, parsed: parsed, ocrFailed: lines.isEmpty, suggestion: suggestion, storedReceiptId: id)
    }
}

/// Builds a pre-filled, *unsaved* transaction draft from an image. Saving only happens after the
/// user reviews every field on the review screen.
@MainActor
@Observable
final class ReceiptScannerViewModel {
    var isProcessing = false
    var review: ReceiptReviewState?
    var errorMessage: String?

    func process(imageData: Data, currencyCode: String, recognizer: any ReceiptTextRecognizing,
                 suggester: any CategorySuggesting, categories: [CategoryOption], history: [TransactionRecord]) async {
        isProcessing = true
        defer { isProcessing = false }

        guard imageData.count <= DocumentLimits.maximumFileBytes else {
            errorMessage = "This image is larger than \(DocumentLimits.maximumFileBytes / 1_048_576) MB."
            return
        }
        // Decoding and re-encoding run off the main actor, so a large photo doesn't freeze the UI.
        let normalized = await Task.detached(priority: .userInitiated) { ImageNormalizer.normalize(imageData) }.value
        guard let image = normalized else {
            errorMessage = "This file couldn't be read as an image."
            return
        }
        let fingerprint = ImageFingerprint.fingerprint(for: image.cgImage)

        var lines: [String] = []
        do {
            lines = try await recognizer.recognizeText(in: image.cgImage)
        } catch {
            lines = []   // OCR failure is not fatal: the user can still enter everything manually.
        }

        let parsed = lines.isEmpty ? nil : ReceiptParserService().parse(lines: lines, defaultCurrency: currencyCode)
        let text = lines.joined(separator: "\n")
        var draft = Self.makeDraft(from: parsed, defaultCurrency: currencyCode)
        let suggestion = suggester.suggest(merchant: parsed?.merchant?.value, receiptText: text, kind: .expense,
                                           categories: categories, history: history)
        draft.categoryId = suggestion?.categoryId

        review = ReceiptReviewState(
            receipt: ReceiptImport(jpegData: image.jpeg, fingerprint: fingerprint, recognizedText: text.isEmpty ? nil : text, parsed: parsed),
            draft: draft, parsed: parsed, ocrFailed: lines.isEmpty, suggestion: suggestion)
    }

    /// Pure mapping from parsed values to an editable expense draft.
    nonisolated static func makeDraft(from parsed: ParsedReceipt?, defaultCurrency: String, now: Date = .now) -> TransactionDraft {
        let currency = parsed?.currencyCode?.value ?? defaultCurrency
        var draft = TransactionDraft(currencyCode: currency, date: parsed?.date?.value ?? now)
        draft.type = .expense
        draft.source = .receiptOCR
        if let total = parsed?.total {
            draft.amountText = TransactionDraft.editableAmount(total.value, currencyCode: currency)
        }
        if let merchant = parsed?.merchant?.value {
            draft.merchant = merchant
            draft.title = merchant
        }
        return draft
    }
}
