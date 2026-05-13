import Foundation

public actor ExtensionManager {
    private var extensions: [any Extension] = []

    public init() {}

    public func register(_ ext: any Extension) {
        extensions.append(ext)
    }

    public func allTools() -> [any Tool] {
        extensions.flatMap(\.tools)
    }

    public func dispatchEvent(_ event: ExtensionEvent) async throws -> ExtensionResponse? {
        var combinedResponse: ExtensionResponse?
        for ext in extensions {
            if let response = await ext.handleEvent(event) {
                combinedResponse = response
            }
        }
        return combinedResponse
    }
}
