import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// What to share: usually one achievement; several when a celebration announced more than one.
struct AchievementShareRequest: Identifiable {
    let contents: [AchievementShareContent]
    /// The current streak, offered as an extra line. Off until chosen.
    var streakDays: Int?
    var id: String { contents.map(\.id).joined(separator: ",") }

    init?(_ contents: [AchievementShareContent], streakDays: Int? = nil) {
        guard !contents.isEmpty else { return nil }
        self.contents = contents
        self.streakDays = streakDays
    }
}

extension TallyAchievementCenter {
    /// A share for these achievements, leaving out any that aren't earned. nil when none is.
    func shareRequest(_ ids: [TallyAchievementID]) -> AchievementShareRequest? {
        AchievementShareRequest(ids.compactMap { snapshot?.progress($0) }.compactMap(AchievementShareContent.init), streakDays: streaks?.currentStreak)
    }

    /// A share for the longest streak milestone in the current streak.
    var streakShareRequest: AchievementShareRequest? {
        guard let days = streaks?.currentStreak, let content = AchievementShareContent(streakOf: days) else { return nil }
        return AchievementShareRequest([content])
    }
}

/// The finished picture, handed to the share sheet as a PNG with nothing else in the file.
struct AchievementSharePicture: Transferable, Equatable {
    let image: UIImage
    let png: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { (picture: AchievementSharePicture) in picture.png }
            .suggestedFileName("TallySeam-achievement.png")
    }

    /// Drawn on this iPhone. Exactly the format's pixels, whatever the screen.
    @MainActor
    static func draw(_ content: AchievementShareContent, format: AchievementShareFormat) -> AchievementSharePicture? {
        let renderer = ImageRenderer(content: AchievementShareCard(content: content, format: format))
        renderer.proposedSize = ProposedViewSize(width: CGFloat(format.width), height: CGFloat(format.height))
        renderer.scale = CGFloat(AchievementShareFormat.scale)
        renderer.isOpaque = true
        guard let image = renderer.uiImage, let png = image.pngData() else { return nil }
        return AchievementSharePicture(image: image, png: png)
    }
}

/// The card: forest green, cream lettering, the stitched T and a coral seam. It has colours and sizes of its own, so it
/// looks the same whatever the phone's appearance, text size or contrast.
struct AchievementShareCard: View {
    let content: AchievementShareContent
    let format: AchievementShareFormat

    private static let forest = Color(red: 23 / 255, green: 78 / 255, blue: 67 / 255)
    private static let deep = Color(red: 14 / 255, green: 54 / 255, blue: 46 / 255)
    private static let coral = Color(red: 240 / 255, green: 150 / 255, blue: 118 / 255)
    private static let cream = Theme.cream

    private var medalSize: CGFloat {
        switch format {
        // The streak needs the room on the shortest card.
        case .square: 98 - 18 * extraLines
        case .portrait: 146 - 12 * extraLines
        case .story: 172
        }
    }

    private var extraLines: CGFloat { (content.streakLine == nil ? 0 : 1) + (content.nameLine == nil ? 0 : 1) }

    private var isTall: Bool { format == .story }

    var body: some View {
        inside
            .frame(width: CGFloat(format.width), height: CGFloat(format.height))
            .background(LinearGradient(colors: [Self.forest, Self.deep], startPoint: .top, endPoint: .bottom))
            .overlay {
                SeamStitch(color: Self.coral.opacity(0.85), cornerRadius: 30, inset: 13, lineWidth: 1.8, dash: 8, gap: 8)
            }
            .foregroundStyle(Self.cream)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .large)
            .environment(\.legibilityWeight, .regular)
            .environment(\.layoutDirection, .leftToRight)
            .multilineTextAlignment(.center)
    }

    /// The words and the medal with their margins. No taller than the card for any achievement
    /// (`AchievementShareTests`).
    var inside: some View {
        VStack(spacing: 0) {
            brand
            Spacer(minLength: 6)
            medal
            Spacer(minLength: 6)
            words
            Spacer(minLength: 6)
            footer
        }
        .padding(.horizontal, 34)
        // A story keeps clear of the bars that apps draw over its top and bottom.
        .padding(.vertical, isTall ? 70 : 27)
        .frame(width: CGFloat(format.width))
    }

    private var brand: some View {
        HStack(spacing: 8) {
            StitchedTMark(bar: 1, stem: 1, barSeam: 1, stemSeam: 1, seamColor: Self.forest, width: isTall ? 24 : 18)
            Text(AchievementShareContent.brand).font(.system(size: isTall ? 22 : 17, weight: .bold, design: .rounded))
        }
    }

    private var medal: some View {
        TallyMedalView(artwork: content.artwork, state: .earned, size: medalSize)
            .padding(medalSize * 0.13)
            .background(Circle().fill(Self.cream.opacity(0.12)))
    }

    private var words: some View {
        VStack(spacing: isTall ? 10 : 6) {
            Text(AchievementShareContent.eyebrow.uppercased())
                .font(.system(size: isTall ? 13 : 11, weight: .bold)).tracking(1.6)
                .foregroundStyle(Self.coral)
            Text(content.title)
                .font(.system(size: isTall ? 34 : 26, weight: .bold, design: .rounded))
                .lineLimit(2).minimumScaleFactor(0.7)
            Text(content.message)
                .font(.system(size: isTall ? 18 : 14.5, weight: .medium))
                .opacity(0.92)
                .fixedSize(horizontal: false, vertical: true)
            if let streak = content.streakLine {
                Label(streak, systemImage: "flame.fill")
                    .font(.system(size: isTall ? 16 : 13, weight: .semibold))
                    .foregroundStyle(Self.deep)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Self.cream, in: Capsule())
                    .padding(.top, 2)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: isTall ? 6 : 3) {
            if let name = content.nameLine {
                Text(name).font(.system(size: isTall ? 17 : 13, weight: .semibold))
                    .lineLimit(2).minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(AchievementShareContent.tagline).font(.system(size: isTall ? 15 : 12, weight: .medium)).opacity(0.9)
            Text([AchievementShareContent.credit, AppLinks.appStore].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: isTall ? 12.5 : 10.5, weight: .semibold)).opacity(0.9)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

/// Choose a size, see the exact picture, then share it with the system sheet. Nothing is shared by opening this.
struct AchievementShareView: View {
    @Environment(\.dismiss) private var dismiss
    let request: AchievementShareRequest
    @State private var selection = 0
    @State private var format: AchievementShareFormat = .square
    @State private var showsStreak = false
    @State private var name = SharingName()
    @State private var picture: AchievementSharePicture?

    private struct Drawing: Equatable {
        var content: AchievementShareContent
        var format: AchievementShareFormat
    }

    private var content: AchievementShareContent {
        let chosen = request.contents[min(selection, request.contents.count - 1)]
        return (showsStreak ? chosen.withStreak(request.streakDays) : chosen).withName(name.value)
    }

    private var drawing: Drawing { Drawing(content: content, format: format) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.spacing) {
                    Picker("Size", selection: $format) {
                        ForEach(AchievementShareFormat.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("achievement.share.format")
                    preview
                    options
                    Text("This picture is all that is shared, with a short caption you can change. Your name is on it only while Include My Name is on. It never includes amounts, merchants, accounts or anything you recorded. Nothing leaves this iPhone until you choose where to send it.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .readableWidth()
            .brandScreen()
            .navigationTitle("Share Achievement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .safeAreaInset(edge: .bottom) { shareBar }
            // Drawn when a choice changes, never while the screen redraws.
            .task(id: drawing) { picture = AchievementSharePicture.draw(drawing.content, format: drawing.format) }
        }
    }

    private var preview: some View {
        let ratio = CGFloat(format.width) / CGFloat(format.height)
        return Group {
            if let picture {
                Image(uiImage: picture.image).resizable()
            } else {
                Theme.surfaceSelected
            }
        }
        .aspectRatio(ratio, contentMode: .fit)
        .frame(maxHeight: 420)
        .clipShape(.tally(Radius.card))
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.pictureDescription)
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("achievement.share.preview")
    }

    private var options: some View {
        let offersStreak = (request.streakDays ?? 0) >= 2
        return VStack(alignment: .leading, spacing: 8) {
            if request.contents.count > 1 {
                AdaptiveRow {
                    Text("Achievement").accessibilityHidden(true)
                } trailing: {
                    Picker("Achievement", selection: $selection) {
                        ForEach(Array(request.contents.enumerated()), id: \.offset) { i, c in Text(c.title).tag(i) }
                    }
                }
            }
            if offersStreak {
                Toggle("Add My Current Streak", isOn: $showsStreak)
                    .accessibilityIdentifier("achievement.share.streak")
            }
            SharingNameRows(name: $name)
        }
        .card()
    }

    private var shareBar: some View {
        BottomActionBar {
            if let picture {
                ShareLink(item: picture, subject: Text(content.title), message: Text(content.caption),
                          preview: SharePreview(content.title, image: Image(uiImage: picture.image))) {
                    SaveButtonLabel(title: "Share Achievement", isActive: true)
                }
                .buttonStyle(PressFeedbackStyle())
                .accessibilityIdentifier("achievement.share.send")
            } else {
                SaveButtonLabel(title: "Preparing…", isActive: false)
            }
        } secondary: { EmptyView() }
    }
}

extension View {
    /// Shows the preview for a share someone asked for.
    func achievementShare(_ request: Binding<AchievementShareRequest?>) -> some View {
        sheet(item: request) { AchievementShareView(request: $0) }
    }
}

/// The share button beside an earned achievement in a list.
struct AchievementShareIconButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "square.and.arrow.up").font(.body)
                .foregroundStyle(Theme.brand)
                .frame(minWidth: Theme.minTapTarget, minHeight: Theme.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackStyle())
        .accessibilityLabel("Share Achievement, \(name)")
    }
}
