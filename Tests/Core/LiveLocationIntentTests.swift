import XCTest
@testable import PermuseCore

final class LiveLocationIntentTests: XCTestCase {
    func testWeatherPromptsTriggerLocationAndWeather() {
        XCTAssertTrue(LiveLocationIntent.needsLocation("What's the weather?"))
        XCTAssertTrue(LiveLocationIntent.needsWeather("What's the weather?"))
        XCTAssertTrue(LiveLocationIntent.needsLocation("Is it going to rain today?"))
        XCTAssertTrue(LiveLocationIntent.needsWeather("Is it going to rain today?"))
        XCTAssertTrue(LiveLocationIntent.needsLocation("How hot is it outside right now?"))
        XCTAssertTrue(LiveLocationIntent.needsLocation("Do I need an umbrella tonight?"))
        XCTAssertTrue(LiveLocationIntent.needsLocation("What's the forecast in my area?"))
    }

    func testExplicitCityWeatherDoesNotOverrideWithDeviceLocation() {
        XCTAssertFalse(LiveLocationIntent.needsLocation("What's the weather in Tokyo?"))
        XCTAssertTrue(LiveLocationIntent.needsWeather("What's the weather in Tokyo?"))
        XCTAssertFalse(LiveLocationIntent.needsLocation("Forecast for London tomorrow"))
    }

    func testNearbyAndLocationPromptsTriggerLocationWithoutWeather() {
        XCTAssertTrue(LiveLocationIntent.needsLocation("Where am I right now?"))
        XCTAssertFalse(LiveLocationIntent.needsWeather("Where am I right now?"))
        XCTAssertTrue(LiveLocationIntent.needsLocation("Best coffee near me"))
        XCTAssertFalse(LiveLocationIntent.needsWeather("Best coffee near me"))
        XCTAssertTrue(LiveLocationIntent.needsLocation("What time is it?"))
    }

    func testOrdinaryPromptsDoNotTriggerLocation() {
        XCTAssertFalse(LiveLocationIntent.needsLocation("Write a Swift function to reverse a string"))
        XCTAssertFalse(LiveLocationIntent.needsWeather("Explain how photosynthesis works"))
        XCTAssertFalse(LiveLocationIntent.needsLocation("Hello"))
    }

    func testOpenMeteoWeatherParsing() throws {
        let json = """
        {
          "timezone": "America/New_York",
          "current": {
            "temperature_2m": 20.0,
            "apparent_temperature": 19.5,
            "relative_humidity_2m": 55,
            "weather_code": 2,
            "wind_speed_10m": 16.0,
            "precipitation": 0.0
          },
          "daily": {
            "temperature_2m_max": [24.0],
            "temperature_2m_min": [14.0],
            "precipitation_probability_max": [20]
          }
        }
        """
        let summary = try XCTUnwrap(LiveLocationIntent.parseOpenMeteoWeather(Data(json.utf8)))
        XCTAssertTrue(summary.contains("Partly cloudy"))
        XCTAssertTrue(summary.contains("68°F"))
        XCTAssertTrue(summary.contains("20.0°C"))
        XCTAssertTrue(summary.contains("Humidity: 55%"))
        XCTAssertTrue(summary.contains("Precipitation chance today: 20%"))
        XCTAssertTrue(summary.contains("America/New_York"))
    }
}
