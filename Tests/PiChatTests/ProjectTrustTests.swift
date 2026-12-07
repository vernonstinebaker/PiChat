import Foundation
@testable import PiChat
import Testing

struct ProjectTrustTests {
    @Test func `canonical path collapses trailing slash dot dot and symlinks`() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        let real = base.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let link = base.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        let expected = ProjectTrust.canonicalPath(for: real)
        #expect(ProjectTrust.canonicalPath(for: URL(fileURLWithPath: real.path + "/")) == expected)
        #expect(ProjectTrust.canonicalPath(for: URL(fileURLWithPath: real.path + "/../real")) == expected)
        #expect(ProjectTrust.canonicalPath(for: link) == expected)
        #expect(ProjectTrust.canonicalPath(for: real) == ProjectTrust.canonicalPath(for: real))
    }

    @Test func `is trusted matches exact canonical path only`() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        let parent = base.appendingPathComponent("parent")
        let child = parent.appendingPathComponent("child")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let trusted = [ProjectTrust.canonicalPath(for: parent)]

        #expect(ProjectTrust.isTrusted(parent, in: trusted))
        #expect(!ProjectTrust.isTrusted(child, in: trusted))
        #expect(!ProjectTrust.isTrusted(base, in: trusted))
        #expect(!ProjectTrust.isTrusted(parent, in: []))
    }

    @Test func `is trusted does not fold case`() {
        let mixedCase = URL(fileURLWithPath: "/tmp/ProjectTrust-\(UUID().uuidString)")
        let lowerCase = URL(fileURLWithPath: mixedCase.path.lowercased())

        #expect(!ProjectTrust.isTrusted(lowerCase, in: [ProjectTrust.canonicalPath(for: mixedCase)]))
    }
}
