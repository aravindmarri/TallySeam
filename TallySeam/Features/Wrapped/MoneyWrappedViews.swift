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
                    Text("Your week, month or year as a short story").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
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
    @State private var playing: WrappedStory?

    private var calendar: Calendar { app.finance.calendar }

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

    var body: some View {
        let input = self.input
        List {
            Section {
                ForEach(WrappedPeriod.allCases) { period in
                    let story = MoneyWrappedService.story(period, input: input)
                    Button { playing = story } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "play.circle.fill").font(.title).foregroundStyle(Theme.brand).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(period.title).font(.headline)
                                Text(MoneyWrappedService.title(story, calendar: calendar)).font(.subheadline).foregroundStyle(.secondary)
                                Text(story.hasData ? "\(story.entryCount) \(story.entryCount == 1 ? "entry" : "entries")" : "Nothing recorded yet")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                    .disabled(!story.hasData)
                    .accessibilityHint(story.hasData ? "Plays the story" : "")
                }
            } footer: {
                Text("Every figure comes from what you recorded, in \(input.currencyCode). Entries in other currencies are counted but not added. Nothing leaves this iPhone unless you share a card.")
            }
        }
        .brandScreen()
        .navigationTitle("Money Wrapped")
        .fullScreenCover(item: $playing) { story in
            WrappedStoryView(story: story, calendar: calendar)
        }
    }
}

extension WrappedStory: Identifiable {
    var id: String { "\(period.rawValue)-\(range.start.timeIntervalSince1970)" }
}

// MARK: The story

struct WrappedSlide: Identifiable {
    let id: Int
    let symbol: String
    let eyebrow: String
    let headline: String
    let detail: [String]
    /// An amount that counts up when the slide appears.
    let amount: Int64?
}

enum WrappedSlides {
    static func make(_ s: WrappedStory, calendar: Calendar) -> [WrappedSlide] {
        let code = s.currencyCode
        var slides: [WrappedSlide] = []
        func add(_ symbol: String, _ eyebrow: String, _ headline: String, _ detail: [String], amount: Int64? = nil) {
            slides.append(WrappedSlide(id: slides.count, symbol: symbol, eyebrow: eyebrow, headline: headline, detail: detail, amount: amount))
        }
        add("sparkles", MoneyWrappedService.title(s, calendar: calendar), "Your Money Wrapped",
            ["\(s.entryCount) \(s.entryCount == 1 ? "entry" : "entries") on \(s.activeDays) of \(s.elapsedDays) days."])
        if s.spentMinorUnits > 0 || s.incomeMinorUnits > 0 {
            var detail: [String] = []
            if let change = s.spendingChangePercent {
                detail.append(change == 0 ? "About the same as the \(s.period == .year ? "same time last year" : "one before")."
                              : "\(abs(change))% \(change < 0 ? "less" : "more") than the \(s.period == .year ? "same time last year" : "one before").")
            }
            if s.incomeMinorUnits > 0 {
                detail.append("Income \(s.incomeMinorUnits.money(code)). Cash flow \(s.netMinorUnits.money(code)), which isn't a bank balance.")
            }
            if s.otherCurrencyEntries > 0 {
                detail.append("Plus \(s.otherCurrencyEntries) \(s.otherCurrencyEntries == 1 ? "entry" : "entries") in other currencies, not added here.")
            }
            add("creditcard", "You spent", s.spentMinorUnits.money(code), detail, amount: s.spentMinorUnits)
        }
        if let top = s.topCategory {
            add("square.grid.2x2", "Most went to", top.name,
                ["\(top.amountMinorUnits.money(code)), \(top.sharePercent)% of your spending.",
                 "\(s.categoriesUsed) \(s.categoriesUsed == 1 ? "category" : "categories") in all."])
        }
        if let big = s.biggestDay {
            var style = Date.FormatStyle.dateTime.weekday(.wide).month(.abbreviated).day()
            style.calendar = calendar
            style.timeZone = calendar.timeZone
            add("calendar", "Your biggest day", big.date.formatted(style),
                ["\(big.amountMinorUnits.money(code)) spent that day.",
                 s.noSpendDays == 1 ? "And 1 day with no spending at all." : "And \(s.noSpendDays) days with no spending at all."])
        }
        if let m = s.topMerchant {
            add("storefront", "Your regular", m.name, ["\(m.count) times. Shown here only, never on a share card."])
        }
        if s.reviewedDays > 0 || s.savedTowardGoalsMinorUnits > 0 {
            var detail: [String] = []
            if s.reviewedDays > 0 {
                detail.append("\(s.reviewedDays) \(s.reviewedDays == 1 ? "day" : "days") reviewed in Daily Tally, \(s.longestReviewRun) in a row at best.")
            }
            if s.savedTowardGoalsMinorUnits > 0 {
                detail.append("\(s.savedTowardGoalsMinorUnits.money(code)) put toward your goals.")
            }
            add("checkmark.seal", "Your habits", s.reviewedDays > 0 ? "\(s.reviewedDays) days reviewed" : "Saving for what matters", detail)
        }
        add("hand.wave", s.isComplete ? "That's a wrap" : "So far, so good",
            s.isComplete ? "Thanks for keeping count." : "The year isn't over yet.", ["Share a card, or keep it to yourself."])
        return slides
    }
}

struct WrappedStoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let story: WrappedStory
    let calendar: Calendar
    @State private var page = 0
    @State private var sharing = false

    var body: some View {
        let slides = WrappedSlides.make(story, calendar: calendar)
        ZStack {
            SeamBackground(animated: !reduceMotion)
                .ignoresSafeArea()
            TabView(selection: $page) {
                ForEach(slides) { slide in
                    WrappedSlideView(slide: slide, code: story.currencyCode, isCurrent: page == slide.id,
                                     isLast: slide.id == slides.count - 1, share: { sharing = true })
                        .tag(slide.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .sensoryFeedback(.selection, trigger: page)
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.title).symbolRenderingMode(.hierarchical).foregroundStyle(.white)
            }
            .padding()
            .accessibilityLabel("Close")
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $sharing) {
            WrappedShareView(story: story, calendar: calendar)
        }
    }
}

struct WrappedSlideView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let slide: WrappedSlide
    let code: String
    let isCurrent: Bool
    let isLast: Bool
    let share: () -> Void
    @State private var shown: Int64 = 0
    @State private var appeared = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Image(systemName: slide.symbol)
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.white)
                .symbolEffect(.bounce, value: appeared && !reduceMotion)
                .accessibilityHidden(true)
            Text(slide.eyebrow).font(.title3.weight(.medium)).foregroundStyle(.white.opacity(0.8))
            Group {
                if let amount = slide.amount {
                    Text(shown.money(code))
                        .contentTransition(.numericText(value: Double(shown)))
                        .accessibilityLabel(amount.money(code))
                } else {
                    Text(slide.headline)
                }
            }
            .font(.system(size: 44, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .minimumScaleFactor(0.5)
            .lineLimit(3)
            ForEach(slide.detail, id: \.self) { line in
                Text(line).font(.title3).foregroundStyle(.white.opacity(0.9))
            }
            if isLast {
                Button(action: share) {
                    Label("Share a Card", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.white)
                .foregroundStyle(Theme.brand)
                .padding(.top, 8)
            }
            Spacer()
            Spacer()
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(appeared || reduceMotion ? 1 : 0)
        .offset(y: appeared || reduceMotion ? 0 : 24)
        .accessibilityElement(children: .combine)
        .onChange(of: isCurrent, initial: true) { _, current in
            guard current else { return }
            if reduceMotion {
                appeared = true
                shown = slide.amount ?? 0
            } else {
                withAnimation(.spring(duration: 0.6)) { appeared = true }
                if let amount = slide.amount {
                    shown = 0
                    withAnimation(.easeOut(duration: 1.2)) { shown = amount }
                }
            }
        }
    }
}

/// Stitched seam lines drifting across TallySeam teal. Original to TallySeam; still when `animated` is false.
struct SeamBackground: View {
    let animated: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !animated)) { context in
            let t = animated ? context.date.timeIntervalSinceReferenceDate : 0
            Canvas { g, size in
                g.fill(Path(CGRect(origin: .zero, size: size)),
                       with: .linearGradient(Gradient(colors: [Theme.brand, Color(red: 0.03, green: 0.25, blue: 0.27)]),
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
    @State private var options = MoneyWrappedService.ShareOptions()

    private var title: String { MoneyWrappedService.title(story, calendar: calendar) }
    private var lines: [String] {
        MoneyWrappedService.shareLines(story, options: options) { CurrencyMath.format($0, currencyCode: $1) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    WrappedShareCardView(title: title, lines: lines)
                        .frame(height: 420)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .listRowInsets(EdgeInsets())
                } footer: {
                    Text("This is exactly what you'll share. Merchants, notes, accounts and transactions are never on it.")
                }
                Section("Add to the Card") {
                    Toggle("Amounts", isOn: $options.includeAmounts)
                    Toggle("Top Category", isOn: $options.includeTopCategory)
                }
            }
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
        let renderer = ImageRenderer(content: WrappedShareCardView(title: title, lines: lines).frame(width: 360, height: 450))
        renderer.scale = 3
        return renderer.uiImage.map { Image(uiImage: $0) }
    }
}

struct WrappedShareCardView: View {
    let title: String
    let lines: [String]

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
                Text("Kept with TallySeam, offline and private").font(.caption).foregroundStyle(.white.opacity(0.75))
            }
            .padding(24)
        }
        .environment(\.colorScheme, .dark)
    }
}
