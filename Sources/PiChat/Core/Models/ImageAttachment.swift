import Foundation

public struct ImageAttachment: Sendable, Equatable, Codable, Hashable {
    public let data: Data
    public let format: String

    public init(data: Data, format: String) {
        self.data = data
        self.format = format.lowercased()
    }

    private static let mimeTypes: [String: String] = [
        "png": "image/png",
        "jpg": "image/jpeg",
        "jpeg": "image/jpeg",
        "gif": "image/gif",
        "webp": "image/webp"
    ]

    public var mimeType: String {
        Self.mimeTypes[format] ?? "image/\(format)"
    }

    public var dataURL: String {
        "data:\(mimeType);base64,\(data.base64EncodedString())"
    }
}
