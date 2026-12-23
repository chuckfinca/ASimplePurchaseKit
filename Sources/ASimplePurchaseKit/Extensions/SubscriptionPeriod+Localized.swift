import StoreKit

public extension Product.SubscriptionPeriod {
    /// The period in the person's language, such as "1 month" or "2 weeks".
    var localizedDescription: String {
        var components = DateComponents()
        switch unit {
        case .day:
            components.day = value
        case .week where value == 1:
            components.weekOfMonth = 1
        case .week:
            components.day = value * 7
        case .month:
            components.month = value
        case .year:
            components.year = value
        @unknown default:
            return "\(value) \(unit)"
        }

        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .weekOfMonth, .month, .year]
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 1
        return formatter.string(from: components) ?? "\(value) \(unit)"
    }
}
