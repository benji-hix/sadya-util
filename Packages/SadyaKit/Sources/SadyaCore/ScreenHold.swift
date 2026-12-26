/// Keeps the screen on while at least one tool needs it. The iPhone has a
/// single switch for this, so tools share it here instead of setting it
/// themselves and undoing each other.
@MainActor
public final class ScreenHold {
    private var holders: Set<ObjectIdentifier> = []
    private let keepOn: (Bool) -> Void

    public init(keepOn: @escaping (Bool) -> Void) { self.keepOn = keepOn }

    /// Pass false before `owner` goes away.
    public func set(_ needed: Bool, for owner: AnyObject) {
        if needed { holders.insert(ObjectIdentifier(owner)) } else { holders.remove(ObjectIdentifier(owner)) }
        keepOn(!holders.isEmpty)
    }
}

#if os(iOS)
import UIKit

extension ScreenHold {
    public static let shared = ScreenHold { UIApplication.shared.isIdleTimerDisabled = $0 }
}
#endif
