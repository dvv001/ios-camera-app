import Foundation
import SwiftUI
import WeatherKit

struct WeatherSnapshot: Equatable {
    let cityName: String
    let condition: WeatherCondition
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

    var globalDailyMin: Double {
        dailyForecast.map(\.lowTemperature).min() ?? lowTemperature
    }

    var globalDailyMax: Double {
        dailyForecast.map(\.highTemperature).max() ?? highTemperature
    }

    var metrics: [WeatherMetricItem] {
        [
            WeatherMetricItem(
                title: "体感温度",
                systemImage: "thermometer.medium",
                value: "\(Int(feelsLike.rounded()))°",
                subtitle: feelsLike > temperature + 1 ? "体感偏热" : (feelsLike < temperature - 1 ? "风寒偏凉" : "与实际温度相近")
            ),
            WeatherMetricItem(
                title: "湿度",
                systemImage: "humidity.fill",
                value: "\(Int((humidity * 100).rounded()))%",
                subtitle: humidity > 0.7 ? "空气较潮湿" : (humidity < 0.35 ? "空气较干燥" : "舒适区间")
            ),
            WeatherMetricItem(
                title: "紫外线指数",
                systemImage: "sun.max.fill",
                value: "\(uvIndex)",
                subtitle: uvCategory
            ),
            WeatherMetricItem(
                title: "风速",
                systemImage: "wind",
                value: "\(Int(windSpeedKmh.rounded())) km/h",
                subtitle: "风向 \(windDirection)"
            ),
            WeatherMetricItem(
                title: "能见度",
                systemImage: "eye.fill",
                value: String(format: "%.1f km", visibilityKm),
                subtitle: visibilityKm >= 10 ? "视野清晰" : "视野一般"
            ),
            WeatherMetricItem(
                title: "气压",
                systemImage: "gauge.with.dots.needle.bottom.50percent",
                value: "\(Int(pressureHpa.rounded())) hPa",
                subtitle: pressureTrend
            ),
            WeatherMetricItem(
                title: "日出",
                systemImage: "sunrise.fill",
                value: sunrise.map(Self.timeFormatter.string) ?? "--:--",
                subtitle: "清晨"
            ),
            WeatherMetricItem(
                title: "日落",
                systemImage: "sunset.fill",
                value: sunset.map(Self.timeFormatter.string) ?? "--:--",
                subtitle: "傍晚"
            )
        ]
    }

    var skyGradientColors: [Color] {
        SkyTheme.colors(for: condition, isDaylight: isDaylight)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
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

struct WeatherMetricItem: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let systemImage: String
    let value: String
    let subtitle: String
}

enum SkyTheme {
    static func colors(for condition: WeatherCondition, isDaylight: Bool) -> [Color] {
        switch condition {
        case .clear, .mostlyClear, .hot:
            if isDaylight {
                return [Color(red: 0.14, green: 0.44, blue: 0.78), Color(red: 0.35, green: 0.65, blue: 0.90)]
            } else {
                return [Color(red: 0.05, green: 0.09, blue: 0.22), Color(red: 0.14, green: 0.20, blue: 0.38)]
            }
        case .partlyCloudy, .mostlyCloudy, .cloudy, .foggy, .haze, .smoky, .blowingDust:
            if isDaylight {
                return [Color(red: 0.29, green: 0.42, blue: 0.56), Color(red: 0.52, green: 0.62, blue: 0.72)]
            } else {
                return [Color(red: 0.10, green: 0.13, blue: 0.20), Color(red: 0.22, green: 0.26, blue: 0.34)]
            }
        case .rain, .heavyRain, .drizzle, .thunderstorms, .strongStorms, .isolatedThunderstorms, .scatteredThunderstorms, .sunShowers:
            return [Color(red: 0.13, green: 0.21, blue: 0.32), Color(red: 0.26, green: 0.35, blue: 0.45)]
        case .snow, .heavySnow, .flurries, .sleet, .freezingRain, .freezingDrizzle, .blizzard, .wintryMix, .sunFlurries:
            return [Color(red: 0.34, green: 0.45, blue: 0.58), Color(red: 0.62, green: 0.71, blue: 0.80)]
        default:
            if isDaylight {
                return [Color(red: 0.18, green: 0.45, blue: 0.74), Color(red: 0.40, green: 0.64, blue: 0.86)]
            } else {
                return [Color(red: 0.07, green: 0.11, blue: 0.24), Color(red: 0.17, green: 0.24, blue: 0.39)]
            }
        }
    }
}
