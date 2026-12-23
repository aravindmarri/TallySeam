#if DEBUG
import Foundation
import UIKit

/// Debug-only files that look as if they had just been shared with TallySeam, for the screenshots and UI tests
/// (`--tallyseam-share=<state>` with the demo argument). Everything in them is drawn here and made up. They go through the
/// same hand-over as real ones, in a temporary folder of the demo instead of the App Group.
enum DemoShare: String, CaseIterable {
    /// A receipt, a payment screenshot, a statement and a picture nobody said anything about.
    case several
    /// The same, already seen once: the sheet doesn't open by itself, and the Financial Inbox has them.
    case seen
    case receipt, screenshot, statement, csv
    /// A PDF that needs a password (`demo`).
    case protected
    /// A file that isn't what its name says.
    case damaged

    static let argumentPrefix = "--tallyseam-share="

    static var requested: DemoShare? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix(argumentPrefix) }.flatMap { DemoShare(rawValue: String($0.dropFirst(argumentPrefix.count))) }
    }

    private struct File {
        var name: String
        var kind: SharedFileKind
        var data: Data
    }

    /// A fresh hand-over folder with this state's files.
    @MainActor
    static func handover(_ state: DemoShare?, now: Date, calendar: Calendar) -> ShareHandover? {
        let process = ProcessInfo.processInfo.processIdentifier
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TallySeamScreenshotsShare-\(process)", isDirectory: true)
        let store = ShareHandover(folder: folder)
        store.removeAll()
        guard let state else { return store }
        for (i, file) in files(state, now: now, calendar: calendar).enumerated() {
            let source = FileManager.default.temporaryDirectory.appendingPathComponent("demo-share-\(process)-\(i)")
            defer { try? FileManager.default.removeItem(at: source) }
            guard (try? file.data.write(to: source)) != nil, case .success(let copy) = store.copy(from: source, name: file.name),
                  case .success(var saved) = store.save(copy, as: file.kind, now: now.addingTimeInterval(Double(i - 10) * 30)) else { continue }
            if state == .seen {
                saved.shownAt = now
                store.update(saved)
            }
        }
        return store
    }

    @MainActor
    private static func files(_ state: DemoShare, now: Date, calendar: Calendar) -> [File] {
        let day = DayKey(now, calendar: calendar).adding(days: -1)
        let receipt = File(name: "Fresh Mart receipt.jpg", kind: .receipt, data: jpeg(receiptLines(day)))
        let screenshot = File(name: "IMG_0142.png", kind: .screenshot, data: png(paymentLines(day)))
        let statement = File(name: "Northwind statement.pdf", kind: .statement, data: pdf(statementLines(day)))
        switch state {
        case .several, .seen:
            return [receipt, screenshot, statement, File(name: "IMG_0139.png", kind: .undecided, data: png(paymentLines(day.adding(days: -2))))]
        case .receipt: return [receipt]
        case .screenshot: return [screenshot]
        case .statement: return [statement]
        case .csv: return [File(name: "Northwind export.csv", kind: .statement, data: Data(csv(day).utf8))]
        case .protected: return [File(name: "Protected statement.pdf", kind: .statement, data: pdf(statementLines(day), password: "demo"))]
        case .damaged: return [File(name: "Broken statement.pdf", kind: .statement, data: Data("%PDF-1.7 nothing that can be opened".utf8))]
        }
    }

    // MARK: Made-up content

    private static func slashed(_ day: DayKey) -> String { String(format: "%02d/%02d/%04d", day.month, day.day, day.year) }
    private static func short(_ day: DayKey) -> String { String(format: "%02d/%02d", day.month, day.day) }

    private static func receiptLines(_ day: DayKey) -> [String] {
        ["FRESH MART", "120 Example Street", "", "Date \(slashed(day))  17:42", "", "Whole milk            3.49", "Bread                 2.99",
         "Apples                4.20", "Coffee                9.75", "", "Subtotal             20.43", "Tax                   1.23", "TOTAL              $21.66",
         "", "Thank you"]
    }

    private static func paymentLines(_ day: DayKey) -> [String] {
        ["Northwind Pay", "", "You paid", "$48.20", "to Corner Cafe", "", "Date \(slashed(day))", "Status Completed", "Reference DEMO-2041"]
    }

    private static func statementLines(_ last: DayKey) -> [String] {
        let first = last.adding(days: -29)
        return ["Northwind Everyday Checking", "Account number ending in 5678", "Statement period \(slashed(first)) - \(slashed(last))",
                "Beginning balance $1,000.00", "Ending balance $3,309.51", "Transaction history", "Deposits",
                "\(short(first.adding(days: 1))) EXAMPLE PAYROLL DIRECT DEP 2,500.00", "Withdrawals", "\(short(first.adding(days: 4))) FRESH MART 85.49",
                "\(short(first.adding(days: 12))) CITY UTILITIES 100.00", "\(short(last)) MONTHLY SERVICE FEE 5.00"]
    }

    private static func csv(_ last: DayKey) -> String {
        let rows = [(0, "Corner Cafe", "-12.40"), (3, "Fresh Mart", "-36.15"), (6, "Example Payroll", "2500.00")]
        return (["Date,Description,Amount"] + rows.map { "\(slashed(last.adding(days: -$0.0))),\($0.1),\($0.2)" }).joined(separator: "\n")
    }

    @MainActor
    private static func picture(_ lines: [String], draw: (UIGraphicsImageRenderer, (UIGraphicsImageRendererContext) -> Void) -> Data) -> Data {
        let size = CGSize(width: 390, height: 844)
        return draw(UIGraphicsImageRenderer(size: size)) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for (i, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 32, y: 80 + CGFloat(i) * 34),
                                        withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: line.hasPrefix("$") ? 30 : 17, weight: .medium), .foregroundColor: UIColor.black])
            }
        }
    }

    @MainActor private static func png(_ lines: [String]) -> Data { picture(lines) { $0.pngData(actions: $1) } }
    @MainActor private static func jpeg(_ lines: [String]) -> Data { picture(lines) { $0.jpegData(withCompressionQuality: 0.9, actions: $1) } }

    @MainActor
    private static func pdf(_ lines: [String], password: String? = nil) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        if let password { format.documentInfo = [kCGPDFContextUserPassword as String: password, kCGPDFContextOwnerPassword as String: password] }
        return UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792), format: format).pdfData { context in
            context.beginPage()
            for (i, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 36, y: 36 + CGFloat(i) * 18), withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 10, weight: .regular)])
            }
        }
    }
}
#endif
