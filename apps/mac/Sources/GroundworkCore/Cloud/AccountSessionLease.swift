/// A generation-bound identity for asynchronous account work.
///
/// Rebinding the same UID still produces a new lease, so work from an earlier sign-in session cannot affect
/// a later one.
public struct AccountSessionLease: Equatable, Sendable {
    public let uid: String
    public let generation: UInt64

    public init(uid: String, generation: UInt64) {
        self.uid = uid
        self.generation = generation
    }
}

public struct AccountSessionLeases: Sendable {
    public private(set) var current: AccountSessionLease?
    private var generation: UInt64 = 0

    public init() {}

    public mutating func bind(uid: String) -> AccountSessionLease {
        generation &+= 1
        let lease = AccountSessionLease(uid: uid, generation: generation)
        current = lease
        return lease
    }

    public mutating func invalidate() {
        generation &+= 1
        current = nil
    }

    public func isCurrent(_ lease: AccountSessionLease) -> Bool {
        current == lease
    }
}
