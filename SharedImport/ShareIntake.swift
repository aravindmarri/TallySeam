import Foundation

/// The state of the small screen shown by "Share > TallySeam": one row for each file, from copying to saved. Kept apart
/// from the screen so its rules can be tested. It never opens TallySeam's records and never records anything.
struct ShareIntake: Sendable {
    enum Phase: Equatable, Sendable { case copying, choosing, saved }

    enum State: Equatable, Sendable {
        case copying
        case ready(PreparedSharedFile)
        case saved
        case problem(SharedFileProblem)
    }

    struct Row: Identifiable, Equatable, Sendable {
        let id: Int
        var name: String
        var kind = SharedFileKind.undecided
        var state = State.copying

        /// The kinds to choose from, while there is a choice to make.
        var choices: [SharedFileKind] {
            guard case .ready(let file) = state, file.format.kinds.count > 1 else { return [] }
            return file.format.kinds
        }

        var byteCount: Int? {
            guard case .ready(let file) = state else { return nil }
            return file.byteCount
        }
    }

    private(set) var rows: [Row]
    private(set) var isSaved = false
    /// Fingerprints of the files already waiting in TallySeam.
    private let waiting: Set<String>

    /// `names`: what the sharing app calls each file, in order.
    init(names: [String], waiting: Set<String> = []) {
        self.waiting = waiting
        rows = names.enumerated().map { i, name in
            Row(id: i, name: name, state: i < ShareLimits.maximumFilesPerShare ? .copying : .problem(.tooManyFiles))
        }
    }

    /// Nothing can be taken at all.
    init(unavailable names: [String]) {
        waiting = []
        rows = names.enumerated().map { Row(id: $0, name: $1, state: .problem(.unavailable)) }
    }

    var phase: Phase {
        if isSaved { return .saved }
        return rows.contains { $0.state == .copying } ? .copying : .choosing
    }

    var ready: [PreparedSharedFile] {
        rows.compactMap { row in if case .ready(let file) = row.state { return file } else { return nil } }
    }
    var canSave: Bool { phase == .choosing && !ready.isEmpty }
    var savedCount: Int { rows.filter { $0.state == .saved }.count }

    /// What happened to one file. Returns a copy that isn't needed, to be deleted: the same file is here twice, or it already
    /// waits in TallySeam.
    mutating func finished(_ row: Int, _ result: Result<PreparedSharedFile, SharedFileProblem>) -> PreparedSharedFile? {
        guard rows.indices.contains(row), rows[row].state == .copying else { return try? result.get() }
        switch result {
        case .failure(let problem):
            rows[row].state = .problem(problem)
            return nil
        case .success(let file):
            rows[row].name = file.name
            if waiting.contains(file.sha256) { rows[row].state = .problem(.alreadyWaiting); return file }
            if ready.contains(where: { $0.sha256 == file.sha256 }) { rows[row].state = .problem(.sameAsAnother); return file }
            rows[row].kind = file.suggestedKind
            rows[row].state = .ready(file)
            return nil
        }
    }

    mutating func choose(_ kind: SharedFileKind, for row: Int) {
        guard rows.indices.contains(row), rows[row].choices.contains(kind) else { return }
        rows[row].kind = kind
    }

    /// Hands every finished copy over. A file that can't be saved says why and leaves nothing behind.
    mutating func save(to store: ShareHandover, now: Date) {
        guard canSave else { return }
        for i in rows.indices {
            guard case .ready(let file) = rows[i].state else { continue }
            switch store.save(file, as: rows[i].kind, now: now) {
            case .success: rows[i].state = .saved
            case .failure(let problem):
                store.discard(file.id)
                rows[i].state = .problem(problem)
            }
        }
        isSaved = true
    }

    /// Cancel: nothing is kept of what was copied so far.
    func discard(from store: ShareHandover) { for file in ready { store.discard(file.id) } }

    /// The line at the top once it is done. Never says more than what happened.
    var outcome: (title: String, detail: String) {
        let problems = rows.count - savedCount
        if savedCount == 0 {
            let harmless = !rows.isEmpty && rows.allSatisfy { if case .problem(let p) = $0.state { return p.isHarmless } else { return false } }
            return harmless ? ("Already in TallySeam", "Open TallySeam to review what is waiting.")
                : ("Nothing was saved", "See below what happened to each file.")
        }
        let isOne = savedCount == 1
        let title = isOne ? "Saved for TallySeam" : "\(savedCount) files saved for TallySeam"
        let next = isOne ? "Open TallySeam to review it. Nothing is recorded until you do."
            : "Open TallySeam to review them. Nothing is recorded until you do."
        guard problems > 0 else { return (title, next) }
        return (title, next + (problems == 1 ? " 1 file wasn't added." : " \(problems) files weren't added."))
    }
}
