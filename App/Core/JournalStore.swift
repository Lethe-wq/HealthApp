import Foundation
import SwiftData

// Build 5 used SwiftData's implicit 1.0.0 schema. V2 reuses those three
// unchanged entities. Freeze their stored properties when adding future versions.
enum JournalSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [Meal.self, GymPlan.self, GymSession.self] }
}

enum JournalSchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] { JournalSchemaV1.models + [CompleteDay.self] }
}

enum JournalMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [JournalSchemaV1.self, JournalSchemaV2.self] }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: JournalSchemaV1.self, toVersion: JournalSchemaV2.self)]
    }
}

enum JournalStore {
    static func open(configuration: ModelConfiguration = ModelConfiguration(),
                     defaults: UserDefaults = .standard) throws -> ModelContainer {
        let container = try ModelContainer(for: Schema(versionedSchema: JournalSchemaV2.self),
                                           migrationPlan: JournalMigrationPlan.self, configurations: configuration)
        // Older builds kept marks outside the database. A failed transfer can
        // be retried, even if the schema migration already completed.
        if let keys = defaults.stringArray(forKey: "completeDays") {
            let context = ModelContext(container)
            let existing = try Set(context.fetch(FetchDescriptor<CompleteDay>()).map(\.key))
            for key in Set(keys).subtracting(existing) { context.insert(CompleteDay(key)) }
            try context.save()
            defaults.removeObject(forKey: "completeDays")
        }
        return container
    }
}
