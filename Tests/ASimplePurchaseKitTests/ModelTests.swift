import StoreKit
import XCTest
@testable import ASimplePurchaseKit

final class ModelTests: XCTestCase {
    func testOnlyASubscribedStatusIsActive() {
        XCTAssertTrue(EntitlementStatus.subscribed(expires: Date(), isInGracePeriod: false).isActive)
        XCTAssertTrue(EntitlementStatus.subscribed(expires: Date(), isInGracePeriod: true).isActive)
        XCTAssertTrue(EntitlementStatus.subscribed(expires: nil, isInGracePeriod: false).isActive)
        XCTAssertFalse(EntitlementStatus.notSubscribed.isActive)
        XCTAssertFalse(EntitlementStatus.unknown.isActive)
    }

    func testUnderlyingErrorsAreEqualByDomainAndCode() {
        func error(_ domain: String, _ code: Int) -> PurchaseError {
            .underlyingError(NSError(domain: domain, code: code))
        }
        XCTAssertEqual(error("a", 1), error("a", 1))
        XCTAssertNotEqual(error("a", 1), error("a", 2))
        XCTAssertNotEqual(error("a", 1), error("b", 1))
    }

    func testVerificationErrorsAreEqualByCase() {
        XCTAssertEqual(PurchaseError.verificationFailed(.invalidSignature), .verificationFailed(.invalidSignature))
        XCTAssertNotEqual(PurchaseError.verificationFailed(.invalidSignature), .verificationFailed(.revokedCertificate))
    }

    func testFailuresDifferByEveryProperty() {
        let now = Date()
        let failure = PurchaseFailure(error: .unknown, productID: "pro", operation: "purchase", timestamp: now)

        XCTAssertEqual(failure, PurchaseFailure(error: .unknown, productID: "pro", operation: "purchase", timestamp: now))
        XCTAssertNotEqual(failure, PurchaseFailure(error: .productsNotFound, productID: "pro", operation: "purchase", timestamp: now))
        XCTAssertNotEqual(failure, PurchaseFailure(error: .unknown, productID: "coins", operation: "purchase", timestamp: now))
        XCTAssertNotEqual(failure, PurchaseFailure(error: .unknown, productID: "pro", operation: "restore", timestamp: now))
        XCTAssertNotEqual(failure, PurchaseFailure(error: .unknown, productID: "pro", operation: "purchase", timestamp: now + 1))
    }

    func testErrorsThrownByAPurchase() {
        XCTAssertEqual(PurchaseError(thrownByPurchase: StoreKitError.userCancelled), .purchaseCancelled)
        XCTAssertEqual(PurchaseError(thrownByPurchase: SKError(.paymentCancelled)), .purchaseCancelled)
        XCTAssertEqual(PurchaseError(thrownByPurchase: SKError(.paymentNotAllowed)), .purchaseFailed(.paymentNotAllowed))
        XCTAssertEqual(PurchaseError(thrownByPurchase: PurchaseError.purchasePending), .purchasePending)
        XCTAssertEqual(PurchaseError(thrownByPurchase: URLError(.timedOut)), .underlyingError(URLError(.timedOut)))
    }

    func testSubscriptionPeriodDescriptions() {
        XCTAssertEqual(Product.SubscriptionPeriod.everyThreeDays.localizedDescription, "3 days")
        XCTAssertEqual(Product.SubscriptionPeriod.weekly.localizedDescription, "1 week")
        XCTAssertEqual(Product.SubscriptionPeriod.everyTwoWeeks.localizedDescription, "2 weeks")
        XCTAssertEqual(Product.SubscriptionPeriod.monthly.localizedDescription, "1 month")
        XCTAssertEqual(Product.SubscriptionPeriod.everySixMonths.localizedDescription, "6 months")
        XCTAssertEqual(Product.SubscriptionPeriod.yearly.localizedDescription, "1 year")
    }
}
