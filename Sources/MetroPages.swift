import CoreLocation
import SwiftUI

// Secondary pages in official Microsoft Metro style: Pivot
// about/changelog, search, favorites, settings. WP navigation ->
// full-screen covers with turnstile-in; ApplicationBar menu items
// -> app bar on the main page.

// MARK: - AboutPage (Pivot: about / changelog)

struct AboutPage: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0 // 0 about, 1 changelog

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.5"
    }

    // Official Pivot header metrics: headers measured with the same
    // font they render in, selected header lands on the leading
    // margin, deselected header at 60% white.
    private static let headerSpacing: CGFloat = 20
    private static let headerHeight: CGFloat = 72
    private static let headerWidths: [CGFloat] = [
        MetroStrings.pageAbout, MetroStrings.pivotChangelog
    ].map { title in
        let font = UIFont.systemFont(ofSize: Metro.fontPivotHeader, weight: .light)
        return ceil((title as NSString).size(withAttributes: [.font: font]).width)
    }
    private var headerOffsetX: CGFloat {
        tab == 0 ? Metro.margin
                 : Metro.margin - (Self.headerWidths[0] + Self.headerSpacing)
    }

    var body: some View {
        ZStack {
            Metro.background.ignoresSafeArea()
            VStack(spacing: 0) {
                // Pivot Title = app title, headers about/changelog.
                // Fixed-height clipped header band: the overflowing
                // header row can never widen or overlap the content.
                VStack(alignment: .leading, spacing: 0) {
                    Text(MetroStrings.appTitle)
                        .font(.system(size: Metro.fontNormal, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.leading, Metro.margin)
                        .padding(.top, 14)
                    GeometryReader { geo in
                        HStack(alignment: .firstTextBaseline,
                               spacing: Self.headerSpacing) {
                            pivotHeader(MetroStrings.pageAbout, index: 0)
                            pivotHeader(MetroStrings.pivotChangelog, index: 1)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .offset(x: headerOffsetX)
                        .frame(width: geo.size.width,
                               height: Self.headerHeight, alignment: .leading)
                        .clipped()
                        // Header band moves with tab; content below
                        // swaps instantly, never crossfades into
                        // overlapping ghost text. Pivot header
                        // settle physics is inside the closed-source
                        // Pivot control (no official public values),
                        // so no invented duration is applied here.
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.headerHeight)
                    .clipped()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // One ScrollView per tab with its own identity, so
                // scroll position and content never bleed across
                // the switch.
                Group {
                    if tab == 0 {
                        ScrollView(showsIndicators: false) {
                            aboutContent
                                .padding(.horizontal, Metro.margin)
                        }
                        .id(0)
                    } else {
                        ScrollView(showsIndicators: false) {
                            changelogContent
                                .padding(.horizontal, Metro.margin)
                        }
                        .id(1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Metro.background)
                .clipped()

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
            tab = index // header animation is scoped to the band above
        } label: {
            Text(title)
                .font(.system(size: Metro.fontPivotHeader, weight: .light))
                .foregroundStyle(.white.opacity(tab == index ? 1 : 0.60))
                .lineLimit(1)
                .fixedSize()
        }
        .buttonStyle(.plain)
    }

    private var aboutContent: some View {
        VStack(alignment: .leading, spacing: 20) { // 24px row gap scaled
            HStack(alignment: .top, spacing: 20) { // 24px column gap scaled
                // Metro tile: accent square, symbol, version bottom-left.
                ZStack(alignment: .bottomLeading) {
                    Rectangle().fill(Metro.accent)
                    Image(systemName: "cloud.sun.fill")
                        .font(.system(size: 56, weight: .light))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(MetroStrings.appTitle)
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(.white.opacity(0.9))
                        Text("v\(version)")
                            .font(.system(size: Metro.fontNormal, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(10)
                }
                .frame(width: 140, height: 140) // 173px tile scaled

                VStack(alignment: .leading, spacing: 2) {
                    MetroLabel(text: MetroStrings.labelVersion)
                    Text(version)
                        .font(.system(size: Metro.fontLarge, weight: .regular))
                        .foregroundStyle(Metro.accent)
                    Text("Metro-style weather for iPhone")
                        .font(.system(size: Metro.fontSmall, weight: .regular))
                        .foregroundStyle(.white)
                    Spacer(minLength: 24)
                    Text(MetroStrings.madeWithLove)
                        .font(.system(size: Metro.fontSmall, weight: .light))
                        .foregroundStyle(Metro.subtle)
                }
                .frame(height: 140)
            }

            credit(MetroStrings.labelWeatherApi, "Open-Meteo Weather API", "Open-Meteo.com")
            credit(MetroStrings.labelReverseGeocodingApi, "Apple Geocoder", "Apple")
            credit(MetroStrings.labelWeatherIcons, "SF Symbols", "Apple")
            credit(MetroStrings.labelAppIcon, "SF Symbols", "Apple")
        }
        .padding(.top, 8)
        .padding(.bottom, 32)
    }

    private func credit(_ label: String, _ name: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            MetroLabel(text: label)
            Text(name)
                .font(.system(size: Metro.fontLarge, weight: .regular))
                .foregroundStyle(Metro.accent)
            Text(detail)
                .font(.system(size: Metro.fontSmall, weight: .regular))
                .foregroundStyle(.white)
        }
    }

    private var changelogContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            changelogEntry(
                version: "[1.2.5]",
                sections: [("Changed", [
                    "Renamed to Metro Weather",
                    "New Metro tile app icon: blue tile, white sun and cloud"
                ])])
            changelogEntry(
                version: "[1.2.4]",
                sections: [("Changed", [
                    "Faster slide-in fly-in: no hold before lines fly, shorter settle",
                    "Swiping mid-fly-in no longer ghosts the leaving page"
                ])])
            changelogEntry(
                version: "[1.2.3]",
                sections: [("Fixed", [
                    "Slide-in fly-in no longer leaves a ghost duplicate of each line",
                    "Smoother Pivot swiping: fly-in animation no longer competes with page layout"
                ])])
            changelogEntry(
                version: "[1.2.1]",
                sections: [("Fixed", [
                    "City name now resolves before display: SHENZHEN, CN instead of a placeholder",
                    "Pivot pages fly their lines in on every swipe, not only on first load",
                    "No see-through ghosting between Pivot pages while swiping",
                    "About and changelog no longer overlap when switching tabs"
                ])])
            changelogEntry(
                version: "[1.2.0]",
                sections: [("Added", [
                    "Official Metro Pivot: right now / next 12 hours / next 7 days",
                    "Favorites: save up to 6 places and switch between them",
                    "Search with Open-Meteo geocoding and use my location",
                    "Settings: temperature, wind speed and precipitation units",
                    "About and changelog pages"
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
    let settings: AppSettings
    let locationManager: LocationManager
    let onSelect: (WeatherPlace) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [WeatherPlace] = []
    @State private var isSearching = false
    @State private var errorText: String?
    @State private var waitingForLocation = false

    var body: some View {
        ZStack {
            Metro.background.ignoresSafeArea()
            VStack(spacing: 0) {
                MetroPageHeader(title: MetroStrings.pageSearch)

                VStack(spacing: 12) {
                    HStack(spacing: 8) {
                        // Metro PhoneTextBox, hint: enter location
                        TextField(MetroStrings.searchHint, text: $query)
                            .font(.system(size: Metro.fontMedium))
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(Color.white.opacity(0.12))
                            .overlay(Rectangle().stroke(Color.white.opacity(0.4), lineWidth: 1))
                            .submitLabel(.search)
                            .onSubmit { Task { await search() } }
                        Button(MetroStrings.searchButton) {
                            Task { await search() }
                        }
                        .font(.system(size: Metro.fontNormal))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .overlay(Rectangle().stroke(.white, lineWidth: 1.5))
                        .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || isSearching)
                    }

                    // Full-width Metro button
                    Button(MetroStrings.searchCurrentLocation) {
                        waitingForLocation = true
                        locationManager.requestPermissionAndLocate()
                        if let place = locationManager.resolvedPlace {
                            select(place)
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
        .onChange(of: locationManager.cityName) { _, _ in
            // Select only once reverse geocoding resolved a real
            // city name; never a placeholder.
            guard waitingForLocation,
                  let place = locationManager.resolvedPlace else { return }
            waitingForLocation = false
            select(place)
        }
    }

    // Result row: large place name over small coordinates, bottom
    // margin 10; context menu set as home / add-remove favorite.
    private func resultRow(_ place: WeatherPlace) -> some View {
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
            Button(MetroStrings.menuSetAsHome) { settings.setHome(place) }
            Button(settings.isFavorite(place)
                   ? MetroStrings.menuRemoveFavorite
                   : MetroStrings.menuAddFavorite) {
                settings.toggleFavorite(place)
            }
        }
    }

    private func select(_ place: WeatherPlace) {
        onSelect(place)
        dismiss()
    }

    // Open-Meteo geocoding search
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
                WeatherPlace(name: $0.name, countryCode: $0.countryCode,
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
    let settings: AppSettings
    let onSelect: (WeatherPlace) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var snapshots: [String: WeatherSnapshot] = [:]
    @State private var isLoading = false

    var body: some View {
        ZStack {
            Metro.background.ignoresSafeArea()
            VStack(spacing: 0) {
                MetroPageHeader(title: MetroStrings.pageFavorites)

                // Subtle description, Margin 12,0,12,24
                Text(MetroStrings.favoritesDescription(max: AppSettings.maxFavorites))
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
                            Text(MetroStrings.noLocation)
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

    // Favorite row: forecast-row layout with place badge, context
    // menu set as home / remove.
    private func favoriteRow(_ place: WeatherPlace) -> some View {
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
                    MetroFormat.weatherDescription(code: $0.weatherCode, isDay: $0.isDaylight)
                } ?? "unknown",
                humidityLabel: MetroStrings.labelHum,
                precipitationLabel: MetroStrings.labelPrec,
                windLabel: MetroStrings.labelWind,
                temperature: snapshot.map {
                    MetroFormat.temperature(celsius: $0.temperature, unit: settings.temperatureUnit)
                } ?? "-",
                humidity: snapshot.map { "\(Int(($0.humidity * 100).rounded()))%" } ?? "-",
                precipitation: snapshot.map {
                    "\(Int((($0.hourlyForecast.first?.precipitationChance ?? 0) * 100).rounded()))%"
                } ?? "-",
                wind: snapshot.map {
                    MetroFormat.wind(kmh: $0.windSpeedKmh, unit: settings.windSpeedUnit,
                                    directionDegrees: $0.windDirectionDegrees)
                } ?? "-"
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(MetroStrings.menuSetAsHome) { settings.setHome(place) }
            Button(MetroStrings.menuRemoveFavorite, role: .destructive) {
                settings.removeFavorite(place)
            }
        }
    }

    private func loadSnapshots() async {
        isLoading = true
        for place in settings.favorites {
            let vm = WeatherViewModel()
            await vm.loadWeather(for: place.location, cityName: place.nameLong)
            if let weather = vm.weather {
                snapshots[place.id] = weather
            }
        }
        isLoading = false
    }
}

// MARK: - SettingsPage

struct SettingsPage: View {
    let settings: AppSettings
    let onClearForecast: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var cleared = false

    var body: some View {
        ZStack {
            Metro.background.ignoresSafeArea()
            VStack(spacing: 0) {
                MetroPageHeader(title: MetroStrings.pageSettings)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        // Metro ListPicker x3 for units
                        listPicker(MetroStrings.settingTemperatureUnit,
                                   options: TemperatureUnit.allCases.map(\.displayName),
                                   selected: settings.temperatureUnit.displayName) { index in
                            settings.temperatureUnit = TemperatureUnit.allCases[index]
                        }
                        listPicker(MetroStrings.settingWindSpeedUnit,
                                   options: WindSpeedUnit.allCases.map(\.displayName),
                                   selected: settings.windSpeedUnit.displayName) { index in
                            settings.windSpeedUnit = WindSpeedUnit.allCases[index]
                        }
                        listPicker(MetroStrings.settingPrecipitationUnit,
                                   options: PrecipitationUnit.allCases.map(\.displayName),
                                   selected: settings.precipitationUnit.displayName) { index in
                            settings.precipitationUnit = PrecipitationUnit.allCases[index]
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            toggle(MetroStrings.settingLocationService,
                                   isOn: Binding(get: { settings.locationService },
                                                 set: { settings.locationService = $0 }))
                            Text(MetroStrings.settingLocationServiceDescription)
                                .font(.system(size: Metro.fontMedium, weight: .regular))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Button(MetroStrings.settingClearForecast) {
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
                                 : MetroStrings.settingClearForecastDescription)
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

    // ListPicker: header label over selected value, menu to pick.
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

    // ToggleSwitch: header left, Metro switch right (accent when on)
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
