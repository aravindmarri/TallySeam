import SwiftUI
import SwiftData

/// Settings > Personal Profile. A name or nickname to be greeted with and to put on what is shared. All of it is optional,
/// and none of it leaves this iPhone unless it is shared with a snapshot or picture.
struct PersonalProfileView: View {
    @Query private var settings: [AppSettings]
    @AppStorage(UserProfile.displayNameKey) private var name = ""
    @AppStorage(UserProfile.includeNameKey) private var includesName = false
    @State private var draft = ""
    @State private var confirmsRemoval = false
    @FocusState private var isTyping: Bool

    init() {}

    var body: some View {
        BrandForm {
            Section {
                VStack(spacing: Space.xs) {
                    ProfileAvatar(name: draft, size: 88)
                    if !name.isEmpty { Text(name).font(Typography.sectionTitle).multilineTextAlignment(.center) }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .accessibilityElement(children: .combine)
            }
            Section {
                NameField(name: $draft)
                    .focused($isTyping)
                    .onSubmit(save)
                if PersonName.clean(draft) != name { Button("Save Name", action: save).accessibilityIdentifier("profile.save") }
                if !name.isEmpty {
                    Button("Remove Name", role: .destructive) { confirmsRemoval = true }.accessibilityIdentifier("profile.remove")
                }
            } footer: {
                Text("Up to \(PersonName.maximumLength) characters. TallySeam greets you with it and can put it on what you share. No email, phone number, birthday or address is asked for.")
            }
            if let settings = settings.first { MoneyPreferences(settings: settings) }
            Section {
                Toggle("Include My Name When Sharing", isOn: Binding(get: { includesName && !name.isEmpty }, set: { UserProfile().setIncludesNameWhenSharing($0) }))
                    .disabled(name.isEmpty)
                    .accessibilityIdentifier("profile.includeName")
            } footer: {
                Text(name.isEmpty ? "Add a name first." : "New family snapshots, achievements and monthly or yearly reviews start with “\(SharingAttribution.sharedBy(name) ?? "")”. You see each one before it goes, and can change the name or leave it out there. Nothing is shared by itself.")
            }
        }
        .navigationTitle("Personal Profile")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if draft.isEmpty { draft = name } }
        // Going back is as good as Save.
        .onDisappear { if !PersonName.clean(draft).isEmpty { save() } }
        .alert("Remove Your Name?", isPresented: $confirmsRemoval) {
            Button("Remove", role: .destructive) {
                UserProfile().removeName()
                draft = ""
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("TallySeam stops using it on this iPhone. Snapshots and pictures you already shared keep the name they had.")
        }
    }

    private func save() {
        let clean = PersonName.clean(draft)
        guard clean != name else { return }
        UserProfile().setDisplayName(clean)
        draft = clean
        isTyping = false
    }
}

private struct MoneyPreferences: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Section {
            Picker("Currency", selection: $settings.preferredCurrencyCode) {
                ForEach(CurrencyMath.choices(including: settings.preferredCurrencyCode), id: \.self) { Text($0).tag($0) }
            }
            Picker("Week Starts On", selection: Binding(get: { WeekStart.valid(settings.firstDayOfWeek) }, set: { settings.firstDayOfWeek = WeekStart.valid($0) })) {
                ForEach(WeekStart.choices, id: \.self) { Text(WeekStart.name($0)).tag($0) }
            }
        } footer: {
            Text("The same as under Preferences. Changing the currency never converts what you recorded.")
        }
    }
}

/// Initials on green, or a plain figure without a name.
struct ProfileAvatar: View {
    let name: String
    let size: CGFloat

    var body: some View {
        let initials = PersonName.initials(name)
        Group {
            if initials.isEmpty {
                Image(systemName: "person.fill").font(.system(size: size * 0.42))
            } else {
                Text(initials).font(.system(size: size * 0.38, weight: .semibold, design: .rounded)).minimumScaleFactor(0.6).lineLimit(1)
            }
        }
        .foregroundStyle(Theme.cream)
        .frame(width: size, height: size)
        .background(Theme.heroGradient, in: Circle())
        .overlay { Circle().inset(by: size * 0.07).strokeBorder(Theme.panelStitch, style: StrokeStyle(lineWidth: max(1, size / 60), lineCap: .round, dash: [size / 16, size / 20])) }
        .accessibilityHidden(true)
    }
}
