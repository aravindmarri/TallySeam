import Foundation
import Observation

/// Runs Check Records away from the main thread and holds what it found. It has no way to change a record.
@MainActor
@Observable
final class CheckRecordsModel {
    enum Phase: Equatable {
        case checking
        case finished(LoanRecordReport)
        case failed
    }

    typealias Check = @Sendable (_ onStep: @Sendable (LoanRecordCheck.Step) -> Void) throws -> LoanRecordReport

    private(set) var phase: Phase = .checking
    /// What the running check is doing.
    private(set) var step: LoanRecordCheck.Step = .reading
    /// Goes up when a check the person is waiting for ends, so its result is read out once.
    private(set) var finishedCount = 0

    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var hasRun = false
    /// The check is often done before its progress could be read, so it stays on screen at least this long.
    @ObservationIgnored private let shortestCheck: Duration

    init(shortestCheck: Duration = .milliseconds(600)) { self.shortestCheck = shortestCheck }

    var report: LoanRecordReport? {
        if case .finished(let r) = phase { r } else { nil }
    }

    /// The first check when the screen opens. Coming back from a record checks again quietly, with the last result still
    /// shown, because something may have been corrected there.
    func appeared(_ check: @escaping Check) async { await run(check, isQuiet: hasRun && phase != .failed) }

    func run(_ check: @escaping Check, isQuiet: Bool = false) async {
        guard !isRunning else { return }
        isRunning = true
        hasRun = true
        defer { isRunning = false }
        if !isQuiet {
            step = .reading
            phase = .checking
        }
        let start = ContinuousClock.now
        let (steps, progress) = AsyncStream.makeStream(of: LoanRecordCheck.Step.self)
        let work = Task.detached(priority: .userInitiated) { () -> Result<LoanRecordReport, any Error> in
            defer { progress.finish() }
            return Result { try check { progress.yield($0) } }
        }
        for await s in steps where !isQuiet { step = s }
        let result = await work.value
        if !isQuiet {
            let left = shortestCheck - (ContinuousClock.now - start)
            if left > .zero { try? await Task.sleep(for: left) }
        }
        switch result {
        case .success(let report): phase = .finished(report)
        case .failure: phase = .failed
        }
        if !isQuiet { finishedCount += 1 }
    }
}

/// The words of Check Records.
enum CheckRecordsText {
    static let readsOnly = "Checking only reads your records. TallySeam never changes, merges or deletes anything here."

    static func headline(_ r: LoanRecordReport) -> String {
        if r.isAllGood { return r.checked.isEmpty ? "Nothing to check yet" : "Everything agrees" }
        let problems = r.problems.count, looks = r.worthALook.count
        if problems == 0 { return looks == 1 ? "1 thing worth a look" : "\(looks) things worth a look" }
        return problems == 1 ? "1 thing to correct" : "\(problems) things to correct"
    }

    static func detail(_ r: LoanRecordReport) -> String {
        if r.checked.isEmpty && r.isAllGood { return "You haven't added a loan, a debt or a purpose, so there was nothing to compare." }
        if r.isAllGood { return "\(checked(r.checked)) checked." }
        if r.problems.isEmpty { return "Nothing contradicts anything else. Some records look alike, and only you know if they are the same." }
        let more = r.worthALook.count
        return more == 0 ? "Some records don't agree with each other."
            : "Some records don't agree with each other, and \(more == 1 ? "1 other is" : "\(more) others are") worth a look."
    }

    /// "2 loans, 5 loan payments and 1 purpose", without what there is none of.
    static func checked(_ c: LoanRecordReport.Counts) -> String {
        func part(_ n: Int, _ one: String, _ many: String) -> String? { n == 0 ? nil : n == 1 ? "1 \(one)" : "\(n) \(many)" }
        let parts = [part(c.loans, "loan", "loans"), part(c.payments, "loan payment", "loan payments"),
                     part(c.debts, "record of money lent or borrowed", "records of money lent or borrowed"), part(c.purposes, "purpose", "purposes")].compactMap { $0 }
        guard parts.count > 1, let last = parts.last else { return parts.first ?? "Nothing" }
        return "\(parts.dropLast().joined(separator: ", ")) and \(last)"
    }

    static func newerVersion(_ count: Int) -> String {
        "\(count == 1 ? "1 entry was" : "\(count) entries were") made by a newer version of TallySeam and couldn't be checked fully. Update TallySeam to check \(count == 1 ? "it" : "them")."
    }

    /// Why a record can't be opened. Nothing leads to an empty screen.
    static func whyItCannotBeOpened(_ record: LoanRecordReference) -> String {
        if record.isFromNewerVersion { return "A newer version of TallySeam made this, so it can't be opened here." }
        switch record.target {
        case .loan: return "This loan no longer exists, so it can't be opened."
        case .debt: return "This record no longer exists, so it can't be opened."
        case .transaction: return "This transaction no longer exists, so it can't be opened."
        }
    }
}
