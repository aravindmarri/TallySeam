import SwiftUI

/// The system switch with a label that wraps. At the accessibility text sizes the label goes above the switch, so both
/// keep their full size inside the card. Applied to every form, list and screen by `brandScreen()`.
struct AdaptiveSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { AdaptiveSwitch(configuration: configuration) }

    private struct AdaptiveSwitch: View {
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        let configuration: Configuration

        var body: some View {
            Group {
                if AdaptiveRow<EmptyView, EmptyView>.stacks(at: dynamicTypeSize) {
                    VStack(alignment: .leading, spacing: 8) {
                        configuration.label
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityHidden(true)
                        Toggle(configuration).labelsHidden()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                } else {
                    Toggle(configuration)
                }
            }
            .toggleStyle(.switch)
            .tint(Theme.switchOn)
            .frame(minHeight: Theme.minTapTarget)
        }
    }
}

/// A date with its name. The name goes above the date at the accessibility text sizes.
struct DateRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private enum Limit {
        case none, through(PartialRangeThrough<Date>), from(PartialRangeFrom<Date>)
    }

    private let title: String
    @Binding private var date: Date
    private let limit: Limit

    init(_ title: String, date: Binding<Date>) { self.init(title, date, .none) }
    init(_ title: String, date: Binding<Date>, in range: PartialRangeThrough<Date>) { self.init(title, date, .through(range)) }
    init(_ title: String, date: Binding<Date>, in range: PartialRangeFrom<Date>) { self.init(title, date, .from(range)) }

    private init(_ title: String, _ date: Binding<Date>, _ limit: Limit) {
        self.title = title
        _date = date
        self.limit = limit
    }

    var body: some View {
        Group {
            if AdaptiveRow<EmptyView, EmptyView>.stacks(at: dynamicTypeSize) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).accessibilityHidden(true)
                    picker.labelsHidden()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                picker
            }
        }
        .frame(minHeight: Theme.minTapTarget)
    }

    @ViewBuilder
    private var picker: some View {
        switch limit {
        case .none: DatePicker(title, selection: $date, displayedComponents: .date)
        case .through(let r): DatePicker(title, selection: $date, in: r, displayedComponents: .date)
        case .from(let r): DatePicker(title, selection: $date, in: r, displayedComponents: .date)
        }
    }
}

/// A text field with its name. The name goes above the field at the accessibility text sizes, where the field then
/// starts at the leading edge; `field` is told which.
struct TextRow<Field: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: String
    let field: (_ stacked: Bool) -> Field

    init(_ title: String, @ViewBuilder field: @escaping (_ stacked: Bool) -> Field) {
        self.title = title
        self.field = field
    }

    var body: some View {
        let stacked = AdaptiveRow<EmptyView, EmptyView>.stacks(at: dynamicTypeSize)
        Group {
            if stacked {
                VStack(alignment: .leading, spacing: 4) { name; field(true) }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 12) { name.fixedSize(); field(false) }
            }
        }
        .frame(minHeight: Theme.minTapTarget)
    }

    private var name: some View { Text(title).accessibilityHidden(true) }
}

/// A list on the app's cream background, with its rows on the same ivory as the cards.
struct BrandList<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        List { Group { content }.listRowBackground(Theme.surface) }
            .brandScreen()
            .readableWidth()
    }
}

/// The same for a list whose chosen row opens beside it where there is room.
struct BrandSelectionList<Value: Hashable, Content: View>: View {
    @Binding private var selection: Value?
    private let content: Content

    init(selection: Binding<Value?>, @ViewBuilder content: () -> Content) {
        _selection = selection
        self.content = content()
    }

    var body: some View {
        List(selection: $selection) { Group { content }.listRowBackground(Theme.surface) }
            .brandScreen()
            .readableWidth()
    }
}

/// A form on the app's cream background, with its rows on the same ivory as the cards.
struct BrandForm<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        Form { Group { content }.listRowBackground(Theme.surface) }
            .brandScreen()
            .readableWidth()
    }
}

/// The buttons that stay at the bottom of a form: the main one and up to two smaller ones. On one row while every label
/// fits in full, with the main button on its own row otherwise. The bar is a safe-area inset, so the form scrolls clear
/// of it.
struct BottomActionBar<Primary: View, Secondary: View>: View {
    private let primary: Primary
    private let secondary: Secondary

    init(@ViewBuilder primary: () -> Primary, @ViewBuilder secondary: () -> Secondary) {
        self.primary = primary()
        self.secondary = secondary()
    }

    var body: some View {
        Group {
            if Secondary.self == EmptyView.self {
                primary
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.s) {
                        secondary.fixedSize()
                        primary.lineLimit(1)
                    }
                    VStack(spacing: Space.s) {
                        primary
                        HStack(spacing: Space.s) { secondary }
                    }
                }
            }
        }
        .padding(.horizontal)
        .padding(.top, Space.xs)
        .padding(.bottom, Space.xxs)
        .frame(maxWidth: .infinity)
        .bottomActionBackground()
        // The bar sits above the keyboard: past this size it would leave no room for the form. Held down, each button
        // shows its label large.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

/// The main button of a form. Filled when it can be used; a pale green that still reads as a button when it can't.
struct SaveButtonLabel: View {
    let title: String
    let isActive: Bool
    var isWorking = false

    var body: some View {
        HStack(spacing: Space.xs) {
            if isWorking { ProgressView() }
            Text(title)
        }
        .tallyButtonSurface(.primary, isActive: isActive)
    }
}

/// A smaller button beside the main one.
struct SecondaryActionLabel: View {
    let title: String?
    let systemImage: String

    var body: some View {
        Group {
            if let title { Label(title, systemImage: systemImage) } else { Image(systemName: systemImage) }
        }
        .tallyButtonSurface(.secondary)
    }
}

/// A card's title with its symbol. The symbol goes at the accessibility text sizes, where it would take the room the
/// words need.
struct CardTitleLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { CardTitle(configuration: configuration) }

    private struct CardTitle: View {
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        let configuration: Configuration

        var body: some View {
            if dynamicTypeSize.isAccessibilitySize {
                configuration.title
            } else {
                HStack(spacing: 8) {
                    configuration.icon.accessibilityHidden(true)
                    configuration.title
                }
            }
        }
    }
}

extension LabelStyle where Self == CardTitleLabelStyle {
    static var cardTitle: CardTitleLabelStyle { CardTitleLabelStyle() }
}

/// What a form shows once it has saved: a panel over the form. It scrolls when the text is too large for the screen.
/// VoiceOver moves to it, so what was saved is spoken.
private struct ResultPanel: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        ViewThatFits(in: .vertical) {
            content.padding(24)
            ScrollView { content.padding(24) }
        }
        .background(Theme.elevated, in: .tally(Radius.sheet))
        .overlay { RoundedRectangle.tally(Radius.sheet).strokeBorder(Theme.divider).allowsHitTesting(false) }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.25).ignoresSafeArea())
        .transition(reduceMotion ? .identity : .scale(scale: 0.97).combined(with: .opacity))
        .accessibilityAddTraits(.isModal)
        .onAppear { AccessibilityNotification.ScreenChanged().post() }
    }
}

/// What a review shows once it is finished, in place of its form. It fills the screen, and scrolls when the text is too
/// large for it. VoiceOver moves to it, so what became of the form is spoken.
private struct ResultScreen: ViewModifier {
    func body(content: Content) -> some View {
        ViewThatFits(in: .vertical) {
            content.padding(24)
            ScrollView { content.padding(24) }
        }
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .onAppear { AccessibilityNotification.ScreenChanged().post() }
    }
}

extension View {
    func resultPanel() -> some View { modifier(ResultPanel()) }
    func resultScreen() -> some View { modifier(ResultScreen()) }
}
