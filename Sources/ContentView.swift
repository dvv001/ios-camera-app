import SwiftUI

struct ContentView: View {
    @StateObject private var locationManager = LocationManager()
    @StateObject private var viewModel = WeatherViewModel()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let snapshot = viewModel.snapshot {
                        header(snapshot)
                        hourlySection(snapshot)
                        dailySection(snapshot)
                        detailGrid(snapshot)
                    } else if viewModel.isLoading {
                        ProgressView("正在获取天气…")
                            .padding(.top, 120)
                    } else {
                        ContentUnavailableView(
                            "暂无天气数据",
                            systemImage: "cloud.sun",
                            description: Text(viewModel.errorMessage ?? "下拉刷新或点右上角定位重试。")
                        )
                        .padding(.top, 80)
                    }
                    if let error = viewModel.errorMessage, viewModel.snapshot != nil {
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("数据来源：Open-Meteo")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                .padding()
            }
            .navigationTitle(viewModel.snapshot?.cityName ?? "天气")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        locationManager.requestLocation()
                    } label: {
                        Image(systemName: "location.fill")
                    }
                    .accessibilityLabel("定位")
                }
            }
            .refreshable { await viewModel.refresh() }
        }
        .task {
            locationManager.requestLocation()
            await viewModel.loadDefaultCity()
        }
        .onReceive(locationManager.$location.compactMap { $0 }) { newLocation in
            Task { await viewModel.loadWeather(for: newLocation, cityName: locationManager.cityName) }
        }
    }

    private func header(_ s: WeatherSnapshot) -> some View {
        VStack(spacing: 6) {
            Image(systemName: s.symbolName)
                .font(.system(size: 56))
                .symbolRenderingMode(.multicolor)
            Text("\(Int(s.temperature.rounded()))°")
                .font(.system(size: 72, weight: .thin))
            Text(s.conditionText).font(.title3)
            if let today = s.daily.first {
                Text("最高 \(Int(today.tempMax.rounded()))°  最低 \(Int(today.tempMin.rounded()))°")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private func hourlySection(_ s: WeatherSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("未来 24 小时").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(s.hourly) { h in
                        VStack(spacing: 6) {
                            Text(h.time).font(.caption).foregroundStyle(.secondary)
                            Image(systemName: h.symbolName).symbolRenderingMode(.multicolor)
                            Text("\(Int(h.temperature.rounded()))°").font(.callout)
                            if h.precipitationProbability > 0 {
                                Text("\(h.precipitationProbability)%")
                                    .font(.caption2).foregroundStyle(.blue)
                            }
                        }
                    }
                }
            }
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func dailySection(_ s: WeatherSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("7 天预报").font(.headline)
            ForEach(s.daily) { d in
                HStack {
                    Text(d.date).frame(width: 56, alignment: .leading)
                    Image(systemName: d.symbolName).symbolRenderingMode(.multicolor)
                    Text(WeatherCodeMapper.text(for: d.weatherCode))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if d.precipitationProbabilityMax > 0 {
                        Text("\(d.precipitationProbabilityMax)%")
                            .font(.caption).foregroundStyle(.blue)
                    }
                    Text("\(Int(d.tempMin.rounded()))° / \(Int(d.tempMax.rounded()))°")
                }
                if d.id != s.daily.last?.id { Divider() }
            }
        }
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func detailGrid(_ s: WeatherSnapshot) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            detailCard(title: "体感温度", value: "\(Int(s.apparentTemperature.rounded()))°", symbol: "thermometer.medium")
            detailCard(title: "湿度", value: "\(s.humidity)%", symbol: "humidity.fill")
            detailCard(title: "风速", value: "\(Int(s.windSpeed.rounded())) km/h", symbol: "wind")
            detailCard(title: "天气", value: s.conditionText, symbol: s.symbolName)
        }
    }

    private func detailCard(title: String, value: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}
