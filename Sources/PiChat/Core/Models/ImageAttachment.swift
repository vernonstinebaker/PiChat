import Foundation

public struct ImageAttachment: Sendable, Equatable, Codable, Hashable {
    public let data: Data
    public let format: String

    public init(data: Data, format: String) {
        self.data = data
        self.format = format.lowercased()
    }

    public var mimeType: String {
        switch format {
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "gif": "image/gif"
        case "webp": "image/webp"
        default: "image/\(format)"
        }
    }

    public var dataURL: String {
        "data:\(mimeType);base64,\(data.base64EncodedString())"
    }
}
