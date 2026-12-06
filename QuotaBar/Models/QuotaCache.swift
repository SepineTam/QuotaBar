import Foundation
import SwiftData

@Model
final class CachedQuota {
    @Attribute(.unique) var providerID: String
    var payload: Data

    init(providerID: String, payload: Data) {
        self.providerID = providerID
        self.payload = payload
    }
}

@MainActor
final class QuotaCache {
    private let container: ModelContainer

    init(inMemory: Bool = false) throws {
        let configuration = ModelConfiguration(
            "QuotaCache",
            isStoredInMemoryOnly: inMemory,
            groupContainer: .none,
            cloudKitDatabase: .none
        )
        container = try ModelContainer(for: CachedQuota.self, configurations: configuration)
        container.mainContext.autosaveEnabled = false
    }

    func snapshot(for provider: QuotaProvider) throws -> QuotaSnapshot? {
        guard let row = try record(for: provider) else { return nil }
        return try JSONDecoder().decode(QuotaSnapshot.self, from: row.payload)
    }

    func save(_ snapshot: QuotaSnapshot, for provider: QuotaProvider) throws {
        let data = try JSONEncoder().encode(snapshot)
        if let row = try record(for: provider) {
            row.payload = data
        } else {
            container.mainContext.insert(CachedQuota(providerID: provider.rawValue, payload: data))
        }
        try commit()
    }

    func remove(for provider: QuotaProvider) throws {
        guard let row = try record(for: provider) else { return }
        container.mainContext.delete(row)
        try commit()
    }

    private func commit() throws {
        do {
            try container.mainContext.save()
        } catch {
            container.mainContext.rollback()
            throw error
        }
    }

    private func record(for provider: QuotaProvider) throws -> CachedQuota? {
        let id = provider.rawValue
        var query = FetchDescriptor<CachedQuota>(predicate: #Predicate { $0.providerID == id })
        query.fetchLimit = 1
        return try container.mainContext.fetch(query).first
    }
}
