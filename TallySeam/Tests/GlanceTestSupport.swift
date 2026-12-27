import Foundation
@testable import TallySeam

// The tests written before the privacy levels say what they want as "amounts shown" or not. These put it in today's words,
// so those tests go on checking the same things unchanged: without amounts is the status level, with the app lock on nothing.

extension TallyGlanceBuilder {
    static func make(now: Date, calendar: Calendar, appLockOn: Bool, amountsShown: Bool, allowance: DailyAllowanceReport?,
                     rings: TallyRingSnapshot?, inboxCount: Int?, allowanceUnavailable: Bool = false) -> TallyGlance {
        let privacy = GlancePrivacy.resolve(lock: appLockOn ? .on : .off, level: amountsShown ? .amounts : .status, levelWithLock: nil, hidesAmountsInApp: false)
        return make(now: now, calendar: calendar, privacy: privacy,
                    facts: GlanceFacts(allowance: allowance, allowanceUnavailable: allowanceUnavailable, rings: rings), inboxCount: inboxCount)
    }
}

extension TallyGlanceWriter {
    static func current(app: AppContainer, amountsShown: Bool, now: Date = .now, timeZone: TimeZone = .current) -> TallyGlance {
        current(app: app, privacy: GlancePrivacy(level: amountsShown ? .amounts : .status), now: now, timeZone: timeZone)
    }
}
