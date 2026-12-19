import CoreLocation
import SwiftUI

// Translated from HaruApp/Views/AboutPage.xaml, SearchPage.xaml,
// FavoritesPage.xaml, SettingsPage.xaml (MIT, FriendsNone/Haru).
// WP navigation -> full-screen covers with turnstile-in; ApplicationBar
// menu items -> app bar on MainPage; pin-to-start has no iOS equivalent
// and is omitted (documented in METRO-REPORT.md).

// MARK: - AboutPage (Pivot: about / changelog)

struct AboutPage: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0 // 0 about, 1 changelog

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.0"
    }

    var body: some View {
        ZStack {
            Metro.background.ignoresSafeArea()
            VStack(spacing: 0) {
                // Pivot Title = AppTitle, headers about/changelog
                VStack(alignment: .leading, spacing: 0) {
                    Text(HaruStrings.appTitle)
                        .font(.system(size: Metro.fontNormal, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.leading, Metro.margin)
                        .padding(.top, 14)
                    HStack(spacing: 20) {
                        pivotHeader(HaruStrings.pageAbout, index: 0)
                        pivotHeader(HaruStrings.pivotChangelog, index: 1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .offset(x: tab == 0 ? 0 : -150)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipped()
                    .padding(.leading, Metro.margin)
                    .padding(.vertical, 6)
                    .animation(.easeOut(duration: 0.25), value: tab)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                ScrollView(showsIndicators: false) {
                    if tab == 0 { aboutContent } else { changelogContent }
                }
                .padding(.horizontal, Metro.margin)

                HStack {
                    AppBarButton(systemImage: "chevron.left", label: "back") { dismiss() }
                    Spacer()
                }
                .padding(.horizontal, Metro.margin)
                .padding(.vertical, 9)
                .background(Metro.background)
            }
        }
        .preferredColorScheme(.dark)
        .turnstileIn()
    }

    private func pivotHeader(_ title: String, index: Int) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.25)) { tab = index }
        } label: {
            Text(title)
                .font(.system(size: Metro.fontPivotHeader, weight: .light))
                .foregroundStyle(.white.opacity(tab == index ? 1 : 0.60))
                .lineLimit(1)
        }
        .buttonStyle(.plain)
    }

    private var aboutContent: some View {
        VStack(alignment: .leading, spacing: 20) { // 24px row gap scaled
            HStack(alignment: .top, spacing: 20) { // 24px column gap scaled
                // toolkit:HubTile, Title v<version>, Message HaruMeaning.
                // Tile image asset not copied: accent tile + SF symbol.
                ZStack(alignment: .bottomLeading) {
                    Rectangle().fill(Metro.accent)
                    Image(systemName: "cloud.sun.fill")
                        .font(.system(size: 56, weight: .light))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(HaruStrings.haruMeaning)
                            .font(.system(size: 11, weight: .light))
                            .foregroundStyle(.white.opacity(0.9))
                        Text("v\(version)")
                            .font(.system(size: Metro.fontNormal, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(10)
                }
                .frame(width: 140, height: 140) // HubTile 173px scaled

                VStack(alignment: .leading, spacing: 2) {
                    HaruLabel(text: HaruStrings.labelDevelopedBy)
                    Text("FriendsNone")
                        .font(.system(size: Metro.fontLarge, weight: .regular))
                        .foregroundStyle(Metro.accent)
                    Text("@wizzardo.bsky.social")
                        .font(.system(size: Metro.fontSmall, weight: .regular))
                        .foregroundStyle(.white)
                    Spacer(minLength: 24)
                    Text(HaruStrings.madeWithLove)
                        .font(.system(size: Metro.fontSmall, weight: .light))
                        .foregroundStyle(Metro.subtle)
                }
                .frame(height: 140)
            }

            credit(HaruStrings.labelAppIcon, "SF Symbols", "Apple")
            credit(HaruStrings.labelWeatherIcons, "SF Symbols", "Apple (Meteocons in HARU)")
            credit(HaruStrings.labelWeatherApi, "Open-Meteo Weather API", "Open-Meteo.com")
            credit(HaruStrings.labelReverseGeocodingApi, "Apple Geocoder", "GeoNames in HARU")

            // MIT attribution (LICENSE: Copyright (c) 2025 Jacques)
            VStack(alignment: .leading, spacing: 4) {
                HaruLabel(text: "LICENSE")
                Text("HARU (FriendsNone/Haru) — MIT")
                    .font(.system(size: Metro.fontLarge, weight: .regular))
                    .foregroundStyle(Metro.accent)
                Text("UI translated from HARU source under the MIT License.\nCopyright (c) 2025 Jacques\nPermission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files, to deal in the Software without restriction, subject to including the copyright notice and this permission notice in all copies or substantial portions of the Software. The software is provided \"as is\", without warranty of any kind.")
                    .font(.system(size: Metro.fontSmall, weight: .regular))
                    .foregroundStyle(Metro.subtle)
            }
            .padding(.bottom, 32)
        }
        .padding(.top, 8)
    }

    private func credit(_ label: String, _ name: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HaruLabel(text: label)
            Text(name)
                .font(.system(size: Metro.fontLarge, weight: .regular))
                .foregroundStyle(Metro.accent)
            Text(detail)
                .font(.system(size: Metro.fontSmall, weight: .regular))
                .foregroundStyle(.white)
        }
    }

    // Changelog PivotItem, entries translated verbatim from AboutPage.xaml
    private var changelogContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            changelogEntry(
                version: "[1.2.0] - iOS",
                sections: [("Added", [
                    "Full HARU source translation: right now / next 12 hours / next 7 days pivot",
                    "Favorites: save up to 6 places and switch between them",
                    "Search with Open-Meteo geocoding and use my location",
                    "Settings: temperature, wind speed and precipitation units",
                    "About and changelog pages"
                ])])
            changelogEntry(
                version: "[2.0.0] - 2026-10-16",
                sections: [
                    ("Added", [
                        "Favorites: save up to 6 places and switch between them",
                        "Pin any favorite to Start as its own live tile",
                        "Weather alerts when rain or storms start or stop, or the temperature changes sharply, for home or every favorite",
                        "Use my location in search, with a privacy setting",
                        "Wide live tiles and monochrome tile icons (Windows Phone 7.8+)",
                        "Observation time on the back of the live tile",
                        "Spanish translation"
                    ]),
                    ("Changed", [
                        "Search results use the phone's language",
                        "Friendlier unit names in settings",
                        "Daily dates are formatted for each language",
                        "Forecasts older than 30 minutes refresh when you return to the app"
                    ]),
                    ("Fixed", [
                        "Temperatures are rounded instead of always rounded up",
                        "\"Forecast as of\" time no longer gets stuck",
                        "Background updates keep running after a slow network request",
                        "Missing forecast values show a dash instead of crashing the app",
                        "The background agents disabled message shows only once",
                        "The progress indicator no longer disappears too early"
                    ])
                ])
            changelogEntry(
                version: "[1.0.0] - 2025-10-16",
                sections: [("Added", [
                    "Current weather conditions with detailed metrics",
                    "12-hour hourly forecast",
                    "7-day daily forecast",
                    "Global location search with geocoding",
                    "Live tile with automatic background updates",
                    "Offline support with smart caching",
                    "Customizable weather units (temperature, wind speed, precipitation)",
                    "Background tile updates toggle",
                    "Day/night weather icon variants"
                ])])
        }
        .padding(.top, 8)
        .padding(.bottom, 32)
    }

    private func changelogEntry(version: String,
                                sections: [(String, [String])]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(version)
                .font(.system(size: Metro.fontLarge, weight: .regular))
                .foregroundStyle(Metro.accent)
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                Text(section.0)
                    .font(.system(size: Metro.fontNormal, weight: .regular))
                    .foregroundStyle(.white)
                    .padding(.top, 6)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(section.1, id: \.self) { line in
                        Text("• \(line)")
                            .font(.system(size: Metro.fontNormal, weight: .regular))
                            .foregroundStyle(.white)
                    }
                }
                .padding(.leading, 20) // bullet indent 24px scaled
            }
        }
    }
}

// MARK: - SearchPage

struct SearchPage: View {
    let settings: HaruSettings
    let locationManager: LocationManager
    let onSelect: (HaruPlace) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [HaruPlace] = []
    @State private var isSearching = false
    @State private var errorText: String?

    var body: some View {
        ZStack {
            Metro.background.ignoresSafeArea()
            VStack(spacing: 0) {
                HaruPageHeader(title: HaruStrings.pageSearch)

                VStack(spacing: 12) {
                    HStack(spacing: 8) {
                        // toolkit:PhoneTextBox Hint=enter location
                        TextField(HaruStrings.searchHint, text: $query)
                            .font(.system(size: Metro.fontMedium))
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(Color.white.opacity(0.12))
                            .overlay(Rectangle().stroke(Color.white.opacity(0.4), lineWidth: 1))
                            .submitLabel(.search)
                            .onSubmit { Task { await search() } }
                        Button(HaruStrings.searchButton) {
                            Task { await search() }
                        }
                        .font(.system(size: Metro.fontNormal))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .overlay(Rectangle().stroke(.white, lineWidth: 1.5))
                        .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || isSearching)
                    }

                    // CurrentLocationButton, full-width WP Button
                    Button(HaruStrings.searchCurrentLocation) {
                        locationManager.requestPermissionAndLocate()
                        if let location = locationManager.location {
                            select(HaruPlace(
                                name: locationManager.cityName ?? "当前位置",
                                countryCode: nil,
                                latitude: location.coordinate.latitude,
                                longitude: location.coordinate.longitude))
                        }
                    }
                    .font(.system(size: Metro.fontNormal))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .overlay(Rectangle().stroke(.white, lineWidth: 1.5))
                    .disabled(!settings.locationService)

                    if isSearching {
                        ProgressView().tint(Metro.accent)
                    }
                    if let errorText {
                        Text(errorText)
                            .font(.system(size: Metro.fontSmall))
                            .foregroundStyle(.red.opacity(0.9))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(results) { place in
                                resultRow(place)
                            }
                        }
                    }
                }
                .padding(.horizontal, Metro.margin)

                HStack {
                    AppBarButton(systemImage: "chevron.left", label: "back") { dismiss() }
                    Spacer()
                }
                .padding(.horizontal, Metro.margin)
                .padding(.vertical, 9)
                .background(Metro.background)
            }
        }
        .preferredColorScheme(.dark)
        .turnstileIn()
        .onChange(of: locationManager.location) { _, newLocation in
            guard let newLocation else { return }
            select(HaruPlace(
                name: locationManager.cityName ?? "当前位置",
                countryCode: nil,
                latitude: newLocation.coordinate.latitude,
                longitude: newLocation.coordinate.longitude))
        }
    }

    // ResultListBox item: PhoneTextLargeStyle NameLong over
    // PhoneTextSmallStyle Coordinates, Margin bottom 10; context menu
    // set as home / add-remove favorite (pin to start omitted on iOS).
    private func resultRow(_ place: HaruPlace) -> some View {
        Button {
            select(place)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.nameLong)
                    .font(.system(size: Metro.fontLarge, weight: .regular))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(place.coordinates)
                    .font(.system(size: Metro.fontSmall, weight: .regular))
                    .foregroundStyle(Metro.subtle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(HaruStrings.menuSetAsHome) { settings.setHome(place) }
            Button(settings.isFavorite(place)
                   ? HaruStrings.menuRemoveFavorite
                   : HaruStrings.menuAddFavorite) {
                settings.toggleFavorite(place)
            }
        }
    }

    private func select(_ place: HaruPlace) {
        onSelect(place)
        dismiss()
    }

    // OpenMeteoClient.cs geocoding search (https on iOS)
    private func search() async {
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        isSearching = true
        errorText = nil
        defer { isSearching = false }

        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        components.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "count", value: "10"),
            URLQueryItem(name: "language", value: "zh"),
            URLQueryItem(name: "format", value: "json")
        ]
        do {
            let (data, response) = try await URLSession.shared.data(from: components.url!)
            if let http = response as? HTTPURLResponse,
               !(200..<300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            let decoded = try JSONDecoder().decode(GeocodingResponse.self, from: data)
            results = (decoded.results ?? []).map {
                HaruPlace(name: $0.name, countryCode: $0.countryCode,
                          latitude: $0.latitude, longitude: $0.longitude)
            }
            if results.isEmpty {
                errorText = "Something went wrong. Try again later."
            }
        } catch {
            errorText = "Something went wrong. Try again later."
        }
    }

    private struct GeocodingResponse: Decodable {
        struct Result: Decodable {
            let name: String
            let latitude: Double
            let longitude: Double
            let countryCode: String?
            enum CodingKeys: String, CodingKey {
                case name, latitude, longitude
                case countryCode = "country_code"
            }
        }
        let results: [Result]?
    }
}

// MARK: - FavoritesPage

struct FavoritesPage: View {
    let settings: HaruSettings
    let onSelect: (HaruPlace) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var snapshots: [String: WeatherSnapshot] = [:]
    @State private var isLoading = false

    var body: some View {
        ZStack {
            Metro.background.ignoresSafeArea()
            VStack(spacing: 0) {
                HaruPageHeader(title: HaruStrings.pageFavorites)

                // DescriptionTextBlock PhoneTextSubtleStyle Margin 12,0,12,24
                Text(HaruStrings.favoritesDescription(max: HaruSettings.maxFavorites))
                    .font(.system(size: Metro.fontNormal, weight: .regular))
                    .foregroundStyle(Metro.subtle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Metro.margin)
                    .padding(.bottom, 20)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        if isLoading && snapshots.isEmpty {
                            ProgressView().tint(Metro.accent)
                                .padding(.top, 20)
                        }
                        ForEach(settings.favorites) { place in
                            favoriteRow(place)
                        }
                        if settings.favorites.isEmpty && !isLoading {
                            Text(HaruStrings.noLocation)
                                .font(.system(size: Metro.fontNormal))
                                .foregroundStyle(Metro.subtle)
                        }
                    }
                    .padding(.horizontal, Metro.margin)
                }

                HStack {
                    AppBarButton(systemImage: "chevron.left", label: "back") { dismiss() }
                    Spacer()
                }
                .padding(.horizontal, Metro.margin)
                .padding(.vertical, 9)
                .background(Metro.background)
            }
        }
        .preferredColorScheme(.dark)
        .turnstileIn()
        .task { await loadSnapshots() }
    }

    // FavoritesListBox item: ForecastRow layout with place badge,
    // context menu set as home / remove (pin omitted on iOS).
    private func favoriteRow(_ place: HaruPlace) -> some View {
        let snapshot = snapshots[place.id]
        let header = settings.isHome(place) ? "home · \(place.name)" : place.name
        return Button {
            onSelect(place)
            dismiss()
        } label: {
            ForecastRow(
                badge: header,
                symbolName: snapshot?.symbolName ?? "cloud.fill",
                condition: snapshot.map {
                    HaruFormat.weatherDescription(code: $0.weatherCode, isDay: $0.isDaylight)
                } ?? "unknown",
                humidityLabel: HaruStrings.labelHum,
                precipitationLabel: HaruStrings.labelPrec,
                windLabel: HaruStrings.labelWind,
                temperature: snapshot.map {
                    HaruFormat.temperature(celsius: $0.temperature, unit: settings.temperatureUnit)
                } ?? "-",
                humidity: snapshot.map { "\(Int(($0.humidity * 100).rounded()))%" } ?? "-",
                precipitation: snapshot.map {
                    "\(Int((($0.hourlyForecast.first?.precipitationChance ?? 0) * 100).rounded()))%"
                } ?? "-",
                wind: snapshot.map {
                    HaruFormat.wind(kmh: $0.windSpeedKmh, unit: settings.windSpeedUnit,
                                    directionDegrees: $0.windDirectionDegrees)
                } ?? "-"
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(HaruStrings.menuSetAsHome) { settings.setHome(place) }
            Button(HaruStrings.menuRemoveFavorite, role: .destructive) {
                settings.removeFavorite(place)
            }
        }
    }

    private func loadSnapshots() async {
        isLoading = true
        for place in settings.favorites {
            let vm = WeatherViewModel()
            await vm.loadWeather(for: place.location, cityName: place.name)
            if let weather = vm.weather {
                snapshots[place.id] = weather
            }
        }
        isLoading = false
    }
}

// MARK: - SettingsPage

struct SettingsPage: View {
    let settings: HaruSettings
    let onClearForecast: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var cleared = false

    var body: some View {
        ZStack {
            Metro.background.ignoresSafeArea()
            VStack(spacing: 0) {
                HaruPageHeader(title: HaruStrings.pageSettings)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        // toolkit:ListPicker x3 (UnitNameTemplate)
                        listPicker(HaruStrings.settingTemperatureUnit,
                                   options: TemperatureUnit.allCases.map(\.displayName),
                                   selected: settings.temperatureUnit.displayName) { index in
                            settings.temperatureUnit = TemperatureUnit.allCases[index]
                        }
                        listPicker(HaruStrings.settingWindSpeedUnit,
                                   options: WindSpeedUnit.allCases.map(\.displayName),
                                   selected: settings.windSpeedUnit.displayName) { index in
                            settings.windSpeedUnit = WindSpeedUnit.allCases[index]
                        }
                        listPicker(HaruStrings.settingPrecipitationUnit,
                                   options: PrecipitationUnit.allCases.map(\.displayName),
                                   selected: settings.precipitationUnit.displayName) { index in
                            settings.precipitationUnit = PrecipitationUnit.allCases[index]
                        }

                        // toolkit:ToggleSwitch x6. Background/live-tile
                        // toggles stored as in HARU; iOS has no live tile
                        // or WP background agent, so they are inert.
                        toggle(HaruStrings.settingBackgroundUpdates,
                               isOn: Binding(get: { settings.backgroundUpdates },
                                             set: { settings.backgroundUpdates = $0 }))
                        toggle(HaruStrings.settingLiveTile,
                               isOn: Binding(get: { settings.liveTile },
                                             set: { settings.liveTile = $0 }))
                        toggle(HaruStrings.settingMonochromeTile,
                               isOn: Binding(get: { settings.monochromeTile },
                                             set: { settings.monochromeTile = $0 }))
                        toggle(HaruStrings.settingNotifications,
                               isOn: Binding(get: { settings.notifications },
                                             set: { settings.notifications = $0 }))
                        toggle(HaruStrings.settingAllFavoritesNotifications,
                               isOn: Binding(get: { settings.allFavoritesNotifications },
                                             set: { settings.allFavoritesNotifications = $0 }))

                        VStack(alignment: .leading, spacing: 10) {
                            toggle(HaruStrings.settingLocationService,
                                   isOn: Binding(get: { settings.locationService },
                                                 set: { settings.locationService = $0 }))
                            Text(HaruStrings.settingLocationServiceDescription)
                                .font(.system(size: Metro.fontMedium, weight: .regular))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Button(HaruStrings.settingClearForecast) {
                                settings.clearSavedForecast()
                                cleared = true
                                onClearForecast()
                            }
                            .font(.system(size: Metro.fontNormal))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .overlay(Rectangle().stroke(.white, lineWidth: 1.5))
                            Text(cleared
                                 ? "Saved forecast cleared!"
                                 : HaruStrings.settingClearForecastDescription)
                                .font(.system(size: Metro.fontMedium, weight: .regular))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                        }
                        .padding(.bottom, 32)
                    }
                    .padding(.horizontal, Metro.margin)
                }

                HStack {
                    AppBarButton(systemImage: "chevron.left", label: "back") { dismiss() }
                    Spacer()
                }
                .padding(.horizontal, Metro.margin)
                .padding(.vertical, 9)
                .background(Metro.background)
            }
        }
        .preferredColorScheme(.dark)
        .turnstileIn()
    }

    // ListPicker: header label over selected value, tap cycles options
    // in a menu (WP full-screen picker approximated with Menu).
    private func listPicker(_ header: String, options: [String],
                            selected: String,
                            onPick: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(header)
                .font(.system(size: Metro.fontSmall, weight: .semibold))
                .foregroundStyle(Metro.subtle)
            Menu {
                ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                    Button(option) { onPick(index) }
                }
            } label: {
                Text(selected)
                    .font(.system(size: Metro.fontLarge, weight: .regular))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                    .background(Color.white.opacity(0.12))
                    .overlay(Rectangle().stroke(Color.white.opacity(0.4), lineWidth: 1))
            }
        }
    }

    // ToggleSwitch: header left, WP switch right (accent when on)
    private func toggle(_ header: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center) {
            Text(header)
                .font(.system(size: Metro.fontNormal, weight: .regular))
                .foregroundStyle(.white)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(Metro.accent)
        }
    }
}
