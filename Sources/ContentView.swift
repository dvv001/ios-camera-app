import CoreLocation
import SwiftUI
import UIKit

// Metro / HARU-style UI. Data layer (WeatherViewModel / Open-Meteo)
// untouched; only presentation changed.
//
// Pivot pager is UIKit UIScrollView (isPagingEnabled + delegate
// scrollViewDidScroll) hosted via UIViewRepresentable. The previous
// SwiftUI ScrollView + PreferenceKey offset read froze the titles and
// ghosted pages on device; onScrollGeometryChange needs iOS 18 while
// deployment target is iOS 17, so UIKit is the stable route.

private enum Metro {
    static let background = Color(red: 0.04, green: 0.04, blue: 0.06)
    static let uiBackground = UIColor(red: 0.04, green: 0.04, blue: 0.06, alpha: 1)
    static let accent = Color(red: 0.11, green: 0.42, blue: 0.95)
    static let dim = Color.white.opacity(0.60) // PhoneSubtleBrush #99FFFFFF
    static let faint = Color.white.opacity(0.32)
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
    @State private var page: Int = PivotPage.today.rawValue
    @State private var progress: CGFloat = 0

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
                PivotTitles(progress: progress) { tapped in
                    page = tapped.rawValue
                }

                if let snapshot = viewModel.weather {
                    PivotPager(
                        pages: [
                            AnyView(TodayPage(snapshot: snapshot,
                                              usingMockData: viewModel.usingMockData,
                                              error: viewModel.errorMessage)),
                            AnyView(HourlyPage(items: snapshot.hourlyForecast)),
                            AnyView(DailyPage(snapshot: snapshot)),
                            AnyView(AboutPage(updatedAt: snapshot.updatedAt))
                        ],
                        token: pagerToken(snapshot: snapshot),
                        progress: $progress,
                        page: $page
                    )
                    .clipped()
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

    // Pages are rebuilt only when weather data actually changes, not on
    // every scroll-progress frame.
    private func pagerToken(snapshot: WeatherSnapshot) -> String {
        "\(snapshot.cityName)|\(snapshot.updatedAt.timeIntervalSince1970)|\(snapshot.temperature)|\(viewModel.usingMockData)|\(viewModel.errorMessage ?? "")"
    }

    private func loadDefaultCity() async {
        await viewModel.loadWeather(
            for: CLLocation(latitude: 22.5455, longitude: 114.0683),
            cityName: "深圳")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("WEATHER")
                .font(.system(size: 14, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(.white)
            Spacer()
            Text((viewModel.weather?.cityName ?? viewModel.selectedCityName).uppercased())
                .font(.system(size: 14, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14) // Pivot template Title Margin 24,17,0,-7 scaled
    }

    private var appBar: some View {
        HStack(spacing: 24) {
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
        .padding(.vertical, 9) // app bar 72px scaled = 58pt total
        .background(Metro.background)
    }

    private func appBarButton(systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .light)) // 26px glyph scaled
                .foregroundStyle(.white)
                .frame(width: 40, height: 40) // 48px circle scaled
                .overlay(Circle().stroke(.white, lineWidth: 1.5))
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

// MARK: - Pivot titles (fly with fractional progress)

private struct PivotTitles: View {
    let progress: CGFloat
    let onTap: (PivotPage) -> Void

    private static let fontSize: CGFloat = 54 // PhoneFontSizeExtraExtraLarge 72px x0.8125=58.5, SF wider -> 54
    private static let spacing: CGFloat = 20 // header padding 24px scaled
    private static let leadingMargin: CGFloat = 20

    // Measured with the same UIFont the Text renders with, so offsets
    // are exact without PreferenceKey round-trips.
    private static let titleWidths: [CGFloat] = PivotPage.allCases.map { item in
        let font = UIFont.systemFont(ofSize: fontSize, weight: .light)
        let width = (item.title as NSString).size(withAttributes: [.font: font]).width
        return ceil(width)
    }

    private static let titleStarts: [CGFloat] = {
        var starts: [CGFloat] = []
        var x: CGFloat = 0
        for width in titleWidths {
            starts.append(x)
            x += width + spacing
        }
        return starts
    }()

    private var offsetX: CGFloat {
        let clamped = min(max(progress, 0), CGFloat(PivotPage.allCases.count - 1))
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, Self.titleStarts.count - 1)
        let fraction = clamped - CGFloat(lower)
        let interpolated = Self.titleStarts[lower]
            + (Self.titleStarts[upper] - Self.titleStarts[lower]) * fraction
        return Self.leadingMargin - interpolated
    }

    private func opacity(for item: PivotPage) -> Double {
        let distance = min(1, abs(progress - CGFloat(item.rawValue)))
        return 1 - 0.40 * Double(distance) // deselected brush 60% white
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.spacing) {
            ForEach(PivotPage.allCases, id: \.self) { item in
                Button {
                    onTap(item)
                } label: {
                    Text(item.title)
                        .font(.system(size: Self.fontSize, weight: .light))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(.white.opacity(opacity(for: item)))
                }
                .buttonStyle(.plain)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.vertical, 6)
        .offset(x: offsetX)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}

// MARK: - UIKit paging scroll view

private final class PagingScrollView: UIScrollView {
    var onLayout: (() -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

private struct PivotPager: UIViewRepresentable {
    let pages: [AnyView]
    let token: String
    @Binding var progress: CGFloat
    @Binding var page: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> PagingScrollView {
        let scrollView = PagingScrollView()
        scrollView.isPagingEnabled = true
        scrollView.bounces = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.alwaysBounceVertical = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.isDirectionalLockEnabled = true
        scrollView.clipsToBounds = true
        scrollView.backgroundColor = Metro.uiBackground
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = context.coordinator
        context.coordinator.attach(to: scrollView, pages: pages, token: token)
        return scrollView
    }

    func updateUIView(_ scrollView: PagingScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.updatePages(pages, token: token)
        coordinator.layoutPages(in: scrollView)
        coordinator.scrollToRequestedPage(in: scrollView)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: PivotPager
        private var hosts: [UIHostingController<AnyView>] = []
        private var currentToken: String?
        private var lastRequestedPage: Int
        private var lastPageWidth: CGFloat = 0
        private var isAdjustingOffset = false

        init(parent: PivotPager) {
            self.parent = parent
            self.lastRequestedPage = parent.page
        }

        func attach(to scrollView: PagingScrollView, pages: [AnyView], token: String) {
            currentToken = token
            hosts = pages.map { pageView in
                let host = UIHostingController(rootView: pageView)
                host.safeAreaRegions = []
                host.view.backgroundColor = Metro.uiBackground
                host.view.clipsToBounds = true
                scrollView.addSubview(host.view)
                return host
            }
            scrollView.onLayout = { [weak self, weak scrollView] in
                guard let self, let scrollView else { return }
                self.layoutPages(in: scrollView)
            }
        }

        func updatePages(_ pages: [AnyView], token: String) {
            guard token != currentToken else { return }
            currentToken = token
            for (host, pageView) in zip(hosts, pages) {
                host.rootView = pageView
            }
        }

        func layoutPages(in scrollView: PagingScrollView) {
            let width = scrollView.bounds.width
            let height = scrollView.bounds.height
            guard width > 0, height > 0, !hosts.isEmpty else { return }

            let fraction: CGFloat
            if lastPageWidth > 0, abs(lastPageWidth - width) > 0.5 {
                fraction = scrollView.contentOffset.x / lastPageWidth
            } else {
                fraction = scrollView.contentOffset.x / width
            }

            for (index, host) in hosts.enumerated() {
                let frame = CGRect(x: CGFloat(index) * width, y: 0,
                                   width: width, height: height)
                if host.view.frame != frame {
                    host.view.frame = frame
                }
            }
            let contentSize = CGSize(width: width * CGFloat(hosts.count),
                                     height: height)
            if scrollView.contentSize != contentSize {
                scrollView.contentSize = contentSize
            }

            if abs(lastPageWidth - width) > 0.5 {
                lastPageWidth = width
                isAdjustingOffset = true
                scrollView.contentOffset = CGPoint(x: fraction * width, y: 0)
                isAdjustingOffset = false
            }
        }

        func scrollToRequestedPage(in scrollView: PagingScrollView) {
            guard parent.page != lastRequestedPage else { return }
            lastRequestedPage = parent.page
            let width = scrollView.bounds.width
            guard width > 0 else { return }
            let targetX = CGFloat(parent.page) * width
            // Already there (page came from the scroll delegate): no-op.
            guard abs(scrollView.contentOffset.x - targetX) > 1 else { return }
            guard !scrollView.isDragging else { return }
            scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: true)
        }

        // MARK: UIScrollViewDelegate

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !isAdjustingOffset else { return }
            let width = scrollView.bounds.width
            guard width > 0 else { return }
            let raw = scrollView.contentOffset.x / width
            let clamped = min(max(raw, 0), CGFloat(hosts.count - 1))
            if abs(parent.progress - clamped) > 0.0005 {
                parent.progress = clamped
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            settlePage(scrollView)
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                settlePage(scrollView)
            }
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            settlePage(scrollView)
        }

        private func settlePage(_ scrollView: UIScrollView) {
            let width = scrollView.bounds.width
            guard width > 0 else { return }
            let settled = Int((scrollView.contentOffset.x / width).rounded())
            let clamped = min(max(settled, 0), hosts.count - 1)
            if parent.page != clamped {
                parent.page = clamped
            }
            let exact = CGFloat(clamped)
            if abs(parent.progress - exact) > 0.0005 {
                parent.progress = exact
            }
        }
    }
}

// MARK: - Pages

private struct PageShell<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(showsIndicators: false) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
        }
        .background(Metro.background)
        .clipped()
    }
}

private struct TodayPage: View {
    let snapshot: WeatherSnapshot
    let usingMockData: Bool
    let error: String?

    var body: some View {
        PageShell {
            VStack(alignment: .leading, spacing: 20) { // Haru row gap 24px scaled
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

                VStack(alignment: .leading, spacing: 2) {
                    Text("CONDITION")
                        .font(.system(size: 13, weight: .semibold))
                        .tracking(0.5)
                        .foregroundStyle(Metro.dim)
                    HStack(alignment: .center, spacing: 24) { // Haru icon gap column 36px scaled
                        Image(systemName: snapshot.symbolName)
                            .font(.system(size: 60, weight: .light)) // Haru icon 100px scaled=81 frame
                            .foregroundStyle(.white)
                        Text(HaruText.condition(snapshot.conditionDescription))
                            .font(.system(size: 34, weight: .light)) // PhoneFontSizeExtraLarge 42.667px scaled
                            .foregroundStyle(Metro.accent)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }

                // Two-column metric grid, HARU layout:
                // TEMPERATURE | FEELS LIKE, HUMIDITY | PRECIPITATION, ...
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 20, alignment: .leading), // Haru column gap 24px scaled
                        GridItem(.flexible(), spacing: 20, alignment: .leading)
                    ],
                    alignment: .leading,
                    spacing: 20
                ) {
                    metric("TEMPERATURE", "\(Int(snapshot.temperature.rounded()))°")
                    metric("FEELS LIKE", "\(Int(snapshot.feelsLike.rounded()))°")
                    metric("HUMIDITY", "\(Int((snapshot.humidity * 100).rounded()))%")
                    metric("PRECIPITATION", "\(Int(((snapshot.hourlyForecast.first?.precipitationChance ?? 0) * 100).rounded()))%")
                    metric("WIND SPEED", "\(Int(snapshot.windSpeedKmh.rounded())) km/h")
                    metric("WIND DIRECTION", HaruText.windDirection(snapshot.windDirection))
                    metric("PRESSURE", "\(Int(snapshot.pressureHpa.rounded())) hPa")
                }

                Text("数据来源 Open-Meteo · 更新 \(snapshot.updatedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(Metro.faint)
            }
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 13, weight: .semibold)) // PhoneFontSizeSmall 18.667px scaled=15, SF wider -> 13
                .tracking(0.5)
                .foregroundStyle(Metro.dim) // LabelTextStyle PhoneSubtleBrush
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.system(size: 27, weight: .regular)) // PhoneFontSizeLarge 32px scaled=26
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    static func condition(forSymbol symbol: String) -> String {
        switch symbol {
        case "sun.max.fill": return "sunny"
        case "moon.stars.fill": return "clear"
        case "cloud.sun.fill", "cloud.moon.fill": return "partly cloudy"
        case "cloud.fill": return "overcast"
        case "cloud.fog.fill": return "foggy"
        case "cloud.drizzle.fill": return "drizzle"
        case "cloud.rain.fill": return "rain"
        case "cloud.heavyrain.fill": return "heavy rain"
        case "cloud.snow.fill": return "snow"
        case "cloud.bolt.rain.fill": return "thunderstorm"
        default: return "cloudy"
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

    static func weekday(_ date: Date) -> String {
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let weekday = Calendar.current.component(.weekday, from: date)
        return names[(weekday - 1 + 7) % 7]
    }
}

// Shared HARU block: blue tile, condition row, four loose columns.
private struct ForecastBlock: View {
    let tileText: String
    let symbolName: String
    let columns: [(String, String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tileText)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(.white)
                .monospacedDigit()
                .padding(.horizontal, 5)
                .padding(.vertical, 5) // Haru tile Margin 6px scaled
                .background(Metro.accent)

            HStack(alignment: .center, spacing: 24) {
                Image(systemName: symbolName)
                    .font(.system(size: 44, weight: .light)) // Haru row icon 66px scaled=54 frame
                    .foregroundStyle(.white)
                    .frame(width: 54, alignment: .leading)
                VStack(alignment: .leading, spacing: 0) {
                    Text("CONDITION")
                        .font(.system(size: 13, weight: .semibold))
                        .tracking(0.5)
                        .foregroundStyle(Metro.dim)
                    Text(HaruText.condition(forSymbol: symbolName))
                        .font(.system(size: 34, weight: .light)) // ConditionTextStyle ExtraLarge scaled
                        .foregroundStyle(Metro.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }

            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(column.0)
                            .font(.system(size: 13, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(Metro.dim)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text(column.1)
                            .font(.system(size: 17, weight: .regular)) // PhoneFontSizeNormal 20px scaled=16
                            .foregroundStyle(.white)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

private struct HourlyPage: View {
    let items: [HourlyWeatherItem]

    var body: some View {
        PageShell {
            VStack(alignment: .leading, spacing: 39) { // Haru ForecastRow bottom margin 48px scaled
                ForEach(Array(items.prefix(12))) { item in
                    ForecastBlock(
                        tileText: tileText(for: item),
                        symbolName: item.symbolName,
                        columns: [
                            ("TEMP", "\(Int(item.temperature.rounded()))°"),
                            ("HUM", "\(Int((item.humidity * 100).rounded()))%"),
                            ("PREC", "\(Int((item.precipitationChance * 100).rounded()))%"),
                            ("WIND", "\(Int(item.windSpeedKmh.rounded())) km/h")
                        ]
                    )
                }
            }
        }
    }

    private func tileText(for item: HourlyWeatherItem) -> String {
        let hour = Calendar.current.component(.hour, from: item.id)
        return "\(HaruText.weekday(item.id)) \(hour):00"
    }
}

private struct DailyPage: View {
    let snapshot: WeatherSnapshot

    var body: some View {
        PageShell {
            VStack(alignment: .leading, spacing: 39) { // Haru ForecastRow bottom margin 48px scaled
                ForEach(Array(snapshot.dailyForecast.prefix(7))) { item in
                    ForecastBlock(
                        tileText: tileText(for: item),
                        symbolName: item.symbolName,
                        columns: [
                            ("TEMP", "\(Int(item.highTemperature.rounded()))°/\(Int(item.lowTemperature.rounded()))°"),
                            ("AVG HUM", "\(Int((item.averageHumidity * 100).rounded()))%"),
                            ("MAX PREC", "\(Int((item.precipitationChance * 100).rounded()))%"),
                            ("MAX WIND", "\(Int(item.maxWindSpeedKmh.rounded())) km/h")
                        ]
                    )
                }
            }
        }
    }

    private func tileText(for item: DailyWeatherItem) -> String {
        let components = Calendar.current.dateComponents([.month, .day], from: item.id)
        return "\(HaruText.weekday(item.id)) \(components.month ?? 0)/\(components.day ?? 0)"
    }
}

private struct AboutPage: View {
    let updatedAt: Date

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.3"
    }

    var body: some View {
        PageShell {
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
            .padding(.top, 2)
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

#Preview {
    ContentView(viewModel: .preview)
}
