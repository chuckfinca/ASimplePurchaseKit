import StoreKit

@MainActor
final class LiveTransactionListenerProvider: TransactionListenerProvider {
    func listenForTransactions(updateHandler: @escaping @Sendable (VerificationResult<Transaction>) async -> Void) -> Task<Void, Error> {
        Task.detached {
            for await result in Transaction.updates {
                await updateHandler(result)
            }
        }
    }
}

@MainActor
final class LiveAppStoreSyncer: AppStoreSyncer {
    func sync() async throws {
        try await AppStore.sync()
    }
}
