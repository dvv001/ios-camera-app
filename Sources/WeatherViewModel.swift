import CoreLocation
import Foundation
import Observation
import WeatherKit

@Observable
@MainActor
final class WeatherViewModel {
    var weather: WeatherSnapshot?
    var isLoading = false
    var errorMessage: String?
    var usingMockData = false
    var selectedLocation: CLLocation?
    var selectedCityName = "当前位置"

    private let service = WeatherService.shared

    func loadWeather(for location: CLLocation, cityName: String? = nil) async {
        selectedLocation = location
        if let cityName, !cityName.isEmpty {
            selectedCityName = cityName
        }

        isLoading = true
        errorMessage = nil

        do {
            let result = try await service.weather(for: location)
            self.weather = Self.mapToSnapshot(result, cityName: selectedCityName)
            self.usingMockData = false
        } catch {
            self.errorMessage = "WeatherKit 请求失败：\(error.localizedDescription)"
            if self.weather == nil {
                loadMockData(cityName: selectedCityName)
            }
        }

        isLoading = false
    }

    func refresh(using locationManager: LocationManager) async {
        if let selectedLocation {
            await loadWeather(for: selectedLocation, cityName: selectedCityName)
        } else if let current = locationManager.location {
            await loadWeather(for: current, cityName: locationManager.cityName ?? "当前位置")
        } else {
            locationManager.requestPermissionAndLocate()
        }
    }

    func loadMockData(cityName: String = "旧金山") {
        let now = Date()
        let calendar = Calendar.current
        let hourFormatter = DateFormatter()
        hourFormatter.dateFormat = "HH时"

        let weekdayFormatter = DateFormatter()
        weekdayFormatter.locale = Locale(identifier: "zh_CN")
        weekdayFormatter.dateFormat = "EEE"

        let hourlySymbols = [
            "sun.max.fill", "sun.max.fill", "cloud.sun.fill", "cloud.sun.fill",
            "cloud.fill", "cloud.drizzle.fill", "cloud.rain.fill", "cloud.sun.fill"
        ]

        let hourly: [HourlyWeatherItem] = (0..<24).map { offset in
            let date = calendar.date(byAdding: .hour, value: offset, to: now) ?? now
            let temp = 18.0 + sin(Double(offset) / 4.0) * 5.0
            let symbol = hourlySymbols[offset % hourlySymbols.count]
            let rain = (offset % 7 == 5 || offset % 7 == 6) ? 0.35 : 0.05
            return HourlyWeatherItem(
                id: date,
                hourLabel: offset == 0 ? "现在" : hourFormatter.string(from: date),
                symbolName: symbol,
                temperature: temp,
                precipitationChance: rain
            )
        }

        let dailyRanges: [(Double, Double, String, Double)] = [
            (13, 22, "sun.max.fill", 0.05),
            (12, 21, "cloud.sun.fill", 0.10),
            (11, 18, "cloud.rain.fill", 0.65),
            (10, 17, "cloud.drizzle.fill", 0.40),
            (12, 20, "cloud.sun.fill", 0.10),
            (14, 24, "sun.max.fill", 0.00),
            (15, 25, "sun.max.fill", 0.00),
            (13, 22, "cloud.sun.fill", 0.15),
            (11, 19, "cloud.fill", 0.25),
            (12, 21, "sun.max.fill", 0.05)
        ]

        let daily: [DailyWeatherItem] = dailyRanges.enumerated().map { index, item in
            let date = calendar.date(byAdding: .day, value: index, to: now) ?? now
            return DailyWeatherItem(
                id: date,
                dayLabel: index == 0 ? "今天" : weekdayFormatter.string(from: date),
                symbolName: item.2,
                lowTemperature: item.0,
                highTemperature: item.1,
                precipitationChance: item.3,
                isToday: index == 0
            )
        }

        weather = WeatherSnapshot(
            cityName: cityName,
            condition: .clear,
            conditionDescription: "晴朗",
            symbolName: "sun.max.fill",
            isDaylight: true,
            temperature: 20,
            feelsLike: 19,
            highTemperature: 22,
            lowTemperature: 13,
            humidity: 0.56,
            uvIndex: 6,
            uvCategory: "较高",
            windSpeedKmh: 14,
            windDirection: "西北偏西",
            visibilityKm: 16.0,
            pressureHpa: 1016,
            pressureTrend: "气压平稳",
            sunrise: calendar.date(bySettingHour: 7, minute: 12, second: 0, of: now),
            sunset: calendar.date(bySettingHour: 17, minute: 48, second: 0, of: now),
            hourlyForecast: hourly,
            dailyForecast: daily,
            updatedAt: now
        )
        usingMockData = true
    }

    static var preview: WeatherViewModel {
        let vm = WeatherViewModel()
        vm.loadMockData(cityName: "上海")
        return vm
    }

    // MARK: - Mapping Helpers

    private static func mapToSnapshot(_ weather: Weather, cityName: String) -> WeatherSnapshot {
        let current = weather.currentWeather
        let calendar = Calendar.current

        let hourFormatter = DateFormatter()
        hourFormatter.dateFormat = "HH时"

        let weekdayFormatter = DateFormatter()
        weekdayFormatter.locale = Locale(identifier: "zh_CN")
        weekdayFormatter.dateFormat = "EEE"

        let now = Date()
        let hourly = weather.hourlyForecast.forecast
            .filter { $0.date >= now.addingTimeInterval(-3600) }
            .prefix(24)
            .enumerated()
            .map { index, hour in
                HourlyWeatherItem(
                    id: hour.date,
                    hourLabel: index == 0 ? "现在" : hourFormatter.string(from: hour.date),
                    symbolName: hour.symbolName,
                    temperature: hour.temperature.converted(to: .celsius).value,
                    precipitationChance: hour.precipitationChance
                )
            }

        let daily = weather.dailyForecast.forecast.prefix(10).map { day in
            let isToday = calendar.isDateInToday(day.date)
            return DailyWeatherItem(
                id: day.date,
                dayLabel: isToday ? "今天" : weekdayFormatter.string(from: day.date),
                symbolName: day.symbolName,
                lowTemperature: day.lowTemperature.converted(to: .celsius).value,
                highTemperature: day.highTemperature.converted(to: .celsius).value,
                precipitationChance: day.precipitationChance,
                isToday: isToday
            )
        }

        let today = weather.dailyForecast.forecast.first

        return WeatherSnapshot(
            cityName: cityName,
            condition: current.condition,
            conditionDescription: current.condition.description,
            symbolName: current.symbolName,
            isDaylight: current.isDaylight,
            temperature: current.temperature.converted(to: .celsius).value,
            feelsLike: current.apparentTemperature.converted(to: .celsius).value,
            highTemperature: today?.highTemperature.converted(to: .celsius).value ?? current.temperature.converted(to: .celsius).value,
            lowTemperature: today?.lowTemperature.converted(to: .celsius).value ?? current.temperature.converted(to: .celsius).value,
            humidity: current.humidity,
            uvIndex: current.uvIndex.value,
            uvCategory: current.uvIndex.category.description,
            windSpeedKmh: current.wind.speed.converted(to: .kilometersPerHour).value,
            windDirection: current.wind.compassDirection.description,
            visibilityKm: current.visibility.converted(to: .kilometers).value,
            pressureHpa: current.pressure.converted(to: .hectopascals).value,
            pressureTrend: current.pressureTrend.description,
            sunrise: today?.sun.sunrise,
            sunset: today?.sun.sunset,
            hourlyForecast: Array(hourly),
            dailyForecast: Array(daily),
            updatedAt: current.date
        )
    }
}
