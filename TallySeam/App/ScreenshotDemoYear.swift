#if DEBUG
import Foundation
import SwiftData

/// Debug-only: a year behind the three months of `ScreenshotDemo`, for Home by year. With the demo argument and
/// `--tallyseam-screenshots-year`, the months from January of last year up to where the usual demo data begins get
/// synthetic activity too. Never used for the App Store screenshots, so their figures stay as they were.
/// Everything is made up; amounts are in cents. None of this is in a Release build.
@MainActor
struct ScreenshotDemoYear {
    static let argument = "--tallyseam-screenshots-year"
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    let app: AppContainer
    let calendar: Calendar
    let now: Date

    private struct Item {
        var day: Int
        var amount: Int64
        var title: String
        var category: String?
        var type: TransactionType = .expense
        var isRefund = false
    }

    /// How much more or less than usual is spent from January to December, in percent.
    private static let season: [Int64] = [94, 86, 101, 97, 108, 116, 142, 121, 98, 104, 112, 138]

    /// January of last year through the month before the usual demo data.
    var months: [DateRange] {
        let thisMonth = calendar.monthRange(containing: now).start
        let usual = calendar.monthRange(containing: calendar.addingMonths(-3, to: thisMonth)).start
        let lastYear = calendar.yearRange(containing: calendar.yearRange(containing: now).start.addingTimeInterval(-1))
        return calendar.months(in: DateRange(start: lastYear.start, end: usual))
    }

    func insert() throws {
        let context = app.persistence.context
        let categories = Dictionary(try context.fetch(FetchDescriptor<SpendingCategory>()).map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        let method = try context.fetch(FetchDescriptor<PaymentMethod>()).first { $0.type == .bankTransfer }?.id
        let months = self.months
        var records: [TransactionRecord] = []
        for month in months {
            for item in Self.items(calendar.component(.month, from: month.start)) {
                guard let date = calendar.date(byAdding: DateComponents(day: item.day - 1, hour: 12), to: month.start) else { continue }
                records.append(TransactionRecord(transactionDate: date, createdAt: date, updatedAt: date, amountMinorUnits: item.amount, currencyCode: "USD",
                                                 merchant: nil, title: item.title, transactionType: item.type,
                                                 categoryId: item.category.flatMap { categories[$0] }, paymentMethodId: method, isRefund: item.isRefund))
            }
        }
        try app.transactions.insertImported(records)
        // The budgets of the usual demo, but for the groceries one, have been there since the start of last year.
        if let start = months.first?.start {
            for budget in try context.fetch(FetchDescriptor<Budget>()) where budget.categoryId != categories["Groceries"] { budget.effectiveStartMonth = start }
        }
        try context.save()
    }

    private static func items(_ month: Int) -> [Item] {
        let share = season[(month - 1) % season.count]
        func about(_ amount: Int64) -> Int64 { amount * share / 100 }
        var items = [
            Item(day: 1, amount: 238_000, title: "Paycheck", category: "Salary", type: .income),
            Item(day: 15, amount: 238_000, title: "Paycheck", category: "Salary", type: .income),
            Item(day: 28, amount: 385, title: "Savings interest", category: "Interest", type: .income),
            Item(day: 1, amount: 162_000, title: "Rent", category: "Housing"),
            Item(day: 2, amount: 6_400, title: "Monthly transit pass", category: "Transportation"),
            Item(day: 9, amount: about(8_700), title: "Electricity", category: "Utilities"),
            Item(day: 12, amount: 5_500, title: "Home Internet", category: "Utilities"),
            Item(day: 18, amount: 9_600, title: "Car Insurance", category: "Insurance"),
            Item(day: 24, amount: 1_299, title: "Streaming Plan", category: "Subscriptions"),
            Item(day: 3, amount: about(11_240), title: "Groceries", category: "Groceries"),
            Item(day: 10, amount: about(9_870), title: "Groceries", category: "Groceries"),
            Item(day: 17, amount: about(10_460), title: "Groceries", category: "Groceries"),
            Item(day: 25, amount: about(8_930), title: "Groceries", category: "Groceries"),
            Item(day: 6, amount: about(5_640), title: "Dinner", category: "Restaurants"),
            Item(day: 13, amount: about(2_380), title: "Lunch", category: "Restaurants"),
            Item(day: 21, amount: about(6_120), title: "Dinner", category: "Restaurants"),
            Item(day: 8, amount: about(4_210), title: "Fuel", category: "Fuel"),
            Item(day: 22, amount: about(4_050), title: "Fuel", category: "Fuel"),
            Item(day: 14, amount: about(7_350), title: "Home supplies", category: "Shopping"),
            Item(day: 19, amount: about(3_100), title: "Movie night", category: "Entertainment"),
            Item(day: 26, amount: 58_000, title: "Card payment", category: nil, type: .transfer),
        ]
        switch month {
        case 2: items.append(Item(day: 20, amount: 2_199, title: "Return", category: "Shopping", isRefund: true))
        case 4: items.append(Item(day: 16, amount: 64_000, title: "Design project", category: "Freelance", type: .income))
        case 7: items.append(Item(day: 11, amount: 148_500, title: "Summer trip", category: "Travel"))
        case 9: items.append(Item(day: 5, amount: 32_000, title: "Evening course", category: "Education"))
        case 12: items.append(Item(day: 11, amount: 41_300, title: "Gifts", category: "Shopping"))
        default: break
        }
        return items
    }
}
#endif
