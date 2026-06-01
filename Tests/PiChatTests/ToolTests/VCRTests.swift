import Foundation
import XCTest
@testable import PIChat

// MARK: - VCR Tests

final class VCRTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        VCRProtocol.reset()
        super.tearDown()
    }

    // MARK: - Recording

    func testVCRRecordsRequestToCassette() async throws {
        let cassetteURL = tempDir.appendingPathComponent("test_record.json")

        // Configure VCR in record mode
        VCRProtocol.configure(mode: .record, cassetteURL: cassetteURL)

        // Create a URLSession with VCR protocol
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [VCRProtocol.self]
        let session = URLSession(configuration: config)

        // Make a request to a known endpoint (httpbin.org/get)
        let request = URLRequest(url: URL(string: "https://httpbin.org/get")!)
        let (data, response) = try await session.data(for: request)

        // Verify we got a real response
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertTrue(data.count > 0)

        // Verify cassette was created
        XCTAssertTrue(FileManager.default.fileExists(atPath: cassetteURL.path))

        // Load and verify cassette contents
        let cassetteData = try Data(contentsOf: cassetteURL)
        let cassette = try JSONDecoder().decode(VCRCassette.self, from: cassetteData)
        XCTAssertEqual(cassette.interactions.count, 1)
        XCTAssertEqual(cassette.interactions[0].request.url, "https://httpbin.org/get")
        XCTAssertEqual(cassette.interactions[0].response.statusCode, 200)
        XCTAssertTrue(cassette.interactions[0].response.body.count > 0)
    }

    // MARK: - Playback

    func testVCRPlaysBackRecordedResponse() async throws {
        let cassetteURL = tempDir.appendingPathComponent("test_playback.json")

        // Pre-seed a cassette
        let cassette = VCRCassette(interactions: [
            VCRInteraction(
                request: VCRRequest(url: "https://example.com/test", method: "GET", headers: [:], body: nil),
                response: VCRResponse(statusCode: 200, headers: ["Content-Type": "application/json"], body: Data("{\"status\": \"ok\"}".utf8))
            )
        ])
        let cassetteData = try JSONEncoder().encode(cassette)
        try cassetteData.write(to: cassetteURL)

        // Configure VCR in playback mode
        VCRProtocol.configure(mode: .playback, cassetteURL: cassetteURL)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [VCRProtocol.self]
        let session = URLSession(configuration: config)

        let request = URLRequest(url: URL(string: "https://example.com/test")!)
        let (data, response) = try await session.data(for: request)

        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(data, Data("{\"status\": \"ok\"}".utf8))
    }

    // MARK: - Passthrough

    func testVCRPassthroughAllowsNormalNetwork() async throws {
        let cassetteURL = tempDir.appendingPathComponent("test_passthrough.json")

        // Configure VCR in passthrough mode
        VCRProtocol.configure(mode: .passthrough, cassetteURL: cassetteURL)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [VCRProtocol.self]
        let session = URLSession(configuration: config)

        let request = URLRequest(url: URL(string: "https://httpbin.org/get")!)
        let (data, response) = try await session.data(for: request)

        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertTrue(data.count > 0)

        // Cassette should not be created in passthrough mode
        XCTAssertFalse(FileManager.default.fileExists(atPath: cassetteURL.path))
    }

    // MARK: - Multiple interactions

    func testVCRCassetteStoresMultipleInteractions() async throws {
        let cassetteURL = tempDir.appendingPathComponent("test_multi.json")

        // Pre-seed a cassette with multiple interactions
        let cassette = VCRCassette(interactions: [
            VCRInteraction(
                request: VCRRequest(url: "https://example.com/first", method: "GET", headers: [:], body: nil),
                response: VCRResponse(statusCode: 200, headers: [:], body: Data("first".utf8))
            ),
            VCRInteraction(
                request: VCRRequest(url: "https://example.com/second", method: "GET", headers: [:], body: nil),
                response: VCRResponse(statusCode: 201, headers: [:], body: Data("second".utf8))
            )
        ])
        let cassetteData = try JSONEncoder().encode(cassette)
        try cassetteData.write(to: cassetteURL)

        VCRProtocol.configure(mode: .playback, cassetteURL: cassetteURL)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [VCRProtocol.self]
        let session = URLSession(configuration: config)

        let (data1, response1) = try await session.data(for: URLRequest(url: URL(string: "https://example.com/first")!))
        XCTAssertEqual((response1 as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(data1, Data("first".utf8))

        let (data2, response2) = try await session.data(for: URLRequest(url: URL(string: "https://example.com/second")!))
        XCTAssertEqual((response2 as? HTTPURLResponse)?.statusCode, 201)
        XCTAssertEqual(data2, Data("second".utf8))
    }
}
