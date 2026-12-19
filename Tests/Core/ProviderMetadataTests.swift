import Foundation
import XCTest
@testable import PermuseCore

final class ProviderMetadataTests: XCTestCase {
    func testCatalogReadsOnlyExplicitImageAndContextMetadata() throws {
        let data = Data(#"{"data":[{"id":"lab/vision","architecture":{"input_modalities":["text","image"]},"context_length":32768},{"id":"lab/audio","architecture":{"input_modalities":["text","audio"]},"context_length":8192},{"id":"lab/unknown"}]}"#.utf8)
        let catalog = try Wire.modelCatalog(data)

        XCTAssertEqual(catalog.models, ["lab/audio", "lab/unknown", "lab/vision"])
        XCTAssertEqual(catalog.capabilities["lab/vision"], ModelCapabilities(supportsImages: true, contextWindow: 32768))
        XCTAssertEqual(catalog.capabilities["lab/audio"], ModelCapabilities(supportsImages: false, contextWindow: 8192))
        XCTAssertNil(catalog.capabilities["lab/unknown"])
        XCTAssertEqual(try Wire.models(data), catalog.models)
    }

    func testTopLevelAndNormalizedModalitiesDoNotMisclassifyVisionModels() throws {
        let data = Data(#"{"data":[{"id":"v","input_modalities":["text","IMAGE"]},{"id":"a","architecture":{"input_modalities":[" Image "]}},{"id":"b","input_modalities":["text"]},{"id":"c","input_modalities":[]}]}"#.utf8)
        let catalog = try Wire.modelCatalog(data)
        XCTAssertEqual(catalog.capabilities["v"]?.supportsImages, true)
        XCTAssertEqual(catalog.capabilities["a"]?.supportsImages, true)
        XCTAssertEqual(catalog.capabilities["b"]?.supportsImages, false)
        XCTAssertNil(catalog.capabilities["c"]?.supportsImages)
    }

    func testMalformedOptionalMetadataDoesNotBreakModelDiscovery() throws {
        let data = Data(#"{"data":[{"id":"context-only","architecture":{"input_modalities":[]},"context_length":4096},{"id":"images-only","architecture":{"input_modalities":["image"]},"context_length":-10},{"id":"malformed","architecture":{"input_modalities":"text,image"},"context_length":"8192"},{"id":"empty-modality","architecture":{"input_modalities":[""]},"context_length":0},{"id":"wrong-architecture","architecture":42,"context_length":true}]}"#.utf8)
        let catalog = try Wire.modelCatalog(data)

        XCTAssertEqual(catalog.models.count, 5)
        XCTAssertEqual(catalog.capabilities["context-only"], ModelCapabilities(supportsImages: nil, contextWindow: 4096))
        XCTAssertEqual(catalog.capabilities["images-only"], ModelCapabilities(supportsImages: true, contextWindow: nil))
        XCTAssertNil(catalog.capabilities["malformed"])
        XCTAssertNil(catalog.capabilities["empty-modality"])
        XCTAssertNil(catalog.capabilities["wrong-architecture"])
    }

    func testPlainCatalogPreservesExistingIDRulesAndUnknownCapabilities() throws {
        let data = Data(#"{"data":[{"id":"z"},{"id":"alpha"},{"id":" z "},{"id":""}]}"#.utf8)
        let catalog = try Wire.modelCatalog(data)

        XCTAssertEqual(catalog.models, ["alpha", "z"])
        XCTAssertTrue(catalog.capabilities.isEmpty)
        XCTAssertThrowsError(try Wire.modelCatalog(Data(#"{"data":[]}"#.utf8)))
        XCTAssertThrowsError(try Wire.modelCatalog(Data(#"{"data":[{"context_length":8192}]}"#.utf8)))
    }

    func testDuplicateCatalogEntriesKeepAvailableMetadata() throws {
        let data = Data(#"{"data":[{"id":"same","architecture":{"input_modalities":["image"]}},{"id":"same","context_length":4096},{"id":"same"}]}"#.utf8)
        let catalog = try Wire.modelCatalog(data)

        XCTAssertEqual(catalog.models, ["same"])
        XCTAssertEqual(catalog.capabilities["same"], ModelCapabilities(supportsImages: true, contextWindow: 4096))
    }

    func testExistingPortalConformerGetsMetadataFreeDiscoveryFallback() async throws {
        let portal: PortalServing = LegacyCatalogPortal()
        let base = try XCTUnwrap(URL(string: "https://fixture.invalid/v1"))
        let catalog = try await portal.discoverCatalog(base: base, key: "")

        XCTAssertEqual(catalog.models, ["legacy/model"])
        XCTAssertTrue(catalog.capabilities.isEmpty)
    }
}

private struct LegacyCatalogPortal: PortalServing {
    func discover(base: URL, key: String) async throws -> [String] { ["legacy/model"] }

    func reply(base: URL, key: String, model: String, context: [Turn], stream: Bool, effort: ReasoningEffort?,
               requestUsage: Bool, receive: @escaping @Sendable (String) async -> Void) async throws -> ReplyInfo {
        ReplyInfo()
    }
}
