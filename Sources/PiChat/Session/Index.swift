import Foundation

public struct SessionIndex: Sendable {
    public var directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func scan() async throws -> [PersistedSessionMetadata] {
        let store = JSONLSessionStore(directory: directory)
        return try await store.listSessions()
    }
}
