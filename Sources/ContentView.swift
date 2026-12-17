import CoreLocation
import SwiftUI

struct ContentView: View {
    @State private var locationManager = LocationManager()
    @State private var viewModel = WeatherViewModel()
    @State private var showingSearch = false

    init(viewModel: WeatherViewModel? = nil) {
        if let viewModel {
            _viewModel = State(initialValue: viewModel)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: viewModel.weather?.skyGradientColors ?? [
                        Color(red: 0.14, green: 0.44, blue: 0.78),
                        Color(red: 0.35, green: 0.65, blue: 0.90)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                if let snapshot = viewModel.weather {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 16) {
                            if viewModel.usingMockData {
                                MockDataBanner()
                            }

                            if let error = locationManager.errorMessage ?? viewModel.errorMessage {
                                ErrorBanner(message: error)
                            }

                            CurrentWeatherHeader(snapshot: snapshot)

                            HourlyForecastCard(items: snapshot.hourlyForecast)

                            DailyForecastCard(
                                items: snapshot.dailyForecast,
                                currentTemp: snapshot.temperature,
                                globalMin: snapshot.globalDailyMin,
                                globalMax: snapshot.globalDailyMax
                            )

                            MetricsGridView(metrics: snapshot.metrics)

                            WeatherAttributionFooter(updatedAt: snapshot.updatedAt)
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 32)
                    }
                    .refreshable {
                        await viewModel.refresh(using: locationManager)
                    }
                } else {
                    loadingOrEmptyView
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingSearch = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.white)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await viewModel.refresh(using: locationManager) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(.white)
                    }
                    .disabled(viewModel.isLoading)
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingSearch) {
                CitySearchSheet(locationManager: locationManager) { location, name in
                    Task {
                        await viewModel.loadWeather(for: location, cityName: name)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            if viewModel.weather == nil {
                locationManager.requestPermissionAndLocate()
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

    private var loadingOrEmptyView: some View {
        VStack(spacing: 16) {
            if let error = locationManager.errorMessage ?? viewModel.errorMessage {
                Image(systemName: "location.slash.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.white.opacity(0.9))
                Text(error)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 24)
                Button("加载模拟数据预览") {
                    viewModel.loadMockData(cityName: "上海")
                }
                .buttonStyle(.borderedProminent)
            } else {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.2)
                Text("正在获取定位与天气...")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
    }
}

// MARK: - Subviews

private struct CurrentWeatherHeader: View {
    let snapshot: WeatherSnapshot

    var body: some View {
        VStack(spacing: 6) {
            Text(snapshot.cityName)
                .font(.system(size: 32, weight: .regular))
                .foregroundStyle(.white)

            Text("\(Int(snapshot.temperature.rounded()))°")
                .font(.system(size: 88, weight: .thin))
                .foregroundStyle(.white)
                .monospacedDigit()

            HStack(spacing: 8) {
                Image(systemName: snapshot.symbolName)
                    .symbolRenderingMode(.multicolor)
                    .font(.title3)
                Text(snapshot.conditionDescription)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.white.opacity(0.92))
            }

            Text("最高 \(Int(snapshot.highTemperature.rounded()))°  最低 \(Int(snapshot.lowTemperature.rounded()))°")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
                .monospacedDigit()
        }
        .padding(.top, 8)
        .padding(.bottom, 16)
    }
}

private struct HourlyForecastCard: View {
    let items: [HourlyWeatherItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("逐小时预报", systemImage: "clock")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.75))

            Divider().overlay(.white.opacity(0.2))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    ForEach(items) { item in
                        VStack(spacing: 10) {
                            Text(item.hourLabel)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white)
                            Image(systemName: item.symbolName)
                                .symbolRenderingMode(.multicolor)
                                .font(.title3)
                                .frame(height: 24)
                            if item.precipitationChance >= 0.1 {
                                Text("\(Int((item.precipitationChance * 100).rounded()))%")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.cyan)
                                    .monospacedDigit()
                            } else {
                                Text(" ")
                                    .font(.caption2)
                            }
                            Text("\(Int(item.temperature.rounded()))°")
                                .font(.headline.weight(.medium))
                                .foregroundStyle(.white)
                                .monospacedDigit()
                        }
                        .frame(minWidth: 44)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct DailyForecastCard: View {
    let items: [DailyWeatherItem]
    let currentTemp: Double
    let globalMin: Double
    let globalMax: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("10 天天气预报", systemImage: "calendar")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.75))

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    Divider().overlay(.white.opacity(0.18))
                    HStack(spacing: 12) {
                        Text(item.dayLabel)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .frame(width: 48, alignment: .leading)

                        VStack(spacing: 2) {
                            Image(systemName: item.symbolName)
                                .symbolRenderingMode(.multicolor)
                                .font(.body)
                            if item.precipitationChance >= 0.15 {
                                Text("\(Int((item.precipitationChance * 100).rounded()))%")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.cyan)
                                    .monospacedDigit()
                            }
                        }
                        .frame(width: 36)

                        Text("\(Int(item.lowTemperature.rounded()))°")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.7))
                            .monospacedDigit()
                            .frame(width: 32, alignment: .trailing)

                        TemperatureRangeBar(
                            low: item.lowTemperature,
                            high: item.highTemperature,
                            globalMin: globalMin,
                            globalMax: globalMax,
                            current: item.isToday ? currentTemp : nil
                        )

                        Text("\(Int(item.highTemperature.rounded()))°")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                            .frame(width: 32, alignment: .trailing)
                    }
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct TemperatureRangeBar: View {
    let low: Double
    let high: Double
    let globalMin: Double
    let globalMax: Double
    let current: Double?

    var body: some View {
        GeometryReader { proxy in
            let totalSpan = max(globalMax - globalMin, 1)
            let startRatio = max(0, min(1, (low - globalMin) / totalSpan))
            let endRatio = max(startRatio, min(1, (high - globalMin) / totalSpan))
            let width = proxy.size.width
            let barStart = startRatio * width
            let barWidth = max(6, (endRatio - startRatio) * width)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.black.opacity(0.22))
                    .frame(height: 5)

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [.cyan, .yellow, .orange],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: barWidth, height: 5)
                    .offset(x: barStart)

                if let current {
                    let dotRatio = max(0, min(1, (current - globalMin) / totalSpan))
                    Circle()
                        .fill(.white)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(.black.opacity(0.25), lineWidth: 1))
                        .offset(x: dotRatio * width - 4)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 16)
    }
}

private struct MetricsGridView: View {
    let metrics: [WeatherMetricItem]

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(metrics) { metric in
                VStack(alignment: .leading, spacing: 8) {
                    Label(metric.title, systemImage: metric.systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.72))

                    Text(metric.value)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                        .monospacedDigit()

                    Spacer(minLength: 0)

                    Text(metric.subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
    }
}

private struct MockDataBanner: View {
    var body: some View {
        Label("当前为模拟预览数据（配置 WeatherKit 权限后自动切换实时数据）", systemImage: "info.circle")
            .font(.caption)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct ErrorBanner: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.red.opacity(0.32), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct WeatherAttributionFooter: View {
    let updatedAt: Date

    var body: some View {
        VStack(spacing: 4) {
            Text(" Weather · 数据来源 WeatherKit")
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.7))
            Text("更新时间：\(updatedAt.formatted(date: .omitted, time: .shortened))")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.top, 8)
    }
}

private struct CitySearchSheet: View {
    let locationManager: LocationManager
    let onSelect: (CLLocation, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var searchError: String?
    @State private var isSearching = false

    private let presets: [(String, Double, Double)] = [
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
                    }
                }
            }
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
