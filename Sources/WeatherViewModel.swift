import CoreLocation
import Foundation
import Observation

@Observable
@MainActor
final class WeatherViewModel {
    var weather: WeatherSnapshot?
    var isLoading = false
    var errorMessage: String?
    var selectedLocation: CLLocation?
    var selectedCityName = "Shenzhen, CN"


    func loadWeather(for location: CLLocation, cityName: String? = nil) async {
        selectedLocation = location
        if let cityName, !cityName.isEmpty {
            selectedCityName = cityName
        }

        isLoading = true
        errorMessage = nil

        do {
            let result = try await Self.fetchOpenMeteo(for: location)
            self.weather = Self.mapToSnapshot(result, cityName: selectedCityName)
        } catch {
            self.errorMessage = "天气请求失败：\(error.localizedDescription)"
        }

        isLoading = false
    }

    func refresh(using locationManager: LocationManager) async {
        if let selectedLocation {
            await loadWeather(for: selectedLocation, cityName: selectedCityName)
        } else if let current = locationManager.location {
            await loadWeather(for: current, cityName: locationManager.resolvedPlace?.nameLong ?? selectedCityName)
        } else {
            locationManager.requestPermissionAndLocate()
        }
    }

    // MARK: - Open-Meteo (free, no API key)

    private struct OpenMeteoResponse: Decodable {
        struct Current: Decodable {
            let time: String
            let temperature: Double
            let humidity: Double
            let apparentTemperature: Double
            let isDay: Int
            let weatherCode: Int
            let pressure: Double
            let windSpeed: Double
            let windDirection: Double
            let precipitation: Double?

            enum CodingKeys: String, CodingKey {
                case time
                case temperature = "temperature_2m"
                case humidity = "relative_humidity_2m"
                case apparentTemperature = "apparent_temperature"
                case isDay = "is_day"
                case weatherCode = "weather_code"
                case pressure = "pressure_msl"
                case windSpeed = "wind_speed_10m"
                case windDirection = "wind_direction_10m"
                case precipitation
            }
        }

        struct Hourly: Decodable {
            let time: [String]
            let temperature: [Double]
            let weatherCode: [Int]
            let precipitationProbability: [Double?]
            let humidity: [Double?]
            let windSpeed: [Double?]
            let visibility: [Double?]
            let uvIndex: [Double?]
            let pressure: [Double?]
            let isDay: [Int]
            let windDirection: [Double?]

            enum CodingKeys: String, CodingKey {
                case time
                case temperature = "temperature_2m"
                case weatherCode = "weather_code"
                case precipitationProbability = "precipitation_probability"
                case humidity = "relative_humidity_2m"
                case windSpeed = "wind_speed_10m"
                case visibility
                case uvIndex = "uv_index"
                case pressure = "pressure_msl"
                case isDay = "is_day"
                case windDirection = "wind_direction_10m"
            }
        }

        struct Daily: Decodable {
            let time: [String]
            let weatherCode: [Int]
            let temperatureMax: [Double]
            let temperatureMin: [Double]
            let sunrise: [String]
            let sunset: [String]
            let precipitationProbabilityMax: [Double?]
            let humidityMean: [Double?]
            let windSpeedMax: [Double?]
            let windDirectionDominant: [Double?]

            enum CodingKeys: String, CodingKey {
                case time
                case weatherCode = "weather_code"
                case temperatureMax = "temperature_2m_max"
                case temperatureMin = "temperature_2m_min"
                case sunrise
                case sunset
                case precipitationProbabilityMax = "precipitation_probability_max"
                case humidityMean = "relative_humidity_2m_mean"
                case windSpeedMax = "wind_speed_10m_max"
                case windDirectionDominant = "wind_direction_10m_dominant"
            }
        }

        let utcOffsetSeconds: Int
        let current: Current
        let hourly: Hourly
        let daily: Daily

        enum CodingKeys: String, CodingKey {
            case utcOffsetSeconds = "utc_offset_seconds"
            case current, hourly, daily
        }
    }

    private static func fetchOpenMeteo(for location: CLLocation) async throws -> OpenMeteoResponse {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(location.coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(location.coordinate.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,precipitation,weather_code,pressure_msl,wind_speed_10m,wind_direction_10m"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,relative_humidity_2m,wind_speed_10m,wind_direction_10m,visibility,uv_index,pressure_msl,is_day"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,precipitation_probability_max,relative_humidity_2m_mean,wind_speed_10m_max,wind_direction_10m_dominant"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "10")
        ]
        let (data, response) = try await URLSession.shared.data(from: components.url!)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
    }

    // MARK: - Mapping Helpers

    private static func conditionDescription(forWMOCode code: Int) -> String {
        switch code {
        case 0: return "晴朗"
        case 1: return "晴间多云"
        case 2: return "多云"
        case 3: return "阴"
        case 45, 48: return "雾"
        case 51, 53, 55: return "毛毛雨"
        case 56, 57: return "冻毛毛雨"
        case 61, 63: return "雨"
        case 65: return "大雨"
        case 66, 67: return "冻雨"
        case 71, 73: return "雪"
        case 75: return "大雪"
        case 77: return "雪粒"
        case 80, 81: return "阵雨"
        case 82: return "暴雨"
        case 85, 86: return "阵雪"
        case 95: return "雷阵雨"
        case 96, 99: return "雷阵雨伴冰雹"
        default: return "多云"
        }
    }

    private static func symbolName(forWMOCode code: Int, isDaylight: Bool) -> String {
        switch code {
        case 0: return isDaylight ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDaylight ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 56, 57: return "cloud.drizzle.fill"
        case 61, 63, 66, 67, 80, 81: return "cloud.rain.fill"
        case 65, 82: return "cloud.heavyrain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    private static func windDirectionDescription(_ degrees: Double) -> String {
        let names = ["北", "东北", "东", "东南", "南", "西南", "西", "西北"]
        let index = Int((degrees.truncatingRemainder(dividingBy: 360) + 360 + 22.5) / 45) % 8
        return names[index]
    }

    private static func uvCategoryDescription(_ uv: Int) -> String {
        switch uv {
        case ...2: return "低"
        case 3...5: return "中等"
        case 6...7: return "较高"
        case 8...10: return "高"
        default: return "极高"
        }
    }

    private static func mapToSnapshot(_ response: OpenMeteoResponse, cityName: String) -> WeatherSnapshot {
        let timeZone = TimeZone(secondsFromGMT: response.utcOffsetSeconds) ?? .current
        var calendar = Calendar.current
        calendar.timeZone = timeZone

        let dateTimeFormatter = DateFormatter()
        dateTimeFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        dateTimeFormatter.timeZone = timeZone

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        dateFormatter.timeZone = timeZone

        let hourFormatter = DateFormatter()
        hourFormatter.dateFormat = "HH时"
        hourFormatter.timeZone = timeZone

        let weekdayFormatter = DateFormatter()
        weekdayFormatter.locale = Locale(identifier: "zh_CN")
        weekdayFormatter.dateFormat = "EEE"
        weekdayFormatter.timeZone = timeZone

        let current = response.current
        let isDaylight = current.isDay != 0
        let conditionDescription = conditionDescription(forWMOCode: current.weatherCode)
        let now = Date()

        let hourlyDates = response.hourly.time.map { dateTimeFormatter.date(from: $0) ?? now }
        let startIndex = hourlyDates.firstIndex(where: { $0 >= now.addingTimeInterval(-3600) }) ?? 0
        let hourly: [HourlyWeatherItem] = (startIndex..<min(startIndex + 24, hourlyDates.count)).enumerated().map { offset, index in
            var item = HourlyWeatherItem(
                id: hourlyDates[index],
                hourLabel: offset == 0 ? "现在" : hourFormatter.string(from: hourlyDates[index]),
                symbolName: symbolName(forWMOCode: response.hourly.weatherCode[index], isDaylight: response.hourly.isDay[index] != 0),
                temperature: response.hourly.temperature[index],
                precipitationChance: (response.hourly.precipitationProbability[index] ?? 0) / 100,
                humidity: (response.hourly.humidity[index] ?? 0) / 100,
                windSpeedKmh: response.hourly.windSpeed[index] ?? 0
            )
            item.weatherCode = response.hourly.weatherCode[index]
            item.windDirectionDegrees = response.hourly.windDirection[index] ?? 0
            return item
        }

        let daily: [DailyWeatherItem] = response.daily.time.indices.map { index in
            let date = dateFormatter.date(from: response.daily.time[index]) ?? now
            let isToday = calendar.isDateInToday(date)
            var item = DailyWeatherItem(
                id: date,
                dayLabel: isToday ? "今天" : weekdayFormatter.string(from: date),
                symbolName: symbolName(forWMOCode: response.daily.weatherCode[index], isDaylight: true),
                lowTemperature: response.daily.temperatureMin[index],
                highTemperature: response.daily.temperatureMax[index],
                precipitationChance: (response.daily.precipitationProbabilityMax[index] ?? 0) / 100,
                averageHumidity: (response.daily.humidityMean[index] ?? 0) / 100,
                maxWindSpeedKmh: response.daily.windSpeedMax[index] ?? 0,
                isToday: isToday
            )
            item.weatherCode = response.daily.weatherCode[index]
            item.windDirectionDegrees = response.daily.windDirectionDominant[index] ?? 0
            return item
        }

        let nearestHourIndex = hourlyDates.indices.min(by: {
            abs(hourlyDates[$0].timeIntervalSince(now)) < abs(hourlyDates[$1].timeIntervalSince(now))
        }) ?? startIndex
        let visibilityKm = (response.hourly.visibility[nearestHourIndex] ?? 10000) / 1000
        let uvIndex = Int((response.hourly.uvIndex[nearestHourIndex] ?? 0).rounded())

        var pressureTrend = "气压平稳"
        if nearestHourIndex >= 3, let past = response.hourly.pressure[nearestHourIndex - 3] {
            if current.pressure - past > 1 {
                pressureTrend = "气压上升"
            } else if past - current.pressure > 1 {
                pressureTrend = "气压下降"
            }
        }

        var snapshot = WeatherSnapshot(
            cityName: cityName,
            conditionDescription: conditionDescription,
            symbolName: symbolName(forWMOCode: current.weatherCode, isDaylight: isDaylight),
            isDaylight: isDaylight,
            temperature: current.temperature,
            feelsLike: current.apparentTemperature,
            highTemperature: response.daily.temperatureMax.first ?? current.temperature,
            lowTemperature: response.daily.temperatureMin.first ?? current.temperature,
            humidity: current.humidity / 100,
            uvIndex: uvIndex,
            uvCategory: uvCategoryDescription(uvIndex),
            windSpeedKmh: current.windSpeed,
            windDirection: windDirectionDescription(current.windDirection),
            visibilityKm: visibilityKm,
            pressureHpa: current.pressure,
            pressureTrend: pressureTrend,
            sunrise: response.daily.sunrise.first.flatMap { dateTimeFormatter.date(from: $0) },
            sunset: response.daily.sunset.first.flatMap { dateTimeFormatter.date(from: $0) },
            hourlyForecast: hourly,
            dailyForecast: daily,
            updatedAt: dateTimeFormatter.date(from: current.time) ?? now
        )
        snapshot.weatherCode = current.weatherCode
        snapshot.precipitationMm = current.precipitation ?? 0
        snapshot.windDirectionDegrees = current.windDirection
        return snapshot
    }
}
