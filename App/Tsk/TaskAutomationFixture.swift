#if DEBUG
import Foundation
import TskNative
import TskCore

func runTaskAutomationFixture() async throws {
    let environment = ProcessInfo.processInfo.environment
    guard let action = environment["TSK_TEST_INTENT_ACTION"] else { return }
    guard let rawID = environment["TSK_TEST_INTENT_TARGET_UUID"], let id = UUID(uuidString: rawID) else { throw CocoaError(.coderInvalidValue) }
    let directory = try TaskChampionSession.directory(testName: environment["TSK_TEST_REPLICA_NAME"])
    let manager = try await TaskChampionSession.open(directory: directory)
    let entity = IntentTaskEntity(try await manager.task(id: id))
    if action == "complete" {
        _ = try await CompleteTaskIntent(task: entity).perform()
    } else if action == "delete" {
        _ = try await DeleteTaskIntent(task: entity).perform()
    } else {
        guard let rawDate = environment["TSK_TEST_INTENT_DATE"], let timestamp = Double(rawDate), ["planned", "deadline"].contains(action) else { throw CocoaError(.coderInvalidValue) }
        _ = try await ModifyTaskIntent(task: entity, scheduled: action == "planned" ? Date(timeIntervalSince1970: timestamp) : nil, deadline: action == "deadline" ? Date(timeIntervalSince1970: timestamp) : nil).perform()
    }
}
#endif
