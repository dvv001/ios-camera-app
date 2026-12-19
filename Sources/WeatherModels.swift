import Foundation

struct WeatherSnapshot: Equatable {
    let cityName: String
    let conditionDescription: String
    let symbolName: String
    let isDaylight: Bool
    let temperature: Double
    let feelsLike: Double
    let highTemperature: Double
    let lowTemperature: Double
    let humidity: Double          // 0.0 ... 1.0
    let uvIndex: Int
    let uvCategory: String
    let windSpeedKmh: Double
    let windDirection: String
    let visibilityKm: Double
    let pressureHpa: Double
    let pressureTrend: String
    let sunrise: Date?
    let sunset: Date?
    let hourlyForecast: [HourlyWeatherItem]
    let dailyForecast: [DailyWeatherItem]
    let updatedAt: Date
    var weatherCode: Int = 2
    var precipitationMm: Double = 0
    var windDirectionDegrees: Double = 0

}

struct HourlyWeatherItem: Identifiable, Equatable {
    let id: Date
    let hourLabel: String
    let symbolName: String
    let temperature: Double
    let precipitationChance: Double
    let humidity: Double          // 0.0 ... 1.0
    let windSpeedKmh: Double
    var weatherCode: Int = 2
    var windDirectionDegrees: Double = 0
}

struct DailyWeatherItem: Identifiable, Equatable {
    let id: Date
    let dayLabel: String
    let symbolName: String
    let lowTemperature: Double
    let highTemperature: Double
    let precipitationChance: Double
    let averageHumidity: Double   // 0.0 ... 1.0
    let maxWindSpeedKmh: Double
    let isToday: Bool
    var weatherCode: Int = 2
    var windDirectionDegrees: Double = 0
}
