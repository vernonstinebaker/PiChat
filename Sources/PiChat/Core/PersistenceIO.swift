import Foundation

public actor PersistenceIO {
    public init() {}

    public func readData(from url: URL) throws -> Data {
        try Data(contentsOf: url)
    }

    public func writeData(_ data: Data, to url: URL) throws {
        try data.write(to: url)
    }

    public func deleteFile(at url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }

    public func contentsOfDirectory(
        at url: URL,
        includingPropertiesForKeys keys: [URLResourceKey]? = nil
    ) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys)
    }

    public func createDirectory(at url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    public func fileExists(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    public var temporaryDirectory: URL {
        FileManager.default.temporaryDirectory
    }

    public func readString(from url: URL, encoding: String.Encoding = .utf8) throws -> String {
        let data = try readData(from: url)
        guard let string = String(data: data, encoding: encoding) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return string
    }

    // MARK: - Session persistence

    private var sessionDir: URL {
        get throws {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask
            ).first ?? FileManager.default.temporaryDirectory
            let dir = appSupport.appendingPathComponent("PiChat/Sessions")
            try createDirectory(at: dir)
            return dir
        }
    }

    public func saveSessionData(_ data: SessionData) throws {
        let json = try JSONEncoder().encode(data)
        let url = try sessionDir.appendingPathComponent("\(data.id).json")
        try writeData(json, to: url)
    }

    public func loadSessionData(id: UUID) throws -> SessionData? {
        let url = try sessionDir.appendingPathComponent("\(id.uuidString).json")
        guard fileExists(at: url) else { return nil }
        let data = try readData(from: url)
        return try JSONDecoder().decode(SessionData.self, from: data)
    }

    public func deleteSessionFile(id: UUID) throws {
        let url = try sessionDir.appendingPathComponent("\(id.uuidString).json")
        try deleteFile(at: url)
    }

    public func listSessionFiles() throws -> [SessionManifest] {
        let dir = try sessionDir
        let files = try contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])
        return files.compactMap { url in
            guard url.pathExtension == "json" else { return nil }
            let idString = url.deletingPathExtension().lastPathComponent
            guard let id = UUID(uuidString: idString) else { return nil }
            let attrs = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            return SessionManifest(
                id: id,
                fileURL: url,
                modifiedAt: attrs?.contentModificationDate ?? Date()
            )
        }.sorted { $0.modifiedAt > $1.modifiedAt }
    }
}
