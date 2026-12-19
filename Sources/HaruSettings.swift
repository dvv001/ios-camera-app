import CoreLocation
import Foundation
import Observation

// Translated from HaruCore/HaruSettings.cs + SettingsKeys.cs +
// Place.cs + Helpers/FavoritesHelper.cs (MIT, FriendsNone/Haru).
// WP isolated storage -> UserDefaults. Live tile / background agent
// toggles are stored like HARU; iOS has no live tile, so those two
// are inert (noted in about/settings report).

struct HaruPlace: Codable, Identifiable, Equatable, Hashable {
    var name: String
    var countryCode: String?
    var latitude: Double
    var longitude: Double

    var id: String { "\(latitude),\(longitude)" }
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
    // Place.cs NameLong: "Name, CC"
    var nameLong: String {
        if let countryCode, !countryCode.isEmpty {
            return "\(name), \(countryCode)"
        }
        return name
    }
    // Place.cs Coordinates: "lat, lon" 4dp invariant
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
final class HaruSettings {
    static let maxFavorites = 6 // HaruSettings.MaxFavorites

    var temperatureUnit: TemperatureUnit {
        didSet { defaults.set(temperatureUnit.rawValue, forKey: Keys.temperatureUnit) }
    }
    var windSpeedUnit: WindSpeedUnit {
        didSet { defaults.set(windSpeedUnit.rawValue, forKey: Keys.windSpeedUnit) }
    }
    var precipitationUnit: PrecipitationUnit {
        didSet { defaults.set(precipitationUnit.rawValue, forKey: Keys.precipitationUnit) }
    }
    var backgroundUpdates: Bool {
        didSet { defaults.set(backgroundUpdates, forKey: Keys.backgroundUpdate) }
    }
    var liveTile: Bool {
        didSet { defaults.set(liveTile, forKey: Keys.liveTile) }
    }
    var monochromeTile: Bool {
        didSet { defaults.set(monochromeTile, forKey: Keys.monochromeTile) }
    }
    var notifications: Bool {
        didSet { defaults.set(notifications, forKey: Keys.notification) }
    }
    var allFavoritesNotifications: Bool {
        didSet { defaults.set(allFavoritesNotifications, forKey: Keys.allFavoritesNotification) }
    }
    var locationService: Bool {
        didSet { defaults.set(locationService, forKey: Keys.locationService) }
    }
    var home: HaruPlace? {
        didSet { save(home, forKey: Keys.location) }
    }
    var favorites: [HaruPlace] {
        didSet { save(favorites, forKey: Keys.favorites) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let location = "Location"
        static let temperatureUnit = "TemperatureUnit"
        static let windSpeedUnit = "WindSpeedUnit"
        static let precipitationUnit = "PrecipitationUnit"
        static let backgroundUpdate = "BackgroundUpdateEnable"
        static let liveTile = "LiveTileEnable"
        static let monochromeTile = "MonochromeTileEnable"
        static let notification = "NotificationEnable"
        static let allFavoritesNotification = "AllFavoritesNotificationEnable"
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
        backgroundUpdates = defaults.object(forKey: Keys.backgroundUpdate) as? Bool ?? true
        liveTile = defaults.object(forKey: Keys.liveTile) as? Bool ?? true
        monochromeTile = defaults.bool(forKey: Keys.monochromeTile)
        notifications = defaults.bool(forKey: Keys.notification)
        allFavoritesNotifications = defaults.bool(forKey: Keys.allFavoritesNotification)
        locationService = defaults.object(forKey: Keys.locationService) as? Bool ?? true
        home = Self.load(HaruPlace.self, key: Keys.location)
        favorites = Self.load([HaruPlace].self, key: Keys.favorites) ?? []
    }

    // FavoritesHelper.cs behavior
    func isFavorite(_ place: HaruPlace) -> Bool {
        favorites.contains { $0.id == place.id }
    }

    @discardableResult
    func toggleFavorite(_ place: HaruPlace) -> Bool {
        if let index = favorites.firstIndex(where: { $0.id == place.id }) {
            favorites.remove(at: index)
            return false
        }
        guard favorites.count < Self.maxFavorites else { return false }
        favorites.append(place)
        return true
    }

    func removeFavorite(_ place: HaruPlace) {
        favorites.removeAll { $0.id == place.id }
    }

    func setHome(_ place: HaruPlace) {
        home = place
    }

    func isHome(_ place: HaruPlace) -> Bool {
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
