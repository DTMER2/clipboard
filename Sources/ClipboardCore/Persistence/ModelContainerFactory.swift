import Foundation
import SwiftData

public enum ModelContainerFactory {
    public static func makePersistentContainer() throws -> ModelContainer {
        let storeURL = AppConstants.sharedContainerURL().appendingPathComponent("ClipboardHistory.store")
        let configuration = ModelConfiguration(url: storeURL)
        return try ModelContainer(for: ClipboardItem.self, configurations: configuration)
    }

    public static func makeInMemoryContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: ClipboardItem.self, configurations: configuration)
    }
}
