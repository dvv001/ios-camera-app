import Foundation
import CoreLocation

@MainActor
final class WeatherViewModel: ObservableObject {
    @Published var snapshot: WeatherSnapshot?
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var selectedCityName: String = "深圳"

    private var selectedLocation: CLLocation?

    /// 方案二：免 Key 的 Open-Meteo 实时天气（侧载无 WeatherKit 付费权限）。
    func loadWeather(for location: CLLocation, cityName: String? = nil) async {
        selectedLocation = location
        if let cityName, !cityName.isEmpty {
            selectedCityName = cityName
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(location.coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(location.coordinate.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "7")
        ]
        guard let url = components.url else {
            errorMessage = "请求地址无效"
            return
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                errorMessage = "天气服务返回异常，请稍后重试。"
                return
            }
            let decoded = try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
            snapshot = Self.map(decoded, cityName: selectedCityName)
        } catch {
            errorMessage = "获取天气失败：\(error.localizedDescription)"
        }
    }

    func loadDefaultCity() async {
        // 深圳（用户所在地）作为定位未授权/失败时的默认城市
        await loadWeather(for: CLLocation(latitude: 22.5431, longitude: 114.0579), cityName: "深圳")
    }

    func refresh() async {
        if let selectedLocation {
            await loadWeather(for: selectedLocation, cityName: selectedCityName)
        } else {
            await loadDefaultCity()
        }
    }

    private static func map(_ r: OpenMeteoResponse, cityName: String) -> WeatherSnapshot {
        let nowHourPrefix = String(r.hourly.time.first?.prefix(13) ?? "")
        _ = nowHourPrefix
        // 取未来 24 小时：从当前整点起
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd'T'HH"
        let currentHour = formatter.string(from: Date())
        var startIndex = r.hourly.time.firstIndex(where: { $0.hasPrefix(currentHour) }) ?? 0
        if startIndex >= r.hourly.time.count { startIndex = 0 }
        let hourly: [HourlyForecast] = (startIndex..<min(startIndex + 24, r.hourly.time.count)).map { i in
            HourlyForecast(
                time: String(r.hourly.time[i].suffix(5)),
                temperature: r.hourly.temperature2m[i],
                weatherCode: r.hourly.weatherCode[i],
                precipitationProbability: r.hourly.precipitationProbability[i] ?? 0
            )
        }
        let daily: [DailyForecast] = r.daily.time.indices.map { i in
            DailyForecast(
                date: String(r.daily.time[i].suffix(5)),
                weatherCode: r.daily.weatherCode[i],
                tempMax: r.daily.temperature2mMax[i],
                tempMin: r.daily.temperature2mMin[i],
                precipitationProbabilityMax: r.daily.precipitationProbabilityMax[i] ?? 0
            )
        }
        return WeatherSnapshot(
            cityName: cityName,
            temperature: r.current.temperature2m,
            apparentTemperature: r.current.apparentTemperature,
            humidity: r.current.relativeHumidity2m,
            windSpeed: r.current.windSpeed10m,
            weatherCode: r.current.weatherCode,
            isDay: r.current.isDay == 1,
            hourly: hourly,
            daily: daily
        )
    }
}
