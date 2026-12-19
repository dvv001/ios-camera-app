import CoreLocation
import Foundation
import Observation

// App settings persisted in UserDefaults: units, home place,
// favorites (max 6), location-service opt-in.

struct WeatherPlace: Codable, Identifiable, Equatable, Hashable {
    var name: String
    var countryCode: String?
    var latitude: Double
    var longitude: Double

    var id: String { "\(latitude),\(longitude)" }
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
    // Display name: "Name, CC"
    // Older saved/search results may carry the Chinese name; the
    // Metro Pivot title uses the English city name.
    var displayName: String { name == "深圳" ? "Shenzhen" : name }
    var nameLong: String {
        if let countryCode, !countryCode.isEmpty {
            return "\(displayName), \(countryCode)"
        }
        return displayName
    }
    // Coordinates: "lat, lon" 4dp
    var coordinates: String {
        String(format: "%.4f, %.4f", latitude, longitude)
    }
}

enum TemperatureUnit: String, CaseIterable {
    case celsius, fahrenheit
    var displayName: String { self == .celsius ? "Celsius (°C)" : "Fahrenheit (°F)" }
}

enum WindSpeedUnit: String, CaseIterable {
    case kmh, ms, mph, kn
    var displayName: String {
        switch self {
        case .kmh: return "Kilometers per hour (km/h)"
        case .ms: return "Meters per second (m/s)"
        case .mph: return "Miles per hour (mph)"
        case .kn: return "Knots (kn)"
        }
    }
    var symbol: String {
        switch self {
        case .kmh: return "km/h"
        case .ms: return "m/s"
        case .mph: return "mph"
        case .kn: return "kn"
        }
    }
}

enum PrecipitationUnit: String, CaseIterable {
    case mm, inch
    var displayName: String { self == .mm ? "Millimeters (mm)" : "Inches (in)" }
}

@Observable
@MainActor
final class AppSettings {
    static let maxFavorites = 6

    var temperatureUnit: TemperatureUnit {
        didSet { defaults.set(temperatureUnit.rawValue, forKey: Keys.temperatureUnit) }
    }
    var windSpeedUnit: WindSpeedUnit {
        didSet { defaults.set(windSpeedUnit.rawValue, forKey: Keys.windSpeedUnit) }
    }
    var precipitationUnit: PrecipitationUnit {
        didSet { defaults.set(precipitationUnit.rawValue, forKey: Keys.precipitationUnit) }
    }
    var locationService: Bool {
        didSet { defaults.set(locationService, forKey: Keys.locationService) }
    }
    var home: WeatherPlace? {
        didSet { save(home, forKey: Keys.location) }
    }
    var favorites: [WeatherPlace] {
        didSet { save(favorites, forKey: Keys.favorites) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let location = "Location"
        static let temperatureUnit = "TemperatureUnit"
        static let windSpeedUnit = "WindSpeedUnit"
        static let precipitationUnit = "PrecipitationUnit"
        static let locationService = "LocationServiceEnable"
        static let favorites = "Favorites"
    }

    init() {
        temperatureUnit = TemperatureUnit(
            rawValue: defaults.string(forKey: Keys.temperatureUnit) ?? "") ?? .celsius
        windSpeedUnit = WindSpeedUnit(
            rawValue: defaults.string(forKey: Keys.windSpeedUnit) ?? "") ?? .kmh
        precipitationUnit = PrecipitationUnit(
            rawValue: defaults.string(forKey: Keys.precipitationUnit) ?? "") ?? .mm
        locationService = defaults.object(forKey: Keys.locationService) as? Bool ?? true
        home = Self.load(WeatherPlace.self, key: Keys.location)
        favorites = Self.load([WeatherPlace].self, key: Keys.favorites) ?? []
    }

    // Favorites
    func isFavorite(_ place: WeatherPlace) -> Bool {
        favorites.contains { $0.id == place.id }
    }

    @discardableResult
    func toggleFavorite(_ place: WeatherPlace) -> Bool {
        if let index = favorites.firstIndex(where: { $0.id == place.id }) {
            favorites.remove(at: index)
            return false
        }
        guard favorites.count < Self.maxFavorites else { return false }
        favorites.append(place)
        return true
    }

    func removeFavorite(_ place: WeatherPlace) {
        favorites.removeAll { $0.id == place.id }
    }

    func setHome(_ place: WeatherPlace) {
        home = place
    }

    func isHome(_ place: WeatherPlace) -> Bool {
        home?.id == place.id
    }

    // SettingsPage clear saved forecast
    func clearSavedForecast() {
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix("forecastCache") {
            defaults.removeObject(forKey: key)
        }
    }

    private func save<T: Encodable>(_ value: T?, forKey key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
