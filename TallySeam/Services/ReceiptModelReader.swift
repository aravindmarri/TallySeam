import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// What a language model says it read on a receipt. Amounts are kept as the text the model copied, so
/// every number can be checked against the recognized text before it is used. Plain Swift, so the
/// checks are tested on every build without the model.
struct ModelReceiptFields: Equatable, Sendable {
    struct Item: Equatable, Sendable {
        var name: String
        var amount: String
    }
    var merchant: String
    /// yyyy-MM-dd, or empty.
    var date: String
    var items: [Item]
    var subtotal: String
    var tax: String
    var tip: String
    var discount: String
    var total: String
}

/// A model answer after checking. Only values that passed are filled in.
struct CheckedModelReceipt: Equatable, Sendable {
    struct Item: Equatable, Sendable {
        var name: String
        var minorUnits: Int64
    }
    var merchant: String?
    var date: Date?
    var items: [Item] = []
    var subtotalMinorUnits: Int64?
    var taxMinorUnits: Int64?
    var tipMinorUnits: Int64?
    var discountMinorUnits: Int64?
    var totalMinorUnits: Int64?
    /// True when subtotal + tax + tip − discount equals the total.
    var totalReconciles = false
    /// Plain-language results of each check, shown on the review screen.
    var notes: [String] = []
    /// The total was rejected, so nothing from the model is used for the amount.
    var isRejected: Bool { totalMinorUnits == nil }
}

/// Checks a model's answer against the recognized text. The on-device model is good at pulling
/// fields out of text and bad at arithmetic, so the rules are:
/// 1. every amount must be printed on the receipt (no invented numbers);
/// 2. the totals must add up, computed here in integer minor units, never by the model;
/// 3. line items are kept only when they add up to the subtotal (or the total);
/// 4. merchant and date must look sane.
enum ModelReceiptChecker {
    static func check(_ fields: ModelReceiptFields, lines: [String], currencyCode: String,
                      referenceDate: Date = .now, calendar: Calendar = .current) -> CheckedModelReceipt {
        let parser = ReceiptParserService()
        let printed = Set(lines.flatMap { parser.amountValues($0, currencyCode: currencyCode) })
        var result = CheckedModelReceipt()

        func amount(_ text: String, _ label: String) -> Int64? {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            guard let value = parser.amountValues(trimmed, currencyCode: currencyCode).last else {
                result.notes.append("\(label) “\(trimmed)” isn't an amount; ignored.")
                return nil
            }
            guard printed.contains(value) else {
                result.notes.append("\(label) \(CurrencyMath.format(value, currencyCode: currencyCode)) isn't printed on the receipt; ignored.")
                return nil
            }
            return value
        }

        let total = amount(fields.total, "Total")
        let subtotal = amount(fields.subtotal, "Subtotal")
        let tax = amount(fields.tax, "Tax")
        let tip = amount(fields.tip, "Tip")
        let discount = amount(fields.discount, "Discount")
        result.subtotalMinorUnits = subtotal
        result.taxMinorUnits = tax
        result.tipMinorUnits = tip
        result.discountMinorUnits = discount

        if let total {
            if let subtotal {
                let base = subtotal + (tax ?? 0) + (tip ?? 0)
                // Receipts print the subtotal before or after discounts; accept both.
                if base == total || base - (discount ?? 0) == total {
                    result.totalMinorUnits = total
                    result.totalReconciles = true
                    result.notes.append("Subtotal, tax and tip add up to the total.")
                } else {
                    result.notes.append("Subtotal, tax and tip add up to \(CurrencyMath.format(base - (discount ?? 0), currencyCode: currencyCode)), not the total \(CurrencyMath.format(total, currencyCode: currencyCode)); the model's total is not used.")
                }
            } else {
                result.totalMinorUnits = total
                result.notes.append("Total is printed on the receipt; there was no subtotal to check it against.")
            }
        }

        var items: [CheckedModelReceipt.Item] = []
        for item in fields.items {
            let name = item.name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, let value = parser.amountValues(item.amount, currencyCode: currencyCode).last,
                  printed.contains(value) else { continue }
            items.append(.init(name: String(name.prefix(60)), minorUnits: value))
        }
        if !items.isEmpty {
            let sum = items.map(\.minorUnits).reduce(0, +)
            let targets = [subtotal, result.totalMinorUnits].compactMap { $0 }
            if targets.contains(sum) {
                result.items = items
                result.notes.append("\(items.count) line items add up to the \(sum == subtotal ? "subtotal" : "total").")
            } else {
                result.notes.append("Line items add up to \(CurrencyMath.format(sum, currencyCode: currencyCode)), which matches neither subtotal nor total; items are not used.")
            }
        }

        let merchant = fields.merchant.trimmingCharacters(in: .whitespaces)
        if !merchant.isEmpty, merchant.count <= 40, merchant.contains(where: \.isLetter),
           !merchant.contains(where: { $0 == "$" }) {
            result.merchant = merchant
        }
        result.date = parseDate(fields.date, referenceDate: referenceDate, calendar: calendar)
        if !fields.date.isEmpty, result.date == nil {
            result.notes.append("Date “\(fields.date)” is not a real past date; ignored.")
        }
        return result
    }

    /// yyyy-MM-dd, not in the future and not more than ten years old.
    static func parseDate(_ text: String, referenceDate: Date, calendar: Calendar) -> Date? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var c = DateComponents(); c.year = parts[0]; c.month = parts[1]; c.day = parts[2]; c.hour = 12
        guard let date = calendar.date(from: c),
              calendar.component(.month, from: date) == parts[1], calendar.component(.day, from: date) == parts[2],
              let latest = calendar.date(byAdding: .day, value: 1, to: referenceDate),
              let earliest = calendar.date(byAdding: .year, value: -10, to: referenceDate),
              date <= latest, date >= earliest else { return nil }
        return date
    }

    /// Uses the checked model values where they passed and the rule-based values everywhere else.
    static func merge(rules: ParsedReceipt?, model: CheckedModelReceipt, lines: [String]) -> ParsedReceipt {
        var merged = rules ?? ParsedReceipt(lines: lines)
        if let total = model.totalMinorUnits {
            merged.total = ParsedValue(value: total, confidence: model.totalReconciles ? .high : .medium)
            merged.subtotalMinorUnits = model.subtotalMinorUnits ?? merged.subtotalMinorUnits
            merged.taxMinorUnits = model.taxMinorUnits ?? merged.taxMinorUnits
            merged.discountMinorUnits = model.discountMinorUnits ?? merged.discountMinorUnits
        }
        if let merchant = model.merchant, merged.merchant.map({ $0.confidence < .high }) ?? true {
            merged.merchant = ParsedValue(value: merchant, confidence: .medium)
        }
        if let date = model.date, merged.date == nil {
            merged.date = ParsedValue(value: date, confidence: .medium)
        }
        return merged
    }
}

/// Reads receipt text with a language model. Returns nil when no model is available or it fails.
protocol ReceiptModelReading: Sendable {
    func read(lines: [String], currencyCode: String) async -> ModelReceiptFields?
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable(description: "The fields printed on one shopping or restaurant receipt")
struct GeneratedReceipt {
    @Guide(description: "The store or restaurant name as printed near the top, at most 5 words")
    var merchant: String
    @Guide(description: "The purchase date as yyyy-MM-dd, or an empty string if no date is printed")
    var date: String
    @Guide(description: "Each purchased item with its price, in the order printed. Leave out totals, tax, tip, payment and change lines")
    var items: [GeneratedReceiptItem]
    @Guide(description: "The subtotal copied exactly as printed, for example 23.50, or an empty string")
    var subtotal: String
    @Guide(description: "The tax amount copied exactly as printed, or an empty string")
    var tax: String
    @Guide(description: "The tip or gratuity copied exactly as printed, or an empty string")
    var tip: String
    @Guide(description: "The total discount or savings copied exactly as printed, without a minus sign, or an empty string")
    var discount: String
    @Guide(description: "The final total the customer paid, copied exactly as printed. Not the cash tendered or change")
    var total: String
}

@available(iOS 26.0, *)
@Generable
struct GeneratedReceiptItem {
    @Guide(description: "The item name as printed")
    var name: String
    @Guide(description: "The item's price copied exactly as printed, for example 4.25")
    var price: String
}

/// Apple's on-device model (Apple Intelligence). Runs entirely on the iPhone; the text never leaves it.
@available(iOS 26.0, *)
struct OnDeviceReceiptReader: ReceiptModelReading {
    static let instructions = """
    You read the text of one receipt that was scanned with OCR. Copy values exactly as they are printed.
    Never calculate, round or invent a number. If a value is not printed, use an empty string.
    """

    func read(lines: [String], currencyCode: String) async -> ModelReceiptFields? {
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        // Receipts are short; cap the prompt so a long scan can't exceed the context window.
        let text = lines.prefix(120).joined(separator: "\n").prefix(6_000)
        let token = DiagnosticsService.shared.begin(.aiResponse)
        do {
            let session = LanguageModelSession(instructions: Self.instructions)
            var options = GenerationOptions()
            options.temperature = 0   // extraction, not creativity
            let response = try await session.respond(
                to: "Currency: \(currencyCode)\nReceipt text:\n\(text)",
                generating: GeneratedReceipt.self,
                options: options)
            DiagnosticsService.shared.end(token)
            let r = response.content
            return ModelReceiptFields(
                merchant: r.merchant, date: r.date,
                items: r.items.map { .init(name: $0.name, amount: $0.price) },
                subtotal: r.subtotal, tax: r.tax, tip: r.tip, discount: r.discount, total: r.total)
        } catch {
            DiagnosticsService.shared.end(token, error: error)
            return nil
        }
    }
}
#endif

/// Chooses the receipt reader. Uses the same "Use Apple Intelligence" setting as statement suggestions.
enum ReceiptModelReaderFactory {
    static func make(defaults: UserDefaults = .standard) -> (any ReceiptModelReading)? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), defaults.bool(forKey: DescriptionAssistantFactory.preferenceKey),
           DescriptionAssistantFactory.isOnDeviceModelAvailable {
            return OnDeviceReceiptReader()
        }
        #endif
        return nil
    }
}
