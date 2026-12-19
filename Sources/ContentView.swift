import CoreLocation
import SwiftUI

// Metro / HARU-style UI. Data layer (WeatherViewModel / Open-Meteo)
// untouched; only presentation changed.

private enum Metro {
    static let background = Color(red: 0.04, green: 0.04, blue: 0.06)
    static let accent = Color(red: 0.11, green: 0.42, blue: 0.95)
    static let dim = Color.white.opacity(0.45)
    static let faint = Color.white.opacity(0.28)
}

private enum PivotPage: Int, CaseIterable {
    case today, hourly, daily, about
    var title: String {
        switch self {
        case .today: return "right now"
        case .hourly: return "next 12 hours"
        case .daily: return "next 7 days"
        case .about: return "about"
        }
    }
}

struct ContentView: View {
    @State private var locationManager = LocationManager()
    @State private var viewModel = WeatherViewModel()
    @State private var showingSearch = false
    @State private var page: PivotPage? = .today
    @State private var progress: CGFloat = 0
    @State private var titleWidths: [PivotPage: CGFloat] = [:]

    init(viewModel: WeatherViewModel? = nil) {
        if let viewModel {
            _viewModel = State(initialValue: viewModel)
        }
    }

    var body: some View {
        ZStack {
            Metro.background.ignoresSafeArea()

            VStack(spacing: 0) {
                header
                pivotTitles

                if let snapshot = viewModel.weather {
                    pager(snapshot: snapshot)
                } else {
                    loadingOrEmptyView
                        .frame(maxHeight: .infinity)
                }

                appBar
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showingSearch) {
            CitySearchSheet(locationManager: locationManager) { location, name in
                Task { await viewModel.loadWeather(for: location, cityName: name) }
            }
        }
        .task {
            if viewModel.weather == nil {
                locationManager.requestPermissionAndLocate()
                // Location denied / slow / failed: fall back to Shenzhen
                // real data instead of mock data.
                try? await Task.sleep(for: .seconds(6))
                if viewModel.weather == nil, viewModel.selectedLocation == nil {
                    await loadDefaultCity()
                }
            }
        }
        .onChange(of: locationManager.errorMessage) { _, newError in
            if newError != nil, viewModel.weather == nil, viewModel.selectedLocation == nil {
                Task { await loadDefaultCity() }
            }
        }
        .onChange(of: locationManager.location) { _, newLocation in
            guard let newLocation else { return }
            Task {
                await viewModel.loadWeather(for: newLocation, cityName: locationManager.cityName)
            }
        }
        .onChange(of: locationManager.cityName) { _, newName in
            guard let newName, !viewModel.usingMockData, viewModel.selectedLocation == locationManager.location else { return }
            viewModel.selectedCityName = newName
        }
    }

    private func loadDefaultCity() async {
        await viewModel.loadWeather(
            for: CLLocation(latitude: 22.5455, longitude: 114.0683),
            cityName: "深圳")
    }

    // Custom Pivot pager: horizontal paging scroll view whose content
    // offset drives the title row continuously, so titles fly with the
    // finger and settle on release. Pages are clipped by the scroll
    // view, so neighbouring pages never overlap during transition.
    private func pager(snapshot: WeatherSnapshot) -> some View {
        GeometryReader { geo in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    TodayPage(snapshot: snapshot,
                              usingMockData: viewModel.usingMockData,
                              error: viewModel.errorMessage)
                        .frame(width: geo.size.width)
                        .id(PivotPage.today)
                    HourlyPage(items: snapshot.hourlyForecast)
                        .frame(width: geo.size.width)
                        .id(PivotPage.hourly)
                    DailyPage(snapshot: snapshot)
                        .frame(width: geo.size.width)
                        .id(PivotPage.daily)
                    AboutPage(updatedAt: snapshot.updatedAt)
                        .frame(width: geo.size.width)
                        .id(PivotPage.about)
                }
                .scrollTargetLayout()
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: PagerOffsetKey.self,
                            value: proxy.frame(in: .named("pivotPager")).minX)
                    }
                )
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            .coordinateSpace(name: "pivotPager")
            .onPreferenceChange(PagerOffsetKey.self) { minX in
                let raw = geo.size.width > 0 ? -minX / geo.size.width : 0
                progress = min(max(raw, 0), CGFloat(PivotPage.allCases.count - 1))
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("WEATHER")
                .font(.system(size: 13, weight: .semibold))
                .tracking(2)
                .foregroundStyle(.white)
            Spacer()
            Text((viewModel.weather?.cityName ?? viewModel.selectedCityName).uppercased())
                .font(.system(size: 13, weight: .semibold))
                .tracking(1)
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    private var pivotTitles: some View {
        HStack(alignment: .firstTextBaseline, spacing: 22) {
            ForEach(PivotPage.allCases, id: \.self) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.35)) { page = item }
                } label: {
                    Text(item.title)
                        .font(.system(size: 44, weight: .light))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(.white.opacity(titleOpacity(for: item)))
                        .background(
                            GeometryReader { proxy in
                                Color.clear.preference(
                                    key: TitleWidthKey.self,
                                    value: [item: proxy.size.width])
                            }
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
        .offset(x: titleOffsetX)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .onPreferenceChange(TitleWidthKey.self) { widths in
            titleWidths = widths
        }
    }

    private func titleOpacity(for item: PivotPage) -> Double {
        let distance = min(1, abs(progress - CGFloat(item.rawValue)))
        return 1 - 0.62 * Double(distance)
    }

    // Title row x offset interpolated by fractional page progress:
    // the current title sits at the leading margin, neighbours fly
    // in/out continuously with the drag.
    private var titleOffsetX: CGFloat {
        let spacing: CGFloat = 22
        var starts: [CGFloat] = []
        var x: CGFloat = 0
        for item in PivotPage.allCases {
            starts.append(x)
            x += (titleWidths[item] ?? 180) + spacing
        }
        let lower = Int(progress.rounded(.down))
        let upper = min(lower + 1, starts.count - 1)
        let fraction = progress - CGFloat(lower)
        let interpolated = starts[lower] + (starts[upper] - starts[lower]) * fraction
        return 20 - interpolated
    }

    private var appBar: some View {
        HStack(spacing: 28) {
            appBarButton(systemImage: "magnifyingglass") { showingSearch = true }
            appBarButton(systemImage: "arrow.clockwise") {
                Task { await viewModel.refresh(using: locationManager) }
            }
            .disabled(viewModel.isLoading)
            Spacer()
            if viewModel.isLoading {
                ProgressView().tint(Metro.accent)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func appBarButton(systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .light))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .overlay(Circle().stroke(.white.opacity(0.7), lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    private var loadingOrEmptyView: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let error = locationManager.errorMessage ?? viewModel.errorMessage {
                Text("no data")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.white)
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(Metro.dim)
                Button("加载深圳天气") {
                    Task { await loadDefaultCity() }
                }
                .font(.headline)
                .foregroundStyle(Metro.accent)
            } else {
                ProgressView().tint(Metro.accent).scaleEffect(1.2)
                Text("正在获取定位与天气...")
                    .font(.subheadline)
                    .foregroundStyle(Metro.dim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
    }
}

// MARK: - Pages

private struct TodayPage: View {
    let snapshot: WeatherSnapshot
    let usingMockData: Bool
    let error: String?

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                if usingMockData {
                    Text("当前为模拟预览数据")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Metro.accent)
                }
                if let error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red.opacity(0.9))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("CONDITION")
                        .font(.system(size: 12, weight: .semibold))
                        .tracking(1)
                        .foregroundStyle(.white)
                    HStack(alignment: .center, spacing: 14) {
                        Image(systemName: snapshot.symbolName)
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(.white)
                        Text(HaruText.condition(snapshot.conditionDescription))
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(Metro.accent)
                    }
                }

                metricRow("TEMPERATURE", "\(Int(snapshot.temperature.rounded()))°")
                metricRow("FEELS LIKE", "\(Int(snapshot.feelsLike.rounded()))°")
                metricRow("HUMIDITY", "\(Int((snapshot.humidity * 100).rounded()))%")
                metricRow("PRECIPITATION", "\(Int(((snapshot.hourlyForecast.first?.precipitationChance ?? 0) * 100).rounded()))%")
                metricRow("WIND SPEED", "\(Int(snapshot.windSpeedKmh.rounded())) km/h")
                metricRow("WIND DIRECTION", HaruText.windDirection(snapshot.windDirection))
                metricRow("PRESSURE", "\(Int(snapshot.pressureHpa.rounded())) hPa")

                Text("数据来源 Open-Meteo · 更新 \(snapshot.updatedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(Metro.faint)
                    .padding(.bottom, 90)
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
        }
    }

    private func metricRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .tracking(1)
                .foregroundStyle(.white)
            Text(value)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.white)
                .monospacedDigit()
        }
    }
}

// Chinese data-layer strings mapped to HARU-style lowercase English.
private enum HaruText {
    static func condition(_ chinese: String) -> String {
        switch chinese {
        case "晴朗": return "sunny"
        case "晴间多云": return "mostly sunny"
        case "多云": return "partly cloudy"
        case "阴": return "overcast"
        case "雾": return "foggy"
        case "毛毛雨": return "drizzle"
        case "冻毛毛雨": return "freezing drizzle"
        case "雨": return "rain"
        case "大雨": return "heavy rain"
        case "冻雨": return "freezing rain"
        case "雪": return "snow"
        case "大雪": return "heavy snow"
        case "雪粒": return "snow grains"
        case "阵雨": return "showers"
        case "暴雨": return "violent showers"
        case "阵雪": return "snow showers"
        case "雷阵雨": return "thunderstorm"
        case "雷阵雨伴冰雹": return "thunderstorm with hail"
        default: return chinese
        }
    }

    static func windDirection(_ chinese: String) -> String {
        switch chinese {
        case "北": return "north"
        case "东北": return "northeast"
        case "东": return "east"
        case "东南": return "southeast"
        case "南": return "south"
        case "西南": return "southwest"
        case "西": return "west"
        case "西北": return "northwest"
        default: return chinese
        }
    }
}

private struct HourlyPage: View {
    let items: [HourlyWeatherItem]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                ForEach(Array(items.prefix(12))) { item in
                    HStack(spacing: 9) {
                        Text(item.hourLabel)
                            .font(.system(size: 17, weight: .light))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                            .frame(width: 60, height: 60)
                            .background(Metro.accent)
                        Image(systemName: item.symbolName)
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.white)
                            .frame(width: 30)
                        column("TEMP", "\(Int(item.temperature.rounded()))°")
                        column("HUM", "\(Int((item.humidity * 100).rounded()))%")
                        column("PREC", "\(Int((item.precipitationChance * 100).rounded()))%")
                        column("WIND", "\(Int(item.windSpeedKmh.rounded()))")
                    }
                    .padding(.vertical, 8)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
    }

    private func column(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(Metro.dim)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value)
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(.white)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}

private struct DailyPage: View {
    let snapshot: WeatherSnapshot

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                ForEach(Array(snapshot.dailyForecast.prefix(7))) { item in
                    HStack(spacing: 9) {
                        Text(item.dayLabel)
                            .font(.system(size: 17, weight: .light))
                            .foregroundStyle(.white)
                            .frame(width: 60, height: 60)
                            .background(Metro.accent)
                        Image(systemName: item.symbolName)
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.white)
                            .frame(width: 30)
                        column("TEMP", "\(Int(item.lowTemperature.rounded()))°/\(Int(item.highTemperature.rounded()))°")
                        column("AVG HUM", "\(Int((item.averageHumidity * 100).rounded()))%")
                        column("MAX PREC", "\(Int((item.precipitationChance * 100).rounded()))%")
                        column("MAX WIND", "\(Int(item.maxWindSpeedKmh.rounded()))")
                    }
                    .padding(.vertical, 8)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
    }

    private func column(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(Metro.dim)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value)
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(.white)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}

private struct AboutPage: View {
    let updatedAt: Date

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.1"
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .top, spacing: 20) {
                    ZStack(alignment: .bottomLeading) {
                        Rectangle().fill(Metro.accent)
                        Text("v\(version)")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.white)
                            .padding(10)
                    }
                    .frame(width: 132, height: 132)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("WEATHER")
                            .font(.system(size: 12, weight: .semibold))
                            .tracking(2)
                            .foregroundStyle(.white)
                        Text("Metro")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(Metro.accent)
                        Text("made with love <3")
                            .font(.subheadline)
                            .foregroundStyle(Metro.dim)
                            .padding(.top, 14)
                    }
                }

                aboutSection(label: "WEATHER FORECAST & GEOCODING API",
                             link: "Open-Meteo Weather API",
                             detail: "Open-Meteo.com")
                aboutSection(label: "WEATHER ICONS",
                             link: "SF Symbols",
                             detail: "Apple")
                aboutSection(label: "DESIGN",
                             link: "Metro / Pivot",
                             detail: "inspired by Windows Phone")
                aboutSection(label: "LAST UPDATED",
                             link: updatedAt.formatted(date: .abbreviated, time: .shortened),
                             detail: "数据来源 Open-Meteo")
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
    }

    private func aboutSection(label: String, link: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .tracking(1)
                .foregroundStyle(.white)
            Text(link)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Metro.accent)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(Metro.dim)
        }
    }
}

// MARK: - City search (logic unchanged, Metro styling)

private struct CitySearchSheet: View {
    let locationManager: LocationManager
    let onSelect: (CLLocation, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var searchError: String?
    @State private var isSearching = false

    private let presets: [(String, Double, Double)] = [
        ("深圳", 22.5455, 114.0683),
        ("北京", 39.9042, 116.4074),
        ("上海", 31.2304, 121.4737),
        ("洛杉矶", 34.0522, -118.2437),
        ("东京", 35.6762, 139.6503),
        ("伦敦", 51.5072, -0.1276)
    ]

    var body: some View {
        NavigationStack {
            List {
                if let searchError {
                    Text(searchError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                Section("快捷城市") {
                    ForEach(presets, id: \.0) { city in
                        Button(city.0) {
                            onSelect(CLLocation(latitude: city.1, longitude: city.2), city.0)
                            dismiss()
                        }
                        .foregroundStyle(Metro.accent)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Metro.background)
            .navigationTitle("切换城市")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "输入城市名（如 杭州 / Seattle）")
            .onSubmit(of: .search) {
                Task { await performSearch() }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSearching {
                        ProgressView()
                    } else {
                        Button("搜索") {
                            Task { await performSearch() }
                        }
                        .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func performSearch() async {
        isSearching = true
        searchError = nil
        do {
            let result = try await locationManager.searchCity(query: query)
            onSelect(result.location, result.name)
            dismiss()
        } catch {
            searchError = error.localizedDescription
        }
        isSearching = false
    }
}

// MARK: - Pivot preference keys

private struct PagerOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct TitleWidthKey: PreferenceKey {
    static var defaultValue: [PivotPage: CGFloat] = [:]
    static func reduce(value: inout [PivotPage: CGFloat],
                       nextValue: () -> [PivotPage: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

#Preview {
    ContentView(viewModel: .preview)
}
