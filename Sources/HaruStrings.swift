import Foundation

// Translated from HaruApp/Resources/AppResources.resx and
// HaruCore/Resources/CoreResources.resx (MIT, FriendsNone/Haru).
// English strings kept verbatim — HARU's UI language on device.
enum HaruStrings {
    static let appTitle = "HARU"
    static let noLocation = "NO LOCATION"
    static let pivotRightNow = "right now"
    static let pivotNext12Hours = "next 12 hours"
    static let pivotNext7Days = "next 7 days"
    static let pageAbout = "about"
    static let pivotChangelog = "changelog"
    static let pageFavorites = "favorites"
    static let pageSearch = "search"
    static let pageSettings = "settings"

    static let labelCondition = "CONDITION"
    static let labelTemperature = "TEMPERATURE"
    static let labelFeelsLike = "FEELS LIKE"
    static let labelHumidity = "HUMIDITY"
    static let labelPrecipitation = "PRECIPITATION"
    static let labelWindSpeed = "WIND SPEED"
    static let labelWindDirection = "WIND DIRECTION"
    static let labelPressure = "PRESSURE"
    static let labelTemp = "TEMP"
    static let labelHum = "HUM"
    static let labelPrec = "PREC"
    static let labelWind = "WIND"
    static let labelAvgHum = "AVG HUM"
    static let labelMaxPrec = "MAX PREC"
    static let labelMaxWind = "MAX WIND"
    static let labelDevelopedBy = "DEVELOPED BY"
    static let labelAppIcon = "APP ICON"
    static let labelWeatherIcons = "WEATHER ICONS"
    static let labelWeatherApi = "WEATHER FORECAST & GEOCODING API"
    static let labelReverseGeocodingApi = "REVERSE GEOCODING API"
    static let madeWithLove = "made with love <3"
    static let haruMeaning = "From Japanese\n晴 (haru)\nmeaning\n\"clear weather\""

    static let appBarFavorites = "favorites"
    static let appBarSearch = "search"
    static let appBarRefresh = "refresh"
    static let appBarSettings = "settings"
    static let appBarAbout = "about"
    static let appBarAddToFavorites = "add to fav."
    static let appBarRemoveFromFavorites = "remove from fav."
    static let appBarSetAsHome = "set as home"
    static let appBarPinToStart = "pin to start"

    static let searchHint = "enter location"
    static let searchButton = "search"
    static let searchCurrentLocation = "use my location"
    static let menuAddFavorite = "add to favorites"
    static let menuRemoveFavorite = "remove from favorites"
    static let menuSetAsHome = "set as home"

    static let settingTemperatureUnit = "Temperature unit"
    static let settingWindSpeedUnit = "Wind speed unit"
    static let settingPrecipitationUnit = "Precipitation unit"
    static let settingBackgroundUpdates = "Allow background updates"
    static let settingLiveTile = "Update live tile"
    static let settingMonochromeTile = "Use monochrome tile icons"
    static let settingNotifications = "Notify when home weather changes"
    static let settingAllFavoritesNotifications = "Notify for all favorite weather changes"
    static let settingLocationService = "Use my location"
    static let settingLocationServiceDescription = "Lets Haru find your location when you tap \"use my location\" on the search page. Your coordinates are sent only to Open-Meteo to fetch the forecast and saved on this phone."
    static let settingClearForecast = "clear saved forecast"
    static let settingClearForecastDescription = "Removes the previously saved forecast, making sure Haru gets the freshest and most up-to-date forecast."

    static func favoritesDescription(max: Int) -> String {
        "All your favorite locations show up here. You can add up to \(max) favorites in search."
    }
    static func forecastAsOf(_ relative: String) -> String {
        "Forecast as of \(relative)"
    }
}

// Translated from HaruCore/UnitHelper.cs (MIT): WMO weather-code
// descriptions, compass directions, relative observation time.
enum HaruFormat {
    static func weatherDescription(code: Int, isDay: Bool) -> String {
        if code <= 1 { return isDay ? "sunny" : "clear" }
        switch code {
        case 2: return "partly cloudy"
        case 3: return "overcast"
        case 45, 48: return "fog"
        case 51: return "light drizzle"
        case 53: return "moderate drizzle"
        case 55: return "heavy drizzle"
        case 56: return "light freezing drizzle"
        case 57: return "dense freezing drizzle"
        case 61: return "light rain"
        case 63: return "moderate rain"
        case 65: return "heavy rain"
        case 66: return "light freezing rain"
        case 67: return "heavy freezing rain"
        case 71: return "light snow"
        case 73: return "moderate snow"
        case 75: return "heavy snow"
        case 77: return "snow grains"
        case 80: return "light rain showers"
        case 81: return "moderate rain showers"
        case 82: return "heavy rain showers"
        case 85: return "light snow showers"
        case 86: return "heavy snow showers"
        case 95: return "thunderstorm"
        case 96: return "light hail"
        case 99: return "heavy hail"
        default: return "unknown"
        }
    }

    private static let directions = ["north", "northeast", "east", "southeast",
                                     "south", "southwest", "west", "northwest"]
    private static let directionsShort = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]

    static func direction(degrees: Double, shorthand: Bool) -> String {
        let normalized = (degrees.truncatingRemainder(dividingBy: 360) + 360)
            .truncatingRemainder(dividingBy: 360)
        let index = Int((normalized / 45).rounded()) % 8
        return shorthand ? directionsShort[index] : directions[index]
    }

    // CoreResources TimeNow/TimeMinute(s)Ago/TimeHour(s)Ago
    static func timeDifference(from observed: Date, now: Date = Date()) -> String {
        let diff = now.timeIntervalSince(observed)
        if diff < 60 { return "now" }
        if diff < 3600 {
            let mins = Int(diff / 60)
            return mins == 1 ? "1 minute ago" : "\(mins) minutes ago"
        }
        if diff < 86400 {
            let hours = Int(diff / 3600)
            return hours == 1 ? "1 hour ago" : "\(hours) hours ago"
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: observed)
    }

    // OpenMeteoModel.cs formatting: temperatures rounded, values with unit.
    static func temperature(celsius: Double, unit: TemperatureUnit) -> String {
        let value = unit == .fahrenheit ? celsius * 9 / 5 + 32 : celsius
        return "\(Int(value.rounded()))°"
    }

    static func wind(kmh: Double, unit: WindSpeedUnit, directionDegrees: Double?) -> String {
        let value: Double
        switch unit {
        case .kmh: value = kmh
        case .ms: value = kmh / 3.6
        case .mph: value = kmh * 0.621371
        case .kn: value = kmh * 0.539957
        }
        var text = "\(trimmed(value)) \(unit.symbol)"
        if let directionDegrees {
            text += " " + direction(degrees: directionDegrees, shorthand: true)
        }
        return text
    }

    static func precipitation(mm: Double, unit: PrecipitationUnit) -> String {
        switch unit {
        case .mm: return "\(trimmed(mm)) mm"
        case .inch: return "\(String(format: "%.2f", mm / 25.4)) in"
        }
    }

    static func trimmed(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return "\(Int(rounded))"
        }
        return String(format: "%.1f", rounded)
    }
}
