import Foundation

/// Monotonic token used to drop stale async callbacks after a newer request starts.
struct RequestGeneration: Equatable, Sendable {
    private(set) var value = 0

    mutating func bump() -> Int {
        value += 1
        return value
    }

    func isCurrent(_ token: Int) -> Bool {
        token == value
    }
}
