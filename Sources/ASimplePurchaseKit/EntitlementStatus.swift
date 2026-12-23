import Foundation

/// Whether the person has paid, by a subscription or a purchase that lasts.
public enum EntitlementStatus: Equatable, Sendable {
    /// Not checked yet.
    case unknown

    case notSubscribed

    /// `expires` is `nil` for a purchase that lasts, and for a non-renewing subscription, whose length only the app
    /// knows. In a grace period, `expires` has already passed.
    case subscribed(expires: Date?, isInGracePeriod: Bool)

    public var isActive: Bool {
        if case .subscribed = self {
            return true
        }
        return false
    }
}
