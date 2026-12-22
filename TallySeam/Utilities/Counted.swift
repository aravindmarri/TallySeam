import Foundation

extension Int {
    /// A number with its noun: "1 transaction", "2 transactions".
    func counted(_ one: String, _ many: String? = nil) -> String { "\(self) \(self == 1 ? one : many ?? one + "s")" }
}
