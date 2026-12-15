import Foundation
import SwiftData

/// What the app and the widget share through the App Group (ADR 007, ADR 008).
nonisolated enum SharedStore {
    /// Must match PetCare-Tracker.entitlements and PetCareWidget.entitlements.
    static let appGroupID = "group.ro.acl-smartsoftware.petcaretracker"
    static let premiumKey = "widgetPremium"
    static let languageKey = "appLanguage"
    static let defaults = UserDefaults(suiteName: appGroupID)
    /// True in the widget. Only the widget reads the language from the App Group: the app has its own setting.
    static let isExtension = Bundle.main.bundleURL.pathExtension == "appex"
    /// The language the app copied for the widget ("system", "en" or "ro").
    static var language: String { defaults?.string(forKey: languageKey) ?? "system" }
    static var locale: Locale { language == "system" ? .current : Locale(identifier: language) }

    /// Folder of `Care.store` and `Photos/`; nil when the App Group entitlement is missing.
    static func dataDirectory(files: FileManager = .default) -> URL? {
        files.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent("Library/Application Support/PetCareTracker", isDirectory: true)
    }

    /// The widget only reads; the app remains the single writer (CareStore).
    static func readOnlyContainer() throws -> ModelContainer {
        guard let directory = dataDirectory() else { throw CareError.persistence }
        let schema = Schema(versionedSchema: PetCareSchemaV1.self)
        let configuration = ModelConfiguration(schema: schema, url: directory.appendingPathComponent("Care.store"),
                                               allowsSave: false, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, migrationPlan: PetCareMigrationPlan.self, configurations: [configuration])
    }
}
