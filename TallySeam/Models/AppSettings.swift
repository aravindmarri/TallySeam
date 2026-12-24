import Foundation
import SwiftData

enum AppearancePreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    var id: String { rawValue }
    var displayName: String { rawValue.capitalized }
}

enum DashboardPeriod: String, Codable, CaseIterable, Sendable { case month, year }

/// Single-row settings model (created on first launch by PersistenceService).
@Model
final class AppSettings {
    var preferredCurrencyCode: String
    var firstDayOfWeek: Int
    var selectedDashboardPeriodRaw: String
    var requireBiometricUnlock: Bool
    var preferredAppearanceRaw: String

    init(preferredCurrencyCode: String = CurrencyMath.defaultCode) {
        self.preferredCurrencyCode = preferredCurrencyCode
        firstDayOfWeek = Calendar.current.firstWeekday
        selectedDashboardPeriodRaw = DashboardPeriod.month.rawValue
        requireBiometricUnlock = false
        preferredAppearanceRaw = AppearancePreference.system.rawValue
    }

    /// What Home shows: one month or a whole year. A value this version doesn't know shows the month.
    var selectedDashboardPeriod: DashboardPeriod {
        get { DashboardPeriod(rawValue: selectedDashboardPeriodRaw) ?? .month }
        set { selectedDashboardPeriodRaw = newValue.rawValue }
    }

    var preferredAppearance: AppearancePreference {
        get { AppearancePreference(rawValue: preferredAppearanceRaw) ?? .system }
        set { preferredAppearanceRaw = newValue.rawValue }
    }
}
