# ASimplePurchaseKit

[![Tests](https://github.com/chuckfinca/ASimplePurchaseKit/actions/workflows/tests.yml/badge.svg)](https://github.com/chuckfinca/ASimplePurchaseKit/actions/workflows/tests.yml)

In-app purchases for SwiftUI, on StoreKit 2. One observable object loads your products, sells them, and says whether
the person has paid. It follows renewals, refunds and purchases approved later, so your views don't have to.

## Use it

Create one service when the app launches, and check again when the app comes to the front:

```swift
import ASimplePurchaseKit
import SwiftUI

@main
struct MyApp: App {
    @StateObject private var store = PurchaseService(config: PurchaseConfig(productIDs: ["com.example.pro.monthly"]))
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            PaywallView()
                .environmentObject(store)
                .onChange(of: scenePhase) { phase in
                    if phase == .active { Task { await store.updateEntitlementStatus() } }
                }
        }
    }
}
```

Then show what it knows:

```swift
struct PaywallView: View {
    @EnvironmentObject private var store: PurchaseService

    var body: some View {
        if store.entitlementStatus.isActive {
            Text("You have Pro")
        } else {
            ForEach(store.availableProducts, id: \.id) { product in
                Button("\(product.displayName), \(product.displayPrice)") {
                    Task { try? await store.purchaseAndFinish(productID: product.id) }
                }
            }
            .disabled(store.isProcessing)
            Button("Restore purchases") { Task { await store.restorePurchases() } }
        }
    }
}
```

`lastFailure` says what went wrong, and a `delegate` receives every event for your own log.

## Consumables

Grant what was bought, then finish the transaction:

```swift
let transaction = try await store.purchase(productID: "com.example.coins.100")
coins += 100
await transaction.finish()
```

One that was interrupted, or approved later by a parent, stays in StoreKit's `Transaction.unfinished`. Go through that
at launch, and grant and finish what you find.

## Install

Add `https://github.com/chuckfinca/ASimplePurchaseKit` in Xcode, or in `Package.swift`:

```swift
.package(url: "https://github.com/chuckfinca/ASimplePurchaseKit", .upToNextMinor(from: "0.2.0"))
```

Requires iOS 16.4 or macOS 13.3, and Xcode 26.

## Good to know

- **There is one entitlement.** Any subscription or lasting purchase makes `entitlementStatus` active; an app that sells
  several separate features needs to look at the transactions itself.
- **Promotional offers are listed, not applied.** They need a signature from your server, which `purchase` can't take
  yet. Introductory offers work; StoreKit applies them itself.
- **Non-renewing subscriptions never run out here**, because StoreKit doesn't know how long they last.

Try it: open `Example/Example.xcodeproj` and run. Its store is a local file, so nothing is charged. The StoreKit tests
live there too, because `SKTestSession` only works inside an app.

[MIT](LICENSE)
