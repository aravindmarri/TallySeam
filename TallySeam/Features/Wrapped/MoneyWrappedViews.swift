import SwiftData
import SwiftUI
import UIKit

// Money Wrapped (Momentum Phase 17): a short, animated story of a week, a month or the year so far, from the user's
// own records (`MoneyWrappedService`). The look is TallySeam's own: teal, with stitched "seam" lines that drift
// slowly behind the story and stand still with Reduce Motion. Sharing makes an image the user previews first; it
// holds habits only unless the user adds amounts or the top category.

private extension Int64 {
    func money(_ code: String) -> String { CurrencyMath.format(self, currencyCode: code) }
}

// MARK: Entry from Reports

struct WrappedEntryCard: View {
    var body: some View {
        NavigationLink { MoneyWrappedView() } label: {
            HStack(spacing: 12) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.title2)
                    .foregroundStyle(Theme.brand)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Money Wrapped").font(.headline)
                    Text("Your week, month or year as a short story").font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.forward").foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
            }
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Choosing a story

struct MoneyWrappedView: View {
    @Environment(AppContainer.self) private var app
    @Query private var transactions: [MoneyTransaction]
    @Query private var categories: [SpendingCategory]
    @Query private var reviews: [DailyFinancialReview]
    @Query private var contributions: [GoalContribution]
    @Query private var goals: [SavingsGoal]
    @Query private var settings: [AppSettings]
    @Query private var splitShares: [TransactionSplit]
    @Query private var splitLedger: [SplitLedgerEntry]
    @ReportingLedger private var reportingLedger
    @State private var playing: ReviewStoryRoute?

    private var calendar: Calendar { WrappedLoader.weekCalendar(app.finance.calendar, settings: settings.first) }

    private var input: WrappedInput {
        WrappedInput(
            records: LedgerReporting.reportingRecords(SplitMath.personalRecords(transactions.map(\.record), splits: splitShares.map(\.value), ledger: splitLedger.map(\.value)), ledger: reportingLedger),
            categoryNames: Dictionary(categories.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
            reviewedDays: Set(reviews.filter { $0.firstReviewedAt != nil }.compactMap { DayKey(string: $0.dayKey) }),
            contributions: contributions.map(\.record),
            goalCurrencies: Dictionary(goals.map { ($0.id, $0.currencyCode) }, uniquingKeysWith: { a, _ in a }),
            currencyCode: settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode,
            now: .now, calendar: calendar)
    }

    /// A figure from a part of the records would be wrong.
    private var cannotRead: Bool {
        RecordsRead.failed(_transactions.fetchError, _splitShares.fetchError, _splitLedger.fetchError, $reportingLedger)
    }

    var body: some View {
        let input = self.input
        BrandList {
            Section {
                ForEach(WrappedPeriod.allCases) { period in
                    let story = MoneyWrappedService.story(period, input: input)
                    Button { playing = ReviewStoryRoute(period: period) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "play.circle.fill").font(.title).foregroundStyle(Theme.brand).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(period == .month ? "Monthly Review" : period.title).font(.headline)
                                Text(MoneyWrappedService.title(story, calendar: calendar)).font(.subheadline).foregroundStyle(Theme.textSecondary)
                                Text(story.hasData ? "\(story.entryCount) \(story.entryCount == 1 ? "entry" : "entries")" : "Nothing recorded yet")
                                    .font(.footnote).foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    .foregroundStyle(Theme.textPrimary)
                    .disabled(!story.hasData)
                    .accessibilityHint(story.hasData ? "Opens the story" : "")
                    .accessibilityIdentifier("wrapped.\(period.rawValue)")
                }
            } footer: {
                Text("Every figure comes from what you recorded, in \(input.currencyCode). Entries in other currencies are counted but not added. Nothing leaves this iPhone unless you share a card.")
            }
        }
        .brandScreen()
        .unavailable(when: cannotRead)
        .navigationTitle("Money Wrapped")
        .fullScreenCover(item: $playing) { ReviewStoryView(period: $0.period) }
    }
}

// MARK: The story

/// A finished week, a finished month or the year so far, one page at a time. The same screen from Reports, an invitation
/// or a reminder. Nothing moves on by itself, and amounts hidden on Home are hidden here.
struct ReviewStoryView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DisplayPrivacy.hideIncomeKey) private var hidesIncome = false
    @AppStorage(DisplayPrivacy.hideNetWorthKey) private var hidesNetWorth = false
    @State private var content: Content?
    @State private var hasFailed = false
    let period: WrappedPeriod

    private struct Content {
        var story: WrappedStory
        var month: MonthlyReview?
        var calendar: Calendar
    }

    init(period: WrappedPeriod) { self.period = period }

    var body: some View {
        Group {
            if let content, content.story.hasData {
                WrappedStoryView(story: content.story, slides: slides(content), calendar: content.calendar)
            } else {
                NavigationStack {
                    Group {
                        if content != nil || hasFailed {
                            ContentUnavailableView(hasFailed ? "Couldn't Open the Review" : "Nothing to Look Back On Yet", systemImage: "sparkles.rectangle.stack",
                                                   description: Text(hasFailed ? "Nothing you recorded was changed. Please try again." : "A story needs a few entries first."))
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .brandScreen()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
                }
            }
        }
        .onAppear(perform: load)
    }

    private func slides(_ content: Content) -> [WrappedSlide] {
        let privacy = WrappedPrivacy(hidesIncome: hidesIncome, hidesNetWorth: hidesNetWorth)
        if let month = content.month { return WrappedSlides.make(month, calendar: content.calendar, privacy: privacy) }
        return WrappedSlides.make(content.story, calendar: content.calendar, privacy: privacy)
    }

    /// Read once, so the pages don't change under the reader's thumb.
    private func load() {
        guard content == nil else { return }
        let context = app.persistence.context
        let base = app.finance.calendar
        let now = Date.now
        do {
            var loaded: Content
            if period == .month {
                let review = try WrappedLoader.monthlyReview(context: context, achievements: app.achievements.store, now: now, calendar: base)
                loaded = Content(story: review.story, month: review, calendar: base)
            } else {
                loaded = Content(story: MoneyWrappedService.story(period, input: try WrappedLoader.input(context: context, now: now, calendar: base)), calendar: base)
            }
            loaded.calendar = WrappedLoader.weekCalendar(base, settings: WrappedLoader.appSettings(context))
            content = loaded
            app.engagement.didOpenStory(period, start: DayKey(loaded.story.range.start, calendar: loaded.calendar), now: now)
        } catch {
            hasFailed = true
        }
    }
}

struct WrappedStoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let story: WrappedStory
    let slides: [WrappedSlide]
    let calendar: Calendar
    @State private var page = 0
    @State private var sharing = false

    init(story: WrappedStory, slides: [WrappedSlide], calendar: Calendar) {
        self.story = story
        self.slides = slides
        self.calendar = calendar
    }

    var body: some View {
        ZStack {
            SeamBackground(animated: !reduceMotion)
                .ignoresSafeArea()
            TabView(selection: $page) {
                ForEach(slides) { slide in
                    WrappedSlideView(slide: slide, code: story.currencyCode, isCurrent: page == slide.id,
                                     shareTitle: slide.id == slides.count - 1 ? shareTitle : nil, share: { sharing = true })
                        .tag(slide.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .sensoryFeedback(.selection, trigger: page)
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.title).symbolRenderingMode(.hierarchical).foregroundStyle(.white)
                    .frame(minWidth: Theme.minTapTarget, minHeight: Theme.minTapTarget)
                    .contentShape(Rectangle())
            }
            .padding(12)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("story.close")
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $sharing) {
            WrappedShareView(story: story, calendar: calendar)
        }
    }

    private var shareTitle: String { story.period == .month ? "Share My Progress" : "Share a Card" }
}

/// One page. It is centred while it fits and scrolls when the text is large or the breakdown long.
struct WrappedSlideView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .largeTitle) private var headlineSize: CGFloat = 40
    let slide: WrappedSlide
    let code: String
    let isCurrent: Bool
    /// The last page has a button to share; nil on every other.
    let shareTitle: String?
    let share: () -> Void
    @State private var shown: Int64 = 0
    @State private var appeared = false

    init(slide: WrappedSlide, code: String, isCurrent: Bool, shareTitle: String?, share: @escaping () -> Void) {
        self.slide = slide
        self.code = code
        self.isCurrent = isCurrent
        self.shareTitle = shareTitle
        self.share = share
    }

    var body: some View {
        GeometryReader { space in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    words
                    if !slide.rows.isEmpty { breakdown }
                    if let shareTitle { shareButton(shareTitle) }
                }
                .padding(.horizontal, 28)
                // Clear of the close button above and the page dots below.
                .padding(.top, 72)
                .padding(.bottom, 64)
                .frame(maxWidth: 640, minHeight: space.size.height, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.automatic)
        }
        // Large text scrolls, so it ends above the page dots instead of passing behind them.
        .padding(.bottom, dynamicTypeSize.isAccessibilitySize ? Theme.minTapTarget : 0)
        .opacity(appeared || reduceMotion ? 1 : 0)
        .offset(y: appeared || reduceMotion ? 0 : 24)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("story.page.\(slide.id)")
        .onChange(of: isCurrent, initial: true) { _, current in
            guard current else { return }
            if reduceMotion {
                appeared = true
                shown = slide.amount ?? 0
            } else {
                withMotion(.achievement) { appeared = true }
                if let amount = slide.amount {
                    shown = 0
                    withMotion(.story) { shown = amount }
                }
            }
        }
        // Shown again after being hidden: the amount itself, not a count from zero.
        .onChange(of: slide.amount) { _, amount in shown = amount ?? 0 }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: slide.symbol)
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.white)
                .symbolEffect(.bounce, value: appeared && !reduceMotion)
                .accessibilityHidden(true)
            Text(slide.eyebrow).font(.title3.weight(.medium)).foregroundStyle(.white.opacity(0.85))
            Group {
                if let amount = slide.amount {
                    Text(shown.money(code))
                        .contentTransition(.numericText(value: Double(shown)))
                        .accessibilityLabel(amount.money(code))
                        .lineLimit(1)
                } else {
                    Text(slide.headline).accessibilityLabel(slide.spokenHeadline).lineLimit(slide.rows.isEmpty ? 4 : 2)
                }
            }
            .font(.system(size: min(headlineSize, 64), weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .minimumScaleFactor(0.4)
            ForEach(slide.detail, id: \.self) { line in
                Text(line).font(.title3).foregroundStyle(.white.opacity(0.92)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var breakdown: some View {
        VStack(alignment: .leading, spacing: 14) {
            // By position: two goals or categories can have the same name.
            ForEach(Array(slide.rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 6) {
                    if dynamicTypeSize.isAccessibilitySize {
                        Text(row.name).font(.headline)
                        Text(row.value).font(.body.monospacedDigit()).foregroundStyle(.white.opacity(0.92))
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(row.name).font(.headline).lineLimit(2)
                            Spacer(minLength: 0)
                            Text(row.value).font(.body.monospacedDigit()).foregroundStyle(.white.opacity(0.92)).layoutPriority(1)
                        }
                    }
                    if let share = row.share { bar(share) }
                }
                .foregroundStyle(.white)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.name)
                .accessibilityValue(row.spokenValue ?? row.value)
            }
        }
        .padding(16)
        .background(.black.opacity(0.22), in: .tally(Radius.card))
    }

    private func bar(_ share: Double) -> some View {
        GeometryReader { space in
            Capsule().fill(.white.opacity(0.22))
                .overlay(alignment: .leading) { Capsule().fill(Theme.cream).frame(width: max(4, space.size.width * min(1, max(0, share)))) }
        }
        .frame(height: 6)
    }

    private func shareButton(_ title: String) -> some View {
        Button(action: share) {
            Label(title, systemImage: "square.and.arrow.up")
        }
        .buttonStyle(.tally(.onPanel))
        .padding(.top, 8)
        .accessibilityIdentifier("story.share")
    }

}

/// Stitched seam lines drifting across the forest green of Home's summary. Original to TallySeam; still when `animated` is
/// false.
struct SeamBackground: View {
    /// Dark in light and dark mode alike, because everything on it is white. The brand colour itself is a pale green in
    /// dark mode, where white text can't be read.
    static let colors = [Theme.heroStart, Theme.brandDeep]
    let animated: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !animated)) { context in
            let t = animated ? context.date.timeIntervalSinceReferenceDate : 0
            Canvas { g, size in
                g.fill(Path(CGRect(origin: .zero, size: size)),
                       with: .linearGradient(Gradient(colors: Self.colors),
                                             startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                let spacing: CGFloat = 46
                let drift = CGFloat(t.truncatingRemainder(dividingBy: 60) / 60) * spacing
                var x = -size.height + drift
                var index = 0
                while x < size.width + spacing {
                    var p = Path()
                    p.move(to: CGPoint(x: x, y: size.height))
                    p.addLine(to: CGPoint(x: x + size.height, y: 0))
                    let alpha = index % 3 == 0 ? 0.22 : 0.09
                    g.stroke(p, with: .color(.white.opacity(alpha)), style: StrokeStyle(lineWidth: index % 3 == 0 ? 2 : 1, dash: [10, 7]))
                    x += spacing
                    index += 1
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Sharing

struct WrappedShareView: View {
    @Environment(\.dismiss) private var dismiss
    let story: WrappedStory
    let calendar: Calendar
    @State private var options = MoneyWrappedService.ShareOptions(name: SharingName().value)
    @State private var name = SharingName()

    private var title: String { MoneyWrappedService.title(story, calendar: calendar) }
    private var lines: [String] {
        MoneyWrappedService.shareLines(story, options: options) { CurrencyMath.format($0, currencyCode: $1) }
    }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    WrappedShareCardView(title: title, lines: lines, attribution: SharingAttribution.sharedBy(options.name))
                        .frame(height: 420)
                        .clipShape(.tally(Radius.panel))
                        .listRowInsets(EdgeInsets())
                } footer: {
                    Text("This is exactly what you'll share. Merchants, notes, accounts and transactions are never on it.")
                }
                Section("Add to the Card") {
                    Toggle("Amounts", isOn: $options.includeAmounts)
                    Toggle("Top Category", isOn: $options.includeTopCategory)
                    SharingNameRows(name: $name)
                }
            }
            .onChange(of: name) { _, new in options.name = new.value }
            .navigationTitle("Share a Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if let image = render() {
                        ShareLink(item: image, preview: SharePreview("Money Wrapped: \(title)", image: image)) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
        }
    }

    @MainActor
    private func render() -> Image? {
        let renderer = ImageRenderer(content: WrappedShareCardView(title: title, lines: lines, attribution: SharingAttribution.sharedBy(options.name)).frame(width: 360, height: 450))
        renderer.scale = 3
        return renderer.uiImage.map { Image(uiImage: $0) }
    }
}

struct WrappedShareCardView: View {
    let title: String
    let lines: [String]
    var attribution: String?

    var body: some View {
        ZStack(alignment: .topLeading) {
            SeamBackground(animated: false)
            VStack(alignment: .leading, spacing: 10) {
                Label("Money Wrapped", systemImage: "sparkles").font(.headline).foregroundStyle(.white.opacity(0.85))
                Text(title).font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(.white).minimumScaleFactor(0.6)
                Spacer(minLength: 6)
                ForEach(lines, id: \.self) { line in
                    Label(line, systemImage: "checkmark.circle.fill")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.white)
                }
                Spacer(minLength: 6)
                if let attribution {
                    Text(attribution).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.75)
                }
                Text("Kept with TallySeam, offline and private").font(.caption).foregroundStyle(.white.opacity(0.75))
            }
            .padding(24)
        }
        .environment(\.colorScheme, .dark)
    }
}
