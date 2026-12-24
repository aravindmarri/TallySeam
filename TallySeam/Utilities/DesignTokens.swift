import SwiftUI

// The numbers behind the design. DESIGN_SYSTEM.md says when to use which. A view uses these names, never a number of its
// own, so a change here reaches the whole app.

/// The distances between things.
enum Space {
    /// Between a title and the line that belongs to it.
    static let xxs: CGFloat = 4
    /// Between the parts of one control.
    static let xs: CGFloat = 8
    /// Between rows of a card, and between the buttons of a group.
    static let s: CGFloat = 12
    /// Inside a card, between cards, and at the screen's edge.
    static let m: CGFloat = 16
    /// Between groups inside a card.
    static let l: CGFloat = 20
    /// Inside a sheet or a full-screen message.
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 40

    static let all: [CGFloat] = [xxs, xs, s, m, l, xl, xxl, xxxl]
}

/// How round a corner is, by what it belongs to. Bigger things have rounder corners. Always drawn continuous.
enum Radius {
    /// Thumbnails, tags and day cells.
    static let small: CGFloat = 8
    /// Fields, compact buttons, choices and notes inside a card.
    static let field: CGFloat = 12
    /// The track of a segmented control.
    static let segmented: CGFloat = 14
    /// Full-size buttons.
    static let button: CGFloat = 16
    static let card: CGFloat = 18
    /// Green panels with the stitch.
    static let panel: CGFloat = 20
    /// Sheets of the app's own, results and celebrations.
    static let sheet: CGFloat = 24
    /// A picture of a widget, whose real corners are the system's. Not part of the scale.
    static let widget: CGFloat = 22

    static let all: [CGFloat] = [small, field, segmented, button, card, panel, sheet]
}

/// How high controls are, at least.
enum ControlHeight {
    /// The smallest side of anything that can be tapped.
    static let minTap: CGFloat = 44
    /// A full-size button.
    static let button: CGFloat = 52
}

/// The text styles. All of them grow with Dynamic Type. Amounts use digits of one width, so they line up and don't jump.
enum Typography {
    static let screenTitle = Font.largeTitle.bold()
    /// The one amount a screen is about.
    static let heroAmount = Font.largeTitle.weight(.bold).monospacedDigit()
    static let cardAmount = Font.title3.weight(.semibold).monospacedDigit()
    static let sectionTitle = Font.title3.weight(.semibold)
    static let cardTitle = Font.headline
    static let body = Font.body
    static let button = Font.body.weight(.semibold)
    static let compactButton = Font.subheadline.weight(.semibold)
    static let secondary = Font.subheadline
    static let helper = Font.footnote
}

extension Shape where Self == RoundedRectangle {
    /// A rounded rectangle with one of the app's corners.
    static func tally(_ radius: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
}
