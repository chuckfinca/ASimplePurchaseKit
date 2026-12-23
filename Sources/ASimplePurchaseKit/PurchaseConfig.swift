public struct PurchaseConfig {
    /// As set up in App Store Connect; case-sensitive.
    public let productIDs: [String]

    /// Whether the delegate gets debug events, and the system log gets warnings and errors.
    public let enableLogging: Bool

    public init(productIDs: [String], enableLogging: Bool = true) {
        self.productIDs = productIDs
        self.enableLogging = enableLogging
    }
}
