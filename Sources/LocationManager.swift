import CoreLocation
import Foundation
import Observation

@Observable
@MainActor
final class LocationManager: NSObject, CLLocationManagerDelegate {
    var location: CLLocation?
    var cityName: String?
    var countryCode: String?

    // A place is only usable once reverse geocoding has resolved a
    // real city name; coordinates alone must never be labelled with
    // a placeholder.
    var resolvedPlace: WeatherPlace? {
        guard let location, let cityName, !cityName.isEmpty else { return nil }
        return WeatherPlace(name: cityName, countryCode: countryCode,
                            latitude: location.coordinate.latitude,
                            longitude: location.coordinate.longitude)
    }
    var authorizationStatus: CLAuthorizationStatus
    var errorMessage: String?
    var isLocating = false

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()

    override init() {
        self.authorizationStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func requestPermissionAndLocate() {
        errorMessage = nil
        switch manager.authorizationStatus {
        case .notDetermined:
            isLocating = true
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            isLocating = true
            manager.requestLocation()
        case .denied, .restricted:
            isLocating = false
            errorMessage = "未获得定位权限，请在“设置 → 隐私与安全性 → 定位服务”中开启，或直接搜索城市。"
        @unknown default:
            isLocating = false
            errorMessage = "无法识别当前定位权限状态。"
        }
    }

    func searchCity(query: String) async throws -> (location: CLLocation, name: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LocationError.emptyQuery
        }
        let placemarks = try await geocoder.geocodeAddressString(
            trimmed, in: nil, preferredLocale: Locale(identifier: "en_US"))
        guard let placemark = placemarks.first, let target = placemark.location else {
            throw LocationError.cityNotFound
        }
        let name = placemark.locality
            ?? placemark.administrativeArea
            ?? placemark.name
            ?? trimmed
        return (target, name)
    }

    private func reverseGeocode(_ location: CLLocation, retry: Bool = true) {
        Task {
            do {
                // English locale so the Pivot title reads
                // "SHENZHEN, CN" like the official Metro design,
                // not a localized placeholder.
                let placemarks = try await geocoder.reverseGeocodeLocation(
                    location, preferredLocale: Locale(identifier: "en_US"))
                if let placemark = placemarks.first,
                   let city = placemark.locality
                       ?? placemark.subAdministrativeArea
                       ?? placemark.administrativeArea {
                    cityName = city
                    countryCode = placemark.isoCountryCode
                    return
                }
                throw LocationError.cityNotFound
            } catch {
                if retry {
                    try? await Task.sleep(for: .seconds(2))
                    reverseGeocode(location, retry: false)
                }
                // On failure cityName stays nil: the caller falls
                // back to the default city instead of showing a
                // placeholder name.
            }
        }
    }

    // MARK: - CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorizationStatus = status
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                self.isLocating = true
                manager.requestLocation()
            } else if status == .denied || status == .restricted {
                self.isLocating = false
                self.errorMessage = "定位权限被拒绝，你可以点击右上角搜索城市。"
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        Task { @MainActor in
            self.isLocating = false
            self.errorMessage = nil
            // Clear any stale name first: the new coordinates must
            // not inherit the previous city's label while reverse
            // geocoding is still in flight.
            self.cityName = nil
            self.countryCode = nil
            self.location = latest
            self.reverseGeocode(latest)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.isLocating = false
            if let clError = error as? CLError, clError.code == .locationUnknown {
                self.errorMessage = "暂时无法获取定位，请稍后重试。"
            } else {
                self.errorMessage = "定位失败：\(error.localizedDescription)"
            }
        }
    }
}

enum LocationError: LocalizedError {
    case emptyQuery
    case cityNotFound

    var errorDescription: String? {
        switch self {
        case .emptyQuery: return "请输入城市名称。"
        case .cityNotFound: return "未找到该城市，请尝试更完整的名称。"
        }
    }
}
