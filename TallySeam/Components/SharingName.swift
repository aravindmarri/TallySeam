import SwiftUI

/// The name on one thing that is about to be shared. It starts as Personal Profile says, and changing it here changes only
/// this one.
struct SharingName: Equatable {
    var isIncluded: Bool
    var text: String

    init(_ profile: UserProfile = UserProfile()) {
        isIncluded = profile.sharingName != nil
        text = profile.displayName
    }

    /// nil shares without a name.
    var value: String? {
        let clean = PersonName.clean(text)
        return isIncluded && !clean.isEmpty ? clean : nil
    }
}

/// "Include My Name", and the name itself while it is on. For a form or for a card.
struct SharingNameRows: View {
    @Binding var name: SharingName

    var body: some View {
        Toggle("Include My Name", isOn: $name.isIncluded)
            .accessibilityIdentifier("share.includeName")
        if name.isIncluded { NameField(name: $name.text) }
    }
}
