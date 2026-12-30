import Foundation
import XCTest
@testable import PermuseCore

final class ProviderSettingsExportTests: XCTestCase {
    func testExportContainsOnlySettingsAllowlistAndPreservesFavorites() throws {
        var provider = Provider(name: "Unit provider", base: "https://unit.test/api/v1/")
        provider.updateCatalog(["zeta", "alpha"])
        provider.useManual("manual/model")
        provider.toggleFavorite("zeta")
        provider.stream = false
        provider.requestUsage = true
        provider.fileParts = true
        provider.responsesForPhotos = true
        provider.modelCapabilities = ["zeta": ModelCapabilities(supportsImages: true, contextWindow: 8192)]
        provider.checked = Date()
        let export = try ProviderSettingsExport(providers: [provider])
        let data = try JSONEncoder().encode(export)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let records = try XCTUnwrap(payload["providers"] as? [[String: Any]])
        let record = try XCTUnwrap(records.first)

        XCTAssertEqual(Set(payload.keys), ["formatVersion", "providers"])
        XCTAssertEqual(payload["formatVersion"] as? Int, 1)
        XCTAssertEqual(Set(record.keys), ["id", "name", "baseURL", "models", "selectedModel", "favoriteModels", "streamResponses", "requestTokenCounts", "acceptOriginalFiles", "responsesForPhotos", "modelCapabilities"])
        XCTAssertEqual(record["id"] as? String, provider.id.uuidString)
        XCTAssertEqual(record["name"] as? String, "Unit provider")
        XCTAssertEqual(record["baseURL"] as? String, "https://unit.test/api/v1")
        XCTAssertEqual(record["models"] as? [String], ["zeta", "alpha", "manual/model"])
        XCTAssertEqual(record["selectedModel"] as? String, "manual/model")
        XCTAssertEqual(record["favoriteModels"] as? [String], ["zeta"])
        XCTAssertEqual(record["streamResponses"] as? Bool, false)
        XCTAssertEqual(record["requestTokenCounts"] as? Bool, true)
        XCTAssertEqual(record["acceptOriginalFiles"] as? Bool, true)
        XCTAssertEqual(record["responsesForPhotos"] as? Bool, true)
        let capabilities = try XCTUnwrap(record["modelCapabilities"] as? [String: [String: Any]])
        XCTAssertEqual(capabilities["zeta"]?["supportsImages"] as? Bool, true)
        XCTAssertEqual(capabilities["zeta"]?["contextWindow"] as? Int, 8192)
        XCTAssertNil(capabilities["alpha"])
        XCTAssertNil(capabilities["manual/model"])
    }

    func testExportMakesMissingCompatibilityDefaultsExplicit() throws {
        let provider = Provider(name: "Defaults", base: "https://unit.test/v1")
        let export = try ProviderSettingsExport(providers: [provider])
        let data = try JSONEncoder().encode(export)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let records = try XCTUnwrap(payload["providers"] as? [[String: Any]])
        let record = try XCTUnwrap(records.first)

        XCTAssertEqual(record["streamResponses"] as? Bool, true)
        XCTAssertEqual(record["requestTokenCounts"] as? Bool, false)
        XCTAssertEqual(record["acceptOriginalFiles"] as? Bool, false)
        XCTAssertEqual(record["responsesForPhotos"] as? Bool, false)
        XCTAssertEqual(record["favoriteModels"] as? [String], [])
        XCTAssertTrue((record["modelCapabilities"] as? [String: Any])?.isEmpty == true)
    }

    func testExportRejectsEmbeddedCredentialsQueriesAndFragmentsWithoutExposingThemInErrors() {
        for base in [
            "https://alice:private-test-secret@unit.test/v1",
            "https://alice@unit.test/v1",
            "https://unit.test/v1?api_key=private-test-secret",
            "https://unit.test/v1#private-test-secret",
            "http://unit.test/v1",
            "invalid private-test-secret"
        ] {
            let provider = Provider(name: "Unsafe endpoint", base: base)
            XCTAssertThrowsError(try ProviderSettingsExport(providers: [provider])) { error in
                XCTAssertFalse(error.localizedDescription.contains("private-test-secret"))
                XCTAssertFalse(error.localizedDescription.contains("alice"))
            }
        }
    }
}
