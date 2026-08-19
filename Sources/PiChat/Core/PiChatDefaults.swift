import Foundation

public enum PiChatDefaults {
    public static let localBaseURLString = "http://127.0.0.1:5801"

    public static var localBaseURL: URL {
        if let url = URL(string: localBaseURLString) {
            return url
        }
        return URL(fileURLWithPath: "/")
    }
}
