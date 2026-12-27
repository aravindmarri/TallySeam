import Foundation

/// Where a tap on a widget leads. A widget can only hand a URL to TallySeam, so each one names a screen and nothing else:
/// no figure, no record and no other instruction can be put in it. Foundation only.
///
/// iOS gives the URL straight to TallySeam. The scheme isn't registered with the system, so other apps and websites can't
/// open TallySeam with it, and TallySeam accepts exactly the addresses listed here.
enum WidgetLink: String, CaseIterable, Sendable {
    case allowance, rings
    case addExpense = "add-expense", addIncome = "add-income", scanReceipt = "scan-receipt", reviewToday = "review-today"
    case inbox = "financial-inbox", bills, importStatement = "import-statement"
    case monthlyReview = "monthly-review", weeklyReview = "weekly-review"
    /// Only brings TallySeam to the front.
    case app

    static let scheme = "tallyseam-widget"

    private var address: String { Self.scheme + "://open/" + rawValue }

    var url: URL { URL(string: address)! }

    /// nil unless `url` is one of the addresses above, letter for letter.
    init?(_ url: URL) {
        guard let link = Self.allCases.first(where: { $0.address == url.absoluteString }) else { return nil }
        self = link
    }
}
