import ASimplePurchaseKit
import SwiftUI

@main
struct ExampleApp: App {
    @StateObject private var store = PurchaseService(config: PurchaseConfig(productIDs: [
        "com.example.pro.monthly",
        "com.example.pro.yearly",
        "com.example.pro.lifetime",
    ]))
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

struct PaywallView: View {
    @EnvironmentObject private var store: PurchaseService

    var body: some View {
        NavigationStack {
            List {
                if store.entitlementStatus.isActive {
                    Label("You have Pro", systemImage: "checkmark.seal.fill")
                } else {
                    ForEach(store.availableProducts, id: \.id) { product in
                        Button("\(product.displayName), \(product.displayPrice)") {
                            Task { try? await store.purchaseAndFinish(productID: product.id) }
                        }
                    }
                    Button("Restore purchases") {
                        Task { await store.restorePurchases() }
                    }
                }
                if let failure = store.lastFailure, failure.error != .purchaseCancelled {
                    Text(failure.error.localizedDescription).foregroundStyle(.red)
                }
            }
            .disabled(store.isProcessing)
            .navigationTitle("Pro")
        }
    }
}
