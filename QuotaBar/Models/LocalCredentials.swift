import Foundation
import SwiftData

@MainActor
protocol CredentialStore {
    func read(_ provider: QuotaProvider) throws -> String?
    func save(_ key: String, for provider: QuotaProvider) throws
    func remove(_ provider: QuotaProvider) throws
}

@Model
final class StoredAPIKey {
    @Attribute(.unique) var providerID: String
    var key: String

    init(providerID: String, key: String) {
        self.providerID = providerID
        self.key = key
    }
}

@MainActor
final class LocalCredentials: CredentialStore {
    private let container: ModelContainer

    init(configuration: ModelConfiguration = ModelConfiguration(
        "QuotaCredentials",
        groupContainer: .none,
        cloudKitDatabase: .none
    )) throws {
        container = try ModelContainer(for: StoredAPIKey.self, configurations: configuration)
        container.mainContext.autosaveEnabled = false
    }

    func read(_ provider: QuotaProvider) throws -> String? {
        try record(for: provider)?.key
    }

    func save(_ key: String, for provider: QuotaProvider) throws {
        if let row = try record(for: provider) {
            row.key = key
        } else {
            container.mainContext.insert(StoredAPIKey(providerID: provider.rawValue, key: key))
        }
        try commit()
    }

    func remove(_ provider: QuotaProvider) throws {
        guard let row = try record(for: provider) else { return }
        container.mainContext.delete(row)
        try commit()
    }

    private func record(for provider: QuotaProvider) throws -> StoredAPIKey? {
        let id = provider.rawValue
        var query = FetchDescriptor<StoredAPIKey>(predicate: #Predicate { $0.providerID == id })
        query.fetchLimit = 1
        return try container.mainContext.fetch(query).first
    }

    private func commit() throws {
        do {
            try container.mainContext.save()
        } catch {
            container.mainContext.rollback()
            throw error
        }
    }
}
