import Foundation

struct WeatherSnapshot: Identifiable {
    let id = UUID()
    var cityName: String
    var temperature: Double
    var apparentTemperature: Double
    var humidity: Int
    var windSpeed: Double
    var weatherCode: Int
    var isDay: Bool
    var hourly: [HourlyForecast]
    var daily: [DailyForecast]

    var conditionText: String { WeatherCodeMapper.text(for: weatherCode) }
    var symbolName: String { WeatherCodeMapper.symbol(for: weatherCode, isDay: isDay) }
}

struct HourlyForecast: Identifiable {
    let id = UUID()
    var time: String
    var temperature: Double
    var weatherCode: Int
    var precipitationProbability: Int
    var symbolName: String { WeatherCodeMapper.symbol(for: weatherCode, isDay: true) }
}

struct DailyForecast: Identifiable {
    let id = UUID()
    var date: String
    var weatherCode: Int
    var tempMax: Double
    var tempMin: Double
    var precipitationProbabilityMax: Int
    var symbolName: String { WeatherCodeMapper.symbol(for: weatherCode, isDay: true) }
}

enum WeatherCodeMapper {
    static func text(for code: Int) -> String {
        switch code {
        case 0: return "晴"
        case 1: return "晴间多云"
        case 2: return "多云"
        case 3: return "阴"
        case 45, 48: return "雾"
        case 51, 53, 55: return "毛毛雨"
        case 56, 57: return "冻毛毛雨"
        case 61, 63, 65: return "雨"
        case 66, 67: return "冻雨"
        case 71, 73, 75, 77: return "雪"
        case 80, 81, 82: return "阵雨"
        case 85, 86: return "阵雪"
        case 95: return "雷阵雨"
        case 96, 99: return "雷阵雨伴冰雹"
        default: return "未知"
        }
    }

    static func symbol(for code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 56, 57: return "cloud.drizzle.fill"
        case 61, 63, 65, 66, 67, 80, 81, 82: return "cloud.rain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}

// MARK: - Open-Meteo response (parallel arrays)

struct OpenMeteoResponse: Decodable {
    struct Current: Decodable {
        let temperature2m: Double
        let relativeHumidity2m: Int
        let apparentTemperature: Double
        let isDay: Int
        let weatherCode: Int
        let windSpeed10m: Double
        enum CodingKeys: String, CodingKey {
            case temperature2m = "temperature_2m"
            case relativeHumidity2m = "relative_humidity_2m"
            case apparentTemperature = "apparent_temperature"
            case isDay = "is_day"
            case weatherCode = "weather_code"
            case windSpeed10m = "wind_speed_10m"
        }
    }
    struct Hourly: Decodable {
        let time: [String]
        let temperature2m: [Double]
        let weatherCode: [Int]
        let precipitationProbability: [Int?]
        enum CodingKeys: String, CodingKey {
            case time
            case temperature2m = "temperature_2m"
            case weatherCode = "weather_code"
            case precipitationProbability = "precipitation_probability"
        }
    }
    struct Daily: Decodable {
        let time: [String]
        let weatherCode: [Int]
        let temperature2mMax: [Double]
        let temperature2mMin: [Double]
        let precipitationProbabilityMax: [Int?]
        enum CodingKeys: String, CodingKey {
            case time
            case weatherCode = "weather_code"
            case temperature2mMax = "temperature_2m_max"
            case temperature2mMin = "temperature_2m_min"
            case precipitationProbabilityMax = "precipitation_probability_max"
        }
    }
    let current: Current
    let hourly: Hourly
    let daily: Daily
}
