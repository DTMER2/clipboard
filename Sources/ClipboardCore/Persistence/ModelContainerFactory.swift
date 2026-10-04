import Foundation
import SwiftData

public enum ModelContainerFactory {
    public static func makePersistentContainer(containerURL: URL = AppConstants.sharedContainerURL()) throws -> ModelContainer {
        try FileManager.default.createDirectory(at: containerURL, withIntermediateDirectories: true)
        let storeURL = containerURL.appendingPathComponent("ClipboardHistory.store")
        let configuration = ModelConfiguration(url: storeURL, cloudKitDatabase: .none)
        return try ModelContainer(for: ClipboardItem.self, configurations: configuration)
    }

    public static func makeInMemoryContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: ClipboardItem.self, configurations: configuration)
    }
}
