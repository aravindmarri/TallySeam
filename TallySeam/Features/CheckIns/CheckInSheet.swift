import SwiftUI
import UIKit

/// One check-in: a symbol, a headline, one sentence, the main action and one or two others. It is as tall as its words,
/// scrolls when the text is large, and goes away with a swipe, the close button or an answer.
struct CheckInSheet: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(DisplayPrivacy.hideIncomeKey) private var hidesIncome = false
    @AppStorage(DisplayPrivacy.hideNetWorthKey) private var hidesNetWorth = false
    @AccessibilityFocusState private var isTitleFocused: Bool
    @State private var height: CGFloat = 340
    let checkIn: CheckIn

    init(checkIn: CheckIn) { self.checkIn = checkIn }

    private var content: CheckInContent { CheckInContent(checkIn, calendar: app.finance.calendar, showsCounts: !hidesIncome && !hidesNetWorth) }

    var body: some View {
        let content = self.content
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(content)
                if let notice = app.engagement.notice {
                    Label(notice, systemImage: "bell.slash")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("checkIn.notice")
                    Button { app.engagement.closed() } label: { primaryLabel("Done") }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.brand)
                } else {
                    actions(content)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 16)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .buttonBorderShape(.roundedRectangle(radius: 14))
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(height), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.surface)
        .onAppear { isTitleFocused = true }
        .onChange(of: app.engagement.notice) { _, notice in
            if let notice { AccessibilityNotification.Announcement(notice).post() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("checkIn")
    }

    private func header(_ content: CheckInContent) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Image(systemName: content.systemImage)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Theme.brand)
                    .frame(width: 56, height: 56)
                    .background(Theme.surfaceSelected, in: Circle())
                    .accessibilityHidden(true)
                Spacer(minLength: 12)
                Button { app.engagement.closed() } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: Theme.minTapTarget, height: Theme.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("checkIn.close")
            }
            Text(content.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isTitleFocused)
                .accessibilityIdentifier("checkIn.title")
            Text(content.message).font(.body).foregroundStyle(Theme.textSecondary)
            if let detail = content.detail {
                Text(detail).font(.footnote).foregroundStyle(Theme.textSecondary).accessibilityIdentifier("checkIn.detail")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actions(_ content: CheckInContent) -> some View {
        VStack(spacing: 10) {
            Button { app.engagement.respond(content.primary.action) } label: { primaryLabel(content.primary.title) }
                .buttonStyle(.borderedProminent)
                .tint(Theme.brand)
                .accessibilityIdentifier("checkIn.\(content.primary.action.rawValue)")
            // Side by side while both names fit in full.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { secondary(content.secondary, isWrapping: false) }
                VStack(spacing: 10) { secondary(content.secondary, isWrapping: true) }
            }
        }
        .disabled(app.engagement.isAsking)
    }

    private func primaryLabel(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(Theme.onBrand)
            .frame(maxWidth: .infinity, minHeight: 36)
    }

    private func secondary(_ buttons: [CheckInContent.Button], isWrapping: Bool) -> some View {
        ForEach(buttons) { button in
            Button { app.engagement.respond(button.action) } label: {
                Text(button.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(isWrapping ? nil : 1)
                    .fixedSize(horizontal: !isWrapping, vertical: isWrapping)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.quiet)
            .accessibilityIdentifier("checkIn.\(button.action.rawValue)")
        }
    }
}

/// Picking the reminder's time by hand, from "Choose Another Time".
struct ReminderTimeView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var minute = DailyReminderSettings.defaultMinuteOfDay
    @State private var isDenied = false

    init() {}

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    DatePicker("Remind me at", selection: TimeOfDay.binding($minute), displayedComponents: .hourAndMinute)
                        .frame(minHeight: Theme.minTapTarget)
                        .accessibilityIdentifier("reminderTime.picker")
                } footer: {
                    Text(isDenied ? EngagementCoordinator.notificationsOff
                         : "One gentle reminder a day, at exactly this time. It never shows amounts, accounts or descriptions, and skips days you've already reviewed.")
                }
            }
            .safeAreaInset(edge: .bottom) {
                BottomActionBar {
                    Button { save() } label: {
                        Text("Set Reminder").font(.headline).frame(maxWidth: .infinity, minHeight: 36).foregroundStyle(Theme.onBrand)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brand)
                    .disabled(app.engagement.isAsking)
                    .accessibilityIdentifier("reminderTime.save")
                } secondary: {
                    EmptyView()
                }
            }
            .navigationTitle("Reminder Time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .onAppear { minute = app.engagement.settings.daily.minuteOfDay }
        .onChange(of: isDenied) { _, denied in
            if denied { AccessibilityNotification.Announcement(EngagementCoordinator.notificationsOff).post() }
        }
    }

    private func save() {
        Task {
            guard await app.engagement.setTiming(.fixed) else { isDenied = true; return }
            app.engagement.setTime(minute, weekend: nil)
            dismiss()
        }
    }
}

/// Times of day are kept as minutes after midnight; the system's picker wants a date.
@MainActor
enum TimeOfDay {
    static func binding(_ minute: Binding<Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: minute.wrappedValue / 60, minute: minute.wrappedValue % 60, second: 0, of: .now) ?? .now },
                set: {
                    let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                    minute.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                })
    }
}
