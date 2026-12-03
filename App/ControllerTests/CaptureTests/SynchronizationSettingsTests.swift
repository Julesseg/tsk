import Foundation
import Testing
import TskCore
import TskNative

@MainActor @Test func missingClientIDPreventsSavingSyncConnection() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SynchronizationStore(manager: TaskManager(replica: TaskChampionReplica(directory: directory)), directory: directory)
    let saved = await store.saveConnection(serverURL: "https://example.test", clientID: "", secret: "test")
    #expect(!saved)
    #expect(store.configurationError?.contains("client ID") == true)
    #expect(try await SyncConfigurationStore(directory: directory).load() == nil)
}
