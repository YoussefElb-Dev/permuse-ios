import Foundation

/// Pure heuristics for detecting prompts that ask about the user's local weather,
/// time, or nearby surroundings, plus formatting helpers for live location/weather context.
public enum LiveLocationIntent {
    private static let weatherTerms = [
        "weather", "forecast", "temperature", "rain", "raining", "snow", "snowing",
        "wind", "windy", "humid", "humidity", "uv index", "air quality", "aqi",
        "umbrella", "jacket", "sunny", "cloudy", "storm", "degrees outside", "hot outside",
        "cold outside", "warm outside", "chilly", "freezing"
    ]

    private static let nearbyTerms = [
        "near me", "nearby", "around me", "around here", "closest ", "nearest ",
        "local ", "where am i", "my location", "my current location", "what city am i in",
        "what's my location", "whats my location", "my address", "in my area",
        "current time here", "what time is it", "sunset", "sunrise", "traffic near",
        "restaurants near", "coffee near", "food near", "gas near", "pharmacy near",
        "hospital near", "open now near"
    ]

    private static let outsideWeatherTerms = [
        "hot", "cold", "warm", "cool", "chilly", "freezing", "nice", "wet", "dry", "degrees"
    ]

    /// True if the prompt asks about live weather conditions.
    public static func needsWeather(_ prompt: String) -> Bool {
        let lower = normalized(prompt)
        guard !lower.isEmpty else { return false }
        if weatherTerms.contains(where: { containsWordOrPhrase(lower, term: $0) }) {
            return true
        }
        if containsWordOrPhrase(lower, term: "outside") &&
            outsideWeatherTerms.contains(where: { containsWordOrPhrase(lower, term: $0) }) {
            return true
        }
        return false
    }

    /// True if the prompt implicitly depends on the user's current device location
    /// (weather without a specified city, "near me", "where am I", local time, etc.).
    public static func needsLocation(_ prompt: String) -> Bool {
        let lower = normalized(prompt)
        guard !lower.isEmpty else { return false }
        if nearbyTerms.contains(where: { lower.contains($0) }) { return true }
        if needsWeather(lower) {
            // Skip auto-location only if the user explicitly asked for weather "in <Place>"
            // or "for <Place>" (e.g., "weather in Tokyo").
            if hasExplicitPlaceQualifier(lower) { return false }
            return true
        }
        return false
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func containsWordOrPhrase(_ text: String, term: String) -> Bool {
        if term.contains(" ") { return text.contains(term) }
        guard let range = text.range(of: term) else { return false }
        let beforeOK = range.lowerBound == text.startIndex || !text[text.index(before: range.lowerBound)].isLetter
        let afterOK = range.upperBound == text.endIndex || !text[range.upperBound].isLetter
        return beforeOK && afterOK
    }

    private static func hasExplicitPlaceQualifier(_ lower: String) -> Bool {
        let nonPlaceSuffixes = [
            "my area", "my city", "my town", "my location", "my neighborhood",
            "here", "today", "tomorrow", "tonight", "this week", "the next",
            "now", "outside", "this weekend", "the morning", "the afternoon", "the evening"
        ]
        for prep in [" in ", " for ", " at "] {
            guard let range = lower.range(of: prep) else { continue }
            let tail = lower[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            guard !tail.isEmpty else { continue }
            if nonPlaceSuffixes.contains(where: { tail.hasPrefix($0) }) { continue }
            return true
        }
        return false
    }

    /// Parse an Open-Meteo current + daily weather JSON response into a concise readable block.
    public static func parseOpenMeteoWeather(_ data: Data) -> String? {
        struct Current: Decodable {
            let temperature_2m: Double?
            let apparent_temperature: Double?
            let relative_humidity_2m: Double?
            let weather_code: Int?
            let wind_speed_10m: Double?
            let precipitation: Double?
        }
        struct Daily: Decodable {
            let temperature_2m_max: [Double]?
            let temperature_2m_min: [Double]?
            let precipitation_probability_max: [Int]?
        }
        struct Payload: Decodable {
            let current: Current?
            let daily: Daily?
            let timezone: String?
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              let cur = payload.current,
              let tempC = cur.temperature_2m else { return nil }

        let tempF = tempC * 9.0 / 5.0 + 32.0
        var parts: [String] = []
        if let code = cur.weather_code {
            parts.append("Conditions: \(weatherDescription(for: code))")
        }
        parts.append(String(format: "Temperature: %.0f°F (%.1f°C)", tempF, tempC))
        if let feelsC = cur.apparent_temperature {
            let feelsF = feelsC * 9.0 / 5.0 + 32.0
            parts.append(String(format: "Feels like: %.0f°F (%.1f°C)", feelsF, feelsC))
        }
        if let humidity = cur.relative_humidity_2m {
            parts.append(String(format: "Humidity: %.0f%%", humidity))
        }
        if let windKmh = cur.wind_speed_10m {
            let windMph = windKmh * 0.621371
            parts.append(String(format: "Wind: %.0f mph (%.0f km/h)", windMph, windKmh))
        }
        if let precip = cur.precipitation, precip > 0 {
            parts.append(String(format: "Precipitation: %.1f mm", precip))
        }
        if let highC = payload.daily?.temperature_2m_max?.first,
           let lowC = payload.daily?.temperature_2m_min?.first {
            let highF = highC * 9.0 / 5.0 + 32.0
            let lowF = lowC * 9.0 / 5.0 + 32.0
            parts.append(String(format: "Today's range: High %.0f°F (%.0f°C) / Low %.0f°F (%.0f°C)", highF, highC, lowF, lowC))
        }
        if let rainChance = payload.daily?.precipitation_probability_max?.first {
            parts.append("Precipitation chance today: \(rainChance)%")
        }
        if let tz = payload.timezone, !tz.isEmpty {
            parts.append("Timezone: \(tz)")
        }
        return parts.joined(separator: "\n")
    }

    public static func weatherDescription(for wmoCode: Int) -> String {
        switch wmoCode {
        case 0: return "Clear sky"
        case 1: return "Mainly clear"
        case 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Foggy"
        case 51, 53, 55: return "Drizzle"
        case 56, 57: return "Freezing drizzle"
        case 61: return "Light rain"
        case 63: return "Moderate rain"
        case 65: return "Heavy rain"
        case 66, 67: return "Freezing rain"
        case 71: return "Light snow"
        case 73: return "Moderate snow"
        case 75: return "Heavy snow"
        case 77: return "Snow grains"
        case 80, 81, 82: return "Rain showers"
        case 85, 86: return "Snow showers"
        case 95: return "Thunderstorm"
        case 96, 99: return "Thunderstorm with hail"
        default: return "Code \(wmoCode)"
        }
    }

    public static func openMeteoURL(latitude: Double, longitude: Double) -> URL? {
        let posix = Locale(identifier: "en_US_POSIX")
        let lat = String(format: "%.2f", locale: posix, latitude)
        let lon = String(format: "%.2f", locale: posix, longitude)
        return URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m,precipitation&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max&timezone=auto&forecast_days=1")
    }
}
