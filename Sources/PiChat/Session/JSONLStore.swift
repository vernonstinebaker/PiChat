import Foundation

public final class JSONLSessionStore: SessionPersistence {
    private let directory: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directory: URL) {
        self.directory = directory
        encoder = JSONEncoder()
        decoder = JSONDecoder()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func readSession(id: UUID) async throws -> PersistedSession? {
        let url = fileURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        return try decoder.decode(PersistedSession.self, from: data)
    }

    public func writeSession(_ data: PersistedSession) async throws {
        let url = fileURL(for: data.id)
        let json = try encoder.encode(data)
        try json.write(to: url, options: .atomic)
    }

    public func deleteSession(id: UUID) async throws {
        let url = fileURL(for: id)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public func listSessions() async throws -> [PersistedSessionMetadata] {
        let files = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey]
        )
        var metadata: [PersistedSessionMetadata] = []
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url) else { continue }
            guard let session = try? decoder.decode(PersistedSession.self, from: data) else { continue }
            let attrs = try? url.resourceValues(forKeys: [
                .contentModificationDateKey, .creationDateKey
            ])
            metadata.append(PersistedSessionMetadata(
                id: session.id,
                title: session.title,
                messageCount: session.messages.count,
                createdAt: attrs?.creationDate ?? session.createdAt,
                updatedAt: attrs?.contentModificationDate ?? session.updatedAt
            ))
        }
        return metadata.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func fileURL(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).json")
    }
}
