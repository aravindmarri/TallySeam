import SwiftUI

/// A symbol, a title and what can be done, in the middle of an otherwise empty screen. It scrolls when the text is too
/// large for it.
struct FullScreenMessage<Actions: View>: View {
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize: CGFloat = 52
    private let symbol: String
    private let title: String
    private let text: String?
    private let actions: Actions

    init(symbol: String, title: String, text: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.symbol = symbol
        self.title = title
        self.text = text
        self.actions = actions()
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            message
            ScrollView { message }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
    }

    private var message: some View {
        VStack(spacing: Space.xl) {
            Image(systemName: symbol)
                .font(.system(size: min(symbolSize, 88)))
                .foregroundStyle(Theme.brand)
                .accessibilityHidden(true)
            VStack(spacing: Space.xs) {
                Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if let text { Text(text).foregroundStyle(Theme.textSecondary) }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: Space.s) { actions }
        }
        .frame(maxWidth: 480)
        .padding(Space.xxl)
    }
}

/// Something to know about, on a card: a symbol, a title, a line of text and perhaps a button. The words always say what the
/// colour does.
struct NoticeCard<Action: View>: View {
    enum Tone {
        case information, warning, success, failure

        var color: Color {
            switch self {
            case .information: Theme.brand
            case .warning: Theme.warning
            case .success: Theme.success
            case .failure: Theme.destructive
            }
        }

        var symbol: String {
            switch self {
            case .information: "info.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .success: "checkmark.circle.fill"
            case .failure: "xmark.octagon.fill"
            }
        }
    }

    private let tone: Tone
    private let title: String
    private let text: String
    private let action: Action

    init(_ tone: Tone, title: String, text: String, @ViewBuilder action: () -> Action) {
        self.tone = tone
        self.title = title
        self.text = text
        self.action = action()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Label { Text(title).foregroundStyle(Theme.textPrimary) } icon: { Image(systemName: tone.symbol).foregroundStyle(tone.color) }
                    .font(Typography.cardTitle)
                    .labelStyle(.cardTitle)
                Text(text).font(Typography.secondary).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            action
        }
        .card()
    }
}

extension NoticeCard where Action == EmptyView {
    init(_ tone: Tone, title: String, text: String) { self.init(tone, title: title, text: text) { EmptyView() } }
}

/// Something is being read or worked out.
struct LoadingState: View {
    let title: String

    var body: some View {
        VStack(spacing: Space.s) {
            ProgressView()
            Text(title).font(Typography.secondary).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(Space.xl)
        .accessibilityElement(children: .combine)
    }
}
