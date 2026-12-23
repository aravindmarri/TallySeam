import Foundation

/// The glance the watch shows and the copy its complications read, kept saying the same. What arrives is shown at once. A
/// copy that couldn't be written or removed is remembered and tried again, also when the same glance arrives once more, so
/// an amount that may no longer be shown never stays behind. Foundation only, so it's tested with the iPhone app.
struct WatchGlanceKeeper: Sendable {
    private(set) var glance: TallyGlance?
    /// The copy doesn't say what `glance` says yet.
    private(set) var isUnsaved = false
    private let store: TallyGlanceStore

    init(store: TallyGlanceStore) {
        self.store = store
        glance = store.read()
    }

    #if DEBUG
    /// For pictures: nothing is read from disk.
    init(demo glance: TallyGlance?) {
        store = TallyGlanceStore(folder: nil)
        self.glance = glance
    }
    #endif

    /// Takes what the iPhone sent, or nil when it said to forget everything. True when the complications have to be drawn
    /// again.
    mutating func receive(_ new: TallyGlance?) -> Bool {
        let new = new?.applyingPrivacyRules()
        guard new != glance || isUnsaved || (new == nil && store.read() != nil) else { return false }
        glance = new
        return settle()
    }

    /// Tries once more what couldn't be written or removed. True when the complications have to be drawn again.
    mutating func retry() -> Bool { isUnsaved ? settle() : false }

    private mutating func settle() -> Bool {
        guard let glance else {
            isUnsaved = !store.delete()
            return true
        }
        do {
            try store.write(glance)
            isUnsaved = false
        } catch {
            // The older copy may hold amounts that were hidden meanwhile. No copy is better than that one.
            store.delete()
            isUnsaved = true
        }
        return true
    }
}
