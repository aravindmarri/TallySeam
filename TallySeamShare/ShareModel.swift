import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers

/// Takes the shared files one after the other: iOS puts each into a temporary file, which is copied in small pieces, so the
/// extension stays far below its memory limit however large a statement is.
@MainActor
@Observable
final class ShareModel {
    private(set) var intake = ShareIntake(names: [])
    /// true: everything is handed over (or there was nothing to do). false: the person cancelled.
    @ObservationIgnored var onClose: ((Bool) -> Void)?
    @ObservationIgnored private let store: ShareHandover?
    @ObservationIgnored private let cancellation = ShareCancellation()
    @ObservationIgnored private var copying: Task<Void, Never>?
    @ObservationIgnored private var isClosed = false

    init(store: ShareHandover? = .live()) { self.store = store }

    func start(_ providers: [NSItemProvider]) {
        guard copying == nil else { return }
        let names = providers.enumerated().map { i, provider in provider.suggestedName ?? "File \(i + 1)" }
        guard let store else {
            intake = ShareIntake(unavailable: names)
            return
        }
        store.cleanUp(now: .now)
        intake = ShareIntake(names: names, waiting: Set(store.pending(now: .now).map(\.sha256)))
        copying = Task {
            for (i, provider) in providers.enumerated() where i < ShareLimits.maximumFilesPerShare {
                let result = await copy(provider, into: store)
                if isClosed {
                    if case .success(let file) = result { store.discard(file.id) }
                    return
                }
                if let unneeded = intake.finished(i, result) { store.discard(unneeded.id) }
            }
        }
    }

    func choose(_ kind: SharedFileKind, for row: Int) { intake.choose(kind, for: row) }

    func save() {
        guard let store else { return }
        intake.save(to: store, now: .now)
    }

    /// Nothing is kept of what was copied.
    func cancel() {
        guard !isClosed else { return }
        isClosed = true
        cancellation.cancel()
        if let store { intake.discard(from: store) }
        onClose?(false)
    }

    func done() {
        guard !isClosed else { return }
        isClosed = true
        onClose?(true)
    }

    // MARK: One file

    private static let types: [(type: UTType, format: SharedFileFormat)] = [
        (.pdf, .pdf), (.commaSeparatedText, .csv), (.tabSeparatedText, .csv), (.image, .image), (.plainText, .text),
    ]

    private func copy(_ provider: NSItemProvider, into store: ShareHandover) async -> Result<PreparedSharedFile, SharedFileProblem> {
        var found: (identifier: String, format: SharedFileFormat)?
        for (type, format) in Self.types {
            if let identifier = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: type) == true }) {
                found = (identifier, format)
                break
            }
        }
        guard let found else { return .failure(.unsupported) }
        let suggested = provider.suggestedName
        let ending = UTType(found.identifier)?.preferredFilenameExtension
        let cancellation = cancellation
        let result: Result<PreparedSharedFile, SharedFileProblem> = await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: found.identifier) { @Sendable url, _ in
                guard let url else { return continuation.resume(returning: .failure(.unreadable)) }
                // The temporary file is gone once this returns, so it is copied here.
                continuation.resume(returning: store.copy(from: url, name: Self.name(suggested, ending: ending, file: url),
                                                          declared: found.format, cancellation: cancellation))
            }
        }
        guard found.format == .image, case .failure(let problem) = result, [.unreadable, .damaged, .unsupported].contains(problem),
              provider.canLoadObject(ofClass: UIImage.self) else { return result }
        // A screenshot shared straight from its preview can be a picture in memory instead of a file.
        return await copyPicture(provider, name: suggested, into: store) ?? result
    }

    /// Only for a picture without a file: at most about the size of a screen or a photograph, written to a temporary file first.
    private func copyPicture(_ provider: NSItemProvider, name: String?, into store: ShareHandover) async -> Result<PreparedSharedFile, SharedFileProblem>? {
        let cancellation = cancellation
        return await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: UIImage.self) { @Sendable object, _ in
                guard let image = object as? UIImage, image.size.width * image.size.height * image.scale * image.scale <= 13_000_000,
                      let png = image.pngData() else { return continuation.resume(returning: nil) }
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
                defer { try? FileManager.default.removeItem(at: file) }
                do {
                    try png.write(to: file, options: .completeFileProtection)
                } catch {
                    return continuation.resume(returning: nil)
                }
                continuation.resume(returning: store.copy(from: file, name: Self.name(name ?? "Screenshot", ending: "png", file: file),
                                                          declared: .image, cancellation: cancellation))
            }
        }
    }

    /// The name the person knows, with an extension.
    private nonisolated static func name(_ suggested: String?, ending: String?, file: URL) -> String {
        guard let suggested, !suggested.isEmpty else { return file.lastPathComponent }
        let known = ["pdf", "csv", "tsv", "txt", "text", "png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "gif", "webp"]
        if known.contains((suggested as NSString).pathExtension.lowercased()) { return suggested }
        let real = file.pathExtension.isEmpty ? ending ?? "" : file.pathExtension
        return real.isEmpty ? suggested : "\(suggested).\(real)"
    }
}
