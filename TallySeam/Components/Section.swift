import SwiftUI

/// The app's list section. It takes the place of SwiftUI's own everywhere in the app, so a section's title and note have
/// the app's secondary colour: the system's grey is only 3.3:1 on the cream background.
struct Section<Header: View, Content: View, Footer: View>: View {
    private let header: Header
    private let content: Content
    private let footer: Footer

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.header = header()
        self.content = content()
        self.footer = footer()
    }

    // A missing title or note stays missing, because a list keeps room for one that is there but empty.
    var body: some View {
        if Header.self == EmptyView.self, Footer.self == EmptyView.self {
            SwiftUI.Section { content }
        } else if Header.self == EmptyView.self {
            SwiftUI.Section { content } footer: { footer.foregroundStyle(Theme.textSecondary) }
        } else if Footer.self == EmptyView.self {
            SwiftUI.Section { content } header: { header.foregroundStyle(Theme.textSecondary) }
        } else {
            SwiftUI.Section {
                content
            } header: {
                header.foregroundStyle(Theme.textSecondary)
            } footer: {
                footer.foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

extension Section where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) { self.init(content: content, header: { EmptyView() }, footer: { EmptyView() }) }
}

extension Section where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header, footer: { EmptyView() })
    }
}

extension Section where Header == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(content: content, header: { EmptyView() }, footer: footer)
    }
}

extension Section where Header == Text, Footer == EmptyView {
    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(title) }, footer: { EmptyView() })
    }

    @_disfavoredOverload
    init(_ title: some StringProtocol, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(title) }, footer: { EmptyView() })
    }
}
