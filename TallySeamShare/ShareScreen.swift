import SwiftUI
import UIKit

/// The colors of TallySeam's own screens (TallySeam/Utilities/Theme.swift), for the few this screen needs.
private enum ShareStyle {
    static let brand = pair(light: (23, 78, 67), dark: (135, 221, 194), lightHigh: (12, 58, 49), darkHigh: (166, 238, 214))
    static let background = pair(light: (250, 246, 237), dark: (13, 25, 22))
    static let surface = pair(light: (255, 253, 250), dark: (22, 43, 38))
    static let text = pair(light: (28, 51, 46), dark: (246, 242, 232), lightHigh: (10, 26, 22), darkHigh: (255, 255, 255))
    static let secondary = pair(light: (80, 102, 95), dark: (193, 206, 199), lightHigh: (52, 72, 66), darkHigh: (222, 232, 227))
    static let warning = pair(light: (138, 84, 0), dark: (240, 184, 96), lightHigh: (106, 62, 0), darkHigh: (255, 208, 134))

    private typealias RGB = (CGFloat, CGFloat, CGFloat)

    /// The last two are for Increase Contrast, as in the app.
    private static func pair(light: RGB, dark: RGB, lightHigh: RGB? = nil, darkHigh: RGB? = nil) -> Color {
        Color(uiColor: UIColor { traits in
            let isHigh = traits.accessibilityContrast == .high
            let c = traits.userInterfaceStyle == .dark ? (isHigh ? darkHigh ?? dark : dark) : (isHigh ? lightHigh ?? light : light)
            return UIColor(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: 1)
        })
    }
}

/// One row for each file, a choice where it is needed, and Save. Afterwards, what happened to each file.
struct ShareScreen: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: ShareModel

    private var intake: ShareIntake { model.intake }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    headline
                    Section { ForEach(intake.rows) { row in fileRow(row) } } footer: { footer }
                }
                .listRowBackground(ShareStyle.surface)
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: intake.phase)
            .scrollContentBackground(.hidden)
            .background(ShareStyle.background)
            .foregroundStyle(ShareStyle.text)
            .navigationTitle("TallySeam")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !intake.isSaved {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { model.cancel() }.accessibilityIdentifier("share.cancel")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if intake.isSaved || (intake.phase == .choosing && !intake.canSave) {
                        Button("Done") { model.done() }.accessibilityIdentifier("share.done")
                    } else {
                        Button("Save") { model.save() }.disabled(!intake.canSave).accessibilityIdentifier("share.save")
                    }
                }
            }
        }
        .tint(ShareStyle.brand)
        // The copy is done or everything is saved. A choice to make is read as VoiceOver gets to it.
        .onChange(of: intake.phase) { _, phase in
            if phase != .copying && !intake.canSave { AccessibilityNotification.Announcement("\(intake.outcome.title). \(intake.outcome.detail)").post() }
        }
    }

    // MARK: Parts

    private var headline: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                if intake.phase == .copying {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Copying on this iPhone…").font(.headline)
                    }
                } else if intake.phase == .choosing && intake.canSave {
                    Text(intake.rows.contains { !$0.choices.isEmpty } ? "What are you sharing?" : "Save for TallySeam?").font(.headline)
                    Text("TallySeam opens each file in the right place when you review it.").font(.subheadline).foregroundStyle(ShareStyle.secondary)
                } else {
                    let outcome = intake.outcome
                    Label(outcome.title, systemImage: intake.savedCount > 0 ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .font(.headline)
                        .foregroundStyle(intake.savedCount > 0 ? ShareStyle.brand : ShareStyle.text)
                    Text(outcome.detail).font(.subheadline).foregroundStyle(ShareStyle.secondary)
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("share.headline")
        }
    }

    private var footer: some View {
        Text("Files wait protected on this iPhone, for up to 7 days. Nothing is read or recorded until you review it in TallySeam.")
            // The system's own grey is only 3.3:1 on the cream.
            .foregroundStyle(ShareStyle.secondary)
    }

    private func fileRow(_ row: ShareIntake.Row) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol(row)).font(.title3).foregroundStyle(ShareStyle.brand).frame(minWidth: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.name).lineLimit(2).truncationMode(.middle)
                    status(row)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if !row.choices.isEmpty {
                Picker("This is", selection: Binding(get: { row.kind }, set: { model.choose($0, for: row.id) })) {
                    ForEach(row.choices, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
                .accessibilityIdentifier("share.kind.\(row.id)")
            }
        }
        .padding(.vertical, 2)
    }

    private func symbol(_ row: ShareIntake.Row) -> String {
        if case .problem = row.state { return "doc.badge.ellipsis" }
        return row.state == .copying ? "doc" : row.kind.systemImage
    }

    @ViewBuilder
    private func status(_ row: ShareIntake.Row) -> some View {
        switch row.state {
        case .copying:
            Text("Copying…").font(.caption).foregroundStyle(ShareStyle.secondary)
        case .ready(let file):
            Text([file.format.title, ByteCountFormatter.string(fromByteCount: Int64(file.byteCount), countStyle: .file),
                  row.choices.isEmpty ? row.kind.title : nil].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(ShareStyle.secondary)
        case .saved:
            Label("Saved · \(row.kind.title)", systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(ShareStyle.brand)
        case .problem(let problem):
            Label(problem.title, systemImage: problem.isHarmless ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.caption.weight(.semibold)).foregroundStyle(problem.isHarmless ? ShareStyle.secondary : ShareStyle.warning)
            Text(problem.message).font(.caption).foregroundStyle(ShareStyle.secondary)
        }
    }
}
