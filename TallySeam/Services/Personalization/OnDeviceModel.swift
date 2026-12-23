import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Whether Apple's on-device model can be used right now, and if not, why. Everything that offers it asks here, so the guide,
/// Settings and the screens that use it never disagree.
enum OnDeviceModelAvailability: String, CaseIterable, Sendable {
    case ready
    case unsupportedDevice
    /// iOS before 26, or a build made without the framework.
    case unsupportedSystem
    /// Apple Intelligence is off in the iPhone's Settings.
    case turnedOff
    case gettingReady
    case unavailable

    static var current: OnDeviceModelAvailability {
        #if DEBUG
        if let forced = forcedForDemo { return forced }
        #endif
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else { return .unsupportedSystem }
        return switch SystemLanguageModel.default.availability {
        case .available: .ready
        case .unavailable(.deviceNotEligible): .unsupportedDevice
        case .unavailable(.appleIntelligenceNotEnabled): .turnedOff
        case .unavailable(.modelNotReady): .gettingReady
        case .unavailable: .unavailable
        }
        #else
        return .unsupportedSystem
        #endif
    }

    #if DEBUG
    /// `--tallyseam-intelligence=<state>`: shows a state the simulator can't be in. It changes only what the screens say; the
    /// model itself still answers or doesn't.
    private static var forcedForDemo: OnDeviceModelAvailability? {
        let prefix = "--tallyseam-intelligence="
        return ProcessInfo.processInfo.arguments.first { $0.hasPrefix(prefix) }.flatMap { OnDeviceModelAvailability(rawValue: String($0.dropFirst(prefix.count))) }
    }
    #endif

    var isReady: Bool { self == .ready }

    var status: String {
        switch self {
        case .ready: "Apple Intelligence is ready on this iPhone."
        case .unsupportedDevice: "This iPhone doesn't support Apple Intelligence."
        case .unsupportedSystem: "Apple Intelligence needs iOS 26 or later."
        case .turnedOff: "Apple Intelligence is turned off. You can turn it on in the iPhone Settings app, under Apple Intelligence & Siri."
        case .gettingReady: "Apple Intelligence is still getting ready on this iPhone. Try again later."
        case .unavailable: "Apple Intelligence isn't available right now."
        }
    }

    /// Said wherever it can't be used: nothing is missing without it.
    static let builtInHelp = "TallySeam's built-in help keeps working, offline."
}

/// What Apple's on-device model may help with. Each is off until the person turns it on. The keys are the ones the two
/// features have always read.
enum IntelligenceFeature: String, CaseIterable, Identifiable, Sendable {
    /// Explains unusual statement descriptions and suggests the merchant's name and a category for them.
    case descriptions
    /// Puts the facts of Tally Insights into a few sentences.
    case insights

    var id: String { rawValue }

    var preferenceKey: String {
        switch self {
        case .descriptions: DescriptionAssistantFactory.preferenceKey
        case .insights: InsightExplainer.preferenceKey
        }
    }

    var title: String {
        switch self {
        case .descriptions: "Understand Transaction Descriptions"
        case .insights: "Explain Spending Insights"
        }
    }

    var detail: String {
        switch self {
        case .descriptions: "Explains unusual statement lines and suggests a merchant name and category. You decide what is kept."
        case .insights: "A short summary, in plain words, of the insights TallySeam worked out from your records."
        }
    }

    func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: preferenceKey) }
    static func on(_ defaults: UserDefaults = .standard) -> Set<IntelligenceFeature> { Set(allCases.filter { $0.isOn(defaults) }) }
}
