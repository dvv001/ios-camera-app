import CoreLocation
import Observation
import SwiftUI
import UIKit

// Official Microsoft Metro Pivot layout: Title = place name
// uppercased ("SHENZHEN, CN"), items right now / next 12 hours /
// next 7 days, ApplicationBar favorites/search/refresh +
// settings/about menu items, bar minimized on non-first pages.
// Header metrics from the official Pivot template (Title Margin
// 24,17,0,-7, header PhoneFontSizeExtraExtraLarge SemiLight,
// deselected header 60% white), converted 480px -> 390pt.
//
// Pager bug root-cause fix (1.1.3 device video: half-screen offset,
// title/content misalignment, page overlap):
// 1. PivotTitles used .fixedSize(horizontal:true) inside the root
//    VStack, widening the whole layout beyond the screen; the
//    centered overflow shifted every page. Titles now live in a
//    fixed-height, full-width clipped container (GeometryReader
//    width), so they can never widen the layout.
// 2. The UIScrollView reported its contentSize as intrinsic size,
//    letting SwiftUI propose a wider-than-screen frame. The scroll
//    view now reports no intrinsic size and sizeThatFits returns
//    exactly the proposed size.
// 3. Page width is strictly bounds.width, contentSize is exactly
//    pageCount x bounds.width, initial contentOffset is 0
//    (right now), and title offset is driven by the same fractional
//    progress = contentOffset.x / bounds.width.

private enum PivotPage: Int, CaseIterable {
    case rightNow, next12Hours, next7Days
    var title: String {
        switch self {
        case .rightNow: return MetroStrings.pivotRightNow
        case .next12Hours: return MetroStrings.pivotNext12Hours
        case .next7Days: return MetroStrings.pivotNext7Days
        }
    }
}

private enum AppSheet: Identifiable {
    case favorites, search, settings, about
    var id: Int { hashValue }
}

// Shared Pivot activation, observed by the hosted pages.
// Delivering page/activation through an observable object means
// a page change never rebuilds the hosting controllers'
// rootViews mid-swipe; rebuilding them reset every SlideIn
// state and left a ghost duplicate of each line on device.
// Fractional Pivot progress, written by the scroll delegate on
// every scroll frame (60-120Hz). It lives in its own observable
// read ONLY by PivotTitles: as a @State on ContentView it
// re-evaluated the whole root body (all three AnyView pages,
// app bar, titles) on every frame of a swipe, competing with
// the SlideIn transform animations and dropping frames.
@Observable
@MainActor
final class PivotProgress {
    var value: CGFloat = 0
}

@Observable
@MainActor
final class PivotActivation {
    var page: Int = PivotPage.rightNow.rawValue
    var activation: Int = 0
    var direction: CGFloat = 1

    func trigger(for item: PivotPage) -> Int {
        page == item.rawValue ? activation : -1
    }
}

struct ContentView: View {
    @State private var locationManager = LocationManager()
    @State private var viewModel = WeatherViewModel()
    @State private var settings = AppSettings()
    @State private var sheet: AppSheet?
    @State private var page: Int = PivotPage.rightNow.rawValue
    @State private var progress = PivotProgress()
    @State private var barExpanded = true
    @State private var currentPlace: WeatherPlace?
    @State private var placeIsFallback = false
    @State private var pivotActivation = PivotActivation()

    init(viewModel: WeatherViewModel? = nil) {
        if let viewModel {
            _viewModel = State(initialValue: viewModel)
        }
    }

    var body: some View {
        ZStack {
            Metro.background.ignoresSafeArea()

            VStack(spacing: 0) {
                // Pivot Title: place name uppercased, NO LOCATION
                // before a place is set.
                Text(pivotTitle)
                    .font(.system(size: Metro.fontNormal, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, Metro.margin)
                    .padding(.top, 14) // Pivot template Title Margin 24,17,0,-7 scaled

                PivotTitles(progress: progress) { tapped in
                    page = tapped.rawValue
                }

                if let snapshot = viewModel.weather {
                    PivotPager(
                        pages: [
                            AnyView(RightNowPage(snapshot: snapshot, settings: settings,
                                                 error: viewModel.errorMessage,
                                                 pivot: pivotActivation)),
                            AnyView(Next12HoursPage(snapshot: snapshot, settings: settings,
                                                    pivot: pivotActivation)),
                            AnyView(Next7DaysPage(snapshot: snapshot, settings: settings,
                                                  pivot: pivotActivation))
                        ],
                        token: pagerToken(snapshot: snapshot),
                        progress: progress,
                        page: $page
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // No .clipped(): the scroll view already has
                    // clipsToBounds; a SwiftUI mask over the full
                    // pager forces an offscreen pass per frame.
                } else {
                    loadingOrEmptyView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                appBar
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $sheet) { sheet in
            switch sheet {
            case .favorites:
                FavoritesPage(settings: settings) { place in select(place) }
            case .search:
                SearchPage(settings: settings, locationManager: locationManager) { place in
                    select(place)
                }
            case .settings:
                SettingsPage(settings: settings) {
                    Task { await viewModel.refresh(using: locationManager) }
                }
            case .about:
                AboutPage()
            }
        }
        .task {
            if viewModel.weather == nil {
                if let home = settings.home {
                    select(home)
                } else {
                    locationManager.requestPermissionAndLocate()
                    try? await Task.sleep(for: .seconds(6))
                    if viewModel.weather == nil, viewModel.selectedLocation == nil {
                        placeIsFallback = true
                        select(WeatherPlace(name: "Shenzhen", countryCode: "CN",
                                         latitude: 22.5455, longitude: 114.0683))
                    }
                }
            }
        }
        .onChange(of: locationManager.errorMessage) { _, newError in
            if newError != nil, viewModel.weather == nil, viewModel.selectedLocation == nil {
                placeIsFallback = true
                select(WeatherPlace(name: "Shenzhen", countryCode: "CN",
                                 latitude: 22.5455, longitude: 114.0683))
            }
        }
        .onChange(of: locationManager.location) { _, _ in
            // Coordinates arrive before reverse geocoding; only
            // select once a real city name is resolved, never a
            // placeholder label.
            guard currentPlace == nil || placeIsFallback,
                  let place = locationManager.resolvedPlace else { return }
            select(place)
        }
        .onChange(of: locationManager.cityName) { _, _ in
            guard let place = locationManager.resolvedPlace else { return }
            if currentPlace?.id == place.id {
                currentPlace = place // name resolved, no reload
            } else if currentPlace == nil || placeIsFallback {
                select(place)
            }
        }
        .onChange(of: page) { oldPage, newPage in
            // Pivot SelectionChanged: bar Default on first page,
            // Minimized elsewhere; replay the page's fly-in.
            // Direction follows the official SlideInEffect
            // fromRight rule. Bar mode is a discrete VisualState
            // in WP, no official duration exists, so no invented
            // animation is applied.
            pivotActivation.direction = newPage >= oldPage ? 1 : -1
            pivotActivation.page = newPage
            pivotActivation.activation += 1
            barExpanded = newPage == PivotPage.rightNow.rawValue
        }
    }

    private var pivotTitle: String {
        let name = currentPlace?.nameLong ?? viewModel.weather?.cityName
        guard let name, !name.isEmpty else { return MetroStrings.noLocation }
        return name.uppercased()
    }

    private func select(_ place: WeatherPlace) {
        if place.displayName != "Shenzhen" { placeIsFallback = false }
        currentPlace = place
        if page != PivotPage.rightNow.rawValue {
            page = PivotPage.rightNow.rawValue
        }
        Task { await viewModel.loadWeather(for: place.location, cityName: place.nameLong) }
    }

    private func pagerToken(snapshot: WeatherSnapshot) -> String {
        "\(snapshot.cityName)|\(snapshot.updatedAt.timeIntervalSince1970)|\(snapshot.temperature)|\(viewModel.errorMessage ?? "")|\(settings.temperatureUnit.rawValue)|\(settings.windSpeedUnit.rawValue)|\(settings.precipitationUnit.rawValue)"
    }

    // BuildApplicationBar: favorites, search, refresh buttons;
    // settings/about menu items behind "...". Minimized mode shows
    // only "..." until tapped (WP ApplicationBarMode.Minimized).
    private var appBar: some View {
        Group {
            if barExpanded {
                HStack(spacing: 8) {
                    AppBarButton(systemImage: "star", label: MetroStrings.appBarFavorites) {
                        sheet = .favorites
                    }
                    AppBarButton(systemImage: "magnifyingglass", label: MetroStrings.appBarSearch) {
                        sheet = .search
                    }
                    AppBarButton(systemImage: "arrow.clockwise", label: MetroStrings.appBarRefresh) {
                        Task { await viewModel.refresh(using: locationManager) }
                    }
                    .disabled(viewModel.isLoading)
                    Spacer()
                    if viewModel.isLoading {
                        ProgressView().tint(Metro.accent)
                    }
                    Menu {
                        Button(MetroStrings.appBarSettings) { sheet = .settings }
                        Button(MetroStrings.appBarAbout) { sheet = .about }
                        if let currentPlace {
                            Button(settings.isFavorite(currentPlace)
                                   ? MetroStrings.appBarRemoveFromFavorites
                                   : MetroStrings.appBarAddToFavorites) {
                                settings.toggleFavorite(currentPlace)
                            }
                            Button(MetroStrings.appBarSetAsHome) {
                                settings.setHome(currentPlace)
                            }
                        }
                    } label: {
                        Text("...")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            } else {
                HStack {
                    Spacer()
                    Button {
                        barExpanded = true
                    } label: {
                        Text("...")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 28)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
            }
        }
        .background(Metro.background)
    }

    private var loadingOrEmptyView: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let error = locationManager.errorMessage ?? viewModel.errorMessage {
                Text(MetroStrings.noLocation)
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.white)
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(Metro.subtle)
                Button(MetroStrings.searchButton) { sheet = .search }
                    .font(.headline)
                    .foregroundStyle(Metro.accent)
            } else {
                ProgressView().tint(Metro.accent).scaleEffect(1.2)
                Text("Fetching forecast...")
                    .font(.subheadline)
                    .foregroundStyle(Metro.subtle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Metro.margin)
    }
}

// MARK: - Pivot titles (fly with fractional progress)

private struct PivotTitles: View {
    // Read inside this body only, so per-frame progress writes
    // invalidate just the title row, never the root view.
    let progress: PivotProgress
    let onTap: (PivotPage) -> Void

    private static let spacing: CGFloat = 20 // header padding 24px scaled
    private static let height: CGFloat = 72

    private static let titleWidths: [CGFloat] = PivotPage.allCases.map { item in
        let font = UIFont.systemFont(ofSize: Metro.fontPivotHeader, weight: .light)
        return ceil((item.title as NSString).size(withAttributes: [.font: font]).width)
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

    // Same progress that drives the pager: title i is at leading
    // margin exactly when progress == i.
    private var offsetX: CGFloat {
        let clamped = min(max(progress.value, 0), CGFloat(PivotPage.allCases.count - 1))
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, Self.titleStarts.count - 1)
        let fraction = clamped - CGFloat(lower)
        let interpolated = Self.titleStarts[lower]
            + (Self.titleStarts[upper] - Self.titleStarts[lower]) * fraction
        return Metro.margin - interpolated
    }

    private func opacity(for item: PivotPage) -> Double {
        let distance = min(1, abs(progress.value - CGFloat(item.rawValue)))
        return 1 - 0.40 * Double(distance) // deselected brush 60% white
    }

    var body: some View {
        // Fixed full-width clipped container: the title row is wider
        // than the screen by design (Pivot overflow) and must never
        // widen the root layout.
        GeometryReader { geo in
            HStack(alignment: .firstTextBaseline, spacing: Self.spacing) {
                ForEach(PivotPage.allCases, id: \.self) { item in
                    Button {
                        onTap(item)
                    } label: {
                        Text(item.title)
                            .font(.system(size: Metro.fontPivotHeader, weight: .light))
                            .lineLimit(1)
                            .fixedSize()
                            .foregroundStyle(.white)
                            // Compositing alpha, not text colour:
                            // foregroundStyle opacity re-rasterises
                            // the 54pt glyphs every scroll frame.
                            .opacity(opacity(for: item))
                    }
                    .buttonStyle(.plain)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .offset(x: offsetX)
            .frame(width: geo.size.width, height: Self.height,
                   alignment: .leading)
            .clipped()
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .clipped()
    }
}

// MARK: - UIKit paging scroll view

private final class PagingScrollView: UIScrollView {
    var onLayout: (() -> Void)?

    // Never let contentSize become the intrinsic size: SwiftUI would
    // propose a frame wider than the screen and shift every page.
    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { size }

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

private struct PivotPager: UIViewRepresentable {
    let pages: [AnyView]
    let token: String
    let progress: PivotProgress
    @Binding var page: Int

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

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
        scrollView.isOpaque = true
        scrollView.backgroundColor = Metro.uiBackground
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.contentOffset = .zero // land on right now
        scrollView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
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
        private var laidOutWidth: CGFloat = 0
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
                // Opaque page surface: during a swipe the entering
                // page must fully cover the leaving one, no
                // see-through ghosting. sizingOptions off so the
                // host never resizes itself beyond its page frame.
                host.sizingOptions = []
                host.view.backgroundColor = Metro.uiBackground
                host.view.isOpaque = true
                host.view.clipsToBounds = true
                host.view.autoresizingMask = []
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

            if laidOutWidth == 0 {
                // First real layout: land exactly on the requested
                // page (right now = offset 0 at launch).
                laidOutWidth = width
                isAdjustingOffset = true
                scrollView.contentOffset = CGPoint(
                    x: CGFloat(parent.page) * width, y: 0)
                isAdjustingOffset = false
            } else if abs(laidOutWidth - width) > 0.5 {
                // Width changed (rotation/resize): keep the same
                // fractional progress under the new page width.
                let fraction = scrollView.contentOffset.x / laidOutWidth
                laidOutWidth = width
                isAdjustingOffset = true
                scrollView.contentOffset = CGPoint(x: fraction * width, y: 0)
                isAdjustingOffset = false
            }
        }

        func scrollToRequestedPage(in scrollView: PagingScrollView) {
            guard parent.page != lastRequestedPage else { return }
            lastRequestedPage = parent.page
            let width = scrollView.bounds.width
            guard width > 0, !scrollView.isDragging else { return }
            let targetX = CGFloat(parent.page) * width
            guard abs(scrollView.contentOffset.x - targetX) > 1 else { return }
            scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: true)
        }

        // MARK: UIScrollViewDelegate

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !isAdjustingOffset else { return }
            let width = scrollView.bounds.width
            guard width > 0 else { return }
            let raw = scrollView.contentOffset.x / width
            let clamped = min(max(raw, 0), CGFloat(hosts.count - 1))
            if abs(parent.progress.value - clamped) > 0.0005 {
                parent.progress.value = clamped
            }
            // Selection follows the nearest page while swiping, so
            // the entering page starts its fly-in as it arrives
            // instead of after the swipe settles.
            let nearest = min(max(Int(clamped.rounded()), 0), hosts.count - 1)
            if parent.page != nearest {
                lastRequestedPage = nearest
                parent.page = nearest
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            settlePage(scrollView)
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { settlePage(scrollView) }
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            settlePage(scrollView)
        }

        private func settlePage(_ scrollView: UIScrollView) {
            let width = scrollView.bounds.width
            guard width > 0 else { return }
            let settled = Int((scrollView.contentOffset.x / width).rounded())
            let clamped = min(max(settled, 0), hosts.count - 1)
            lastRequestedPage = clamped
            if parent.page != clamped {
                parent.page = clamped
            }
            let exact = CGFloat(clamped)
            if abs(parent.progress.value - exact) > 0.0005 {
                parent.progress.value = exact
            }
        }
    }
}

// MARK: - Pivot items

private struct PageShell<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        // No background layer and no .clipped() mask here: the
        // hosting view is already opaque black with
        // clipsToBounds, so a full-screen colour layer plus a
        // mask per page was pure overdraw during swipes.
        ScrollView(showsIndicators: false) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Metro.margin) // PivotItem 12 + content 12 scaled
                .padding(.top, 8)
                .padding(.bottom, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// right now: condition grid (icon 100 + 36 gap), 24px spacer,
// two-column metric grid with 24px row/column gaps, forecast time.
private struct RightNowPage: View {
    let snapshot: WeatherSnapshot
    let settings: AppSettings
    let error: String?
    var pivot: PivotActivation
    private var trigger: Int { pivot.trigger(for: .rightNow) }
    private var direction: CGFloat { pivot.direction }

    var body: some View {
        PageShell {
            VStack(alignment: .leading, spacing: 20) { // 24px rows scaled
                if let error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red.opacity(0.9))
                }

                HStack(alignment: .center, spacing: 24) { // 36px gap scaled
                    Image(systemName: snapshot.symbolName)
                        .font(.system(size: 60, weight: .light))
                        .foregroundStyle(.white)
                        .frame(width: 81, height: 81) // 100px icon scaled
                        .slideIn(1, trigger: trigger, direction: direction)
                    VStack(alignment: .leading, spacing: -6) {
                        MetroLabel(text: MetroStrings.labelCondition)
                        MetroConditionText(text: MetroFormat.weatherDescription(
                            code: snapshot.weatherCode, isDay: snapshot.isDaylight))
                    }
                    .slideIn(2, trigger: trigger, direction: direction)
                }

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 20, alignment: .leading),
                        GridItem(.flexible(), spacing: 20, alignment: .leading)
                    ],
                    alignment: .leading,
                    spacing: 20
                ) {
                    metric(MetroStrings.labelTemperature,
                           MetroFormat.temperature(celsius: snapshot.temperature,
                                                  unit: settings.temperatureUnit), line: 3)
                    metric(MetroStrings.labelFeelsLike,
                           MetroFormat.temperature(celsius: snapshot.feelsLike,
                                                  unit: settings.temperatureUnit), line: 4)
                    metric(MetroStrings.labelHumidity,
                           "\(Int((snapshot.humidity * 100).rounded()))%", line: 5)
                    metric(MetroStrings.labelPrecipitation,
                           MetroFormat.precipitation(mm: snapshot.precipitationMm,
                                                    unit: settings.precipitationUnit), line: 6)
                    metric(MetroStrings.labelWindSpeed,
                           MetroFormat.wind(kmh: snapshot.windSpeedKmh,
                                           unit: settings.windSpeedUnit,
                                           directionDegrees: nil), line: 7)
                    metric(MetroStrings.labelWindDirection,
                           MetroFormat.direction(degrees: snapshot.windDirectionDegrees,
                                                shorthand: false), line: 8)
                    metric(MetroStrings.labelPressure,
                           "\(MetroFormat.trimmed(snapshot.pressureHpa)) hPa", line: 9)
                }

                Text(MetroStrings.forecastAsOf(
                    MetroFormat.timeDifference(from: snapshot.updatedAt)))
                    .font(.system(size: Metro.fontSmall, weight: .semibold))
                    .foregroundStyle(Metro.subtle.opacity(0.5)) // LabelTextStyle Opacity 0.5
                    .slideIn(10, trigger: trigger, direction: direction)
            }
        }
    }

    private func metric(_ label: String, _ value: String, line: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            MetroLabel(text: label)
            MetroLargeValue(text: value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .slideIn(line, trigger: trigger, direction: direction)
    }
}

// next 12 hours: ListBox of ForecastRow, HUM/PREC/WIND labels
private struct Next12HoursPage: View {
    let snapshot: WeatherSnapshot
    let settings: AppSettings
    var pivot: PivotActivation
    private var trigger: Int { pivot.trigger(for: .next12Hours) }
    private var direction: CGFloat { pivot.direction }

    var body: some View {
        PageShell {
            // Lazy: only on-screen rows are built and fly in,
            // like the official WP ListBox virtualisation.
            // Eager VStack ran 12 rows x 8 SlideIn animations
            // at once, most of them below the fold.
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(snapshot.hourlyForecast.prefix(12))) { item in
                    ForecastRow(
                        badge: badge(for: item.id),
                        symbolName: item.symbolName,
                        condition: MetroFormat.weatherDescription(
                            code: item.weatherCode,
                            isDay: !item.symbolName.contains("moon")),
                        humidityLabel: MetroStrings.labelHum,
                        precipitationLabel: MetroStrings.labelPrec,
                        windLabel: MetroStrings.labelWind,
                        temperature: MetroFormat.temperature(
                            celsius: item.temperature, unit: settings.temperatureUnit),
                        humidity: "\(Int((item.humidity * 100).rounded()))%",
                        precipitation: "\(Int((item.precipitationChance * 100).rounded()))%",
                        wind: MetroFormat.wind(kmh: item.windSpeedKmh,
                                              unit: settings.windSpeedUnit,
                                              directionDegrees: item.windDirectionDegrees),
                        trigger: trigger,
                        direction: direction
                    )
                }
            }
        }
    }

    // Hourly badge: "ddd t" uppercased. Cached: allocating a
    // DateFormatter per row on every body evaluation landed
    // exactly at fly-in start and hitched the first frames.
    private static let badgeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "EEE h:mm a"
        return formatter
    }()

    private func badge(for date: Date) -> String {
        Self.badgeFormatter.string(from: date)
    }
}

// next 7 days: ListBox of ForecastRow, AVG HUM/MAX PREC/MAX WIND
private struct Next7DaysPage: View {
    let snapshot: WeatherSnapshot
    let settings: AppSettings
    var pivot: PivotActivation
    private var trigger: Int { pivot.trigger(for: .next7Days) }
    private var direction: CGFloat { pivot.direction }

    var body: some View {
        PageShell {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(snapshot.dailyForecast.prefix(7))) { item in
                    ForecastRow(
                        badge: badge(for: item.id),
                        symbolName: item.symbolName,
                        condition: MetroFormat.weatherDescription(
                            code: item.weatherCode, isDay: true),
                        humidityLabel: MetroStrings.labelAvgHum,
                        precipitationLabel: MetroStrings.labelMaxPrec,
                        windLabel: MetroStrings.labelMaxWind,
                        temperature: temperatureRange(item),
                        humidity: "\(Int((item.averageHumidity * 100).rounded()))%",
                        precipitation: "\(Int((item.precipitationChance * 100).rounded()))%",
                        wind: MetroFormat.wind(kmh: item.maxWindSpeedKmh,
                                              unit: settings.windSpeedUnit,
                                              directionDegrees: item.windDirectionDegrees),
                        trigger: trigger,
                        direction: direction
                    )
                }
            }
        }
    }

    // Daily temperature: "max°/min<unit>"
    private func temperatureRange(_ item: DailyWeatherItem) -> String {
        let high = MetroFormat.temperature(celsius: item.highTemperature,
                                          unit: settings.temperatureUnit)
        let low = MetroFormat.temperature(celsius: item.lowTemperature,
                                         unit: settings.temperatureUnit)
        return "\(high)/\(low)"
    }

    // Daily badge "ddd M/dd" uppercased (cached formatter,
    // same reason as the hourly page).
    private static let badgeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "EEE M/dd"
        return formatter
    }()

    private func badge(for date: Date) -> String {
        Self.badgeFormatter.string(from: date)
    }
}

#Preview {
    ContentView()
}
