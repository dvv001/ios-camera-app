# NativeWeatherApp

基于 **SwiftUI**、**Observation (`@Observable`)**、**CoreLocation** 与 **WeatherKit** 构建的原生 iOS 17+ 天气应用。内置 **XcodeGen** 配置与 **GitHub Actions** 工作流，无需本地 Mac 即可在云端编译并打包无签名 `.ipa`。

## 目录结构

```text
NativeWeatherApp/
├── project.yml
├── Resources/
│   └── Info.plist
├── Sources/
│   ├── WeatherApp.swift
│   ├── WeatherModels.swift
│   ├── LocationManager.swift
│   ├── WeatherViewModel.swift
│   └── ContentView.swift
├── .github/
│   └── workflows/
│       └── build-ipa.yml
└── README.md
```

## 通过 GitHub Actions 打包 IPA

1. **上传代码**：将本压缩包解压后的全部文件上传至一个新的 GitHub 仓库根目录（Public 仓库可免费使用无限 macOS 构建分钟数）。
2. **手动触发构建**：进入仓库顶部的 **Actions** 页面，选择左侧 **Build Unsigned IPA** 工作流，点击 **Run workflow → Run workflow**（`workflow_dispatch`），等待约 2–4 分钟。
3. **下载与侧载**：构建完成后，在运行详情页底部的 **Artifacts** 区域下载 **WeatherApp-unsigned**，解压得到 `WeatherApp-unsigned.ipa`，即可使用 AltStore、Sideloadly 或 TrollStore 侧载安装到 iPhone。

## 关于 WeatherKit 与无签名侧载

- 通过 AltStore / Sideloadly / TrollStore 安装的无签名 `.ipa` **无法激活付费 Apple Developer Program 的 WeatherKit 服务端授权**（`com.apple.developer.weatherkit`）。
- **开箱即用模拟数据**：`Sources/WeatherViewModel.swift` 已内置 `loadMockData()`；当 WeatherKit 请求失败或暂无数据时会自动回退到模拟预览数据。你也可以在 `WeatherViewModel` 中新增 `var useMockDataByDefault = true`，并在 `loadWeather(for:cityName:)` 开头判断直接调用 `loadMockData(cityName:)`，实现零报错秒开。
- **免费实时天气方案**：若希望在无付费证书的情况下获取真实天气，可将 `WeatherViewModel.swift` 中的 `WeatherService.shared.weather(for:)` 替换为免 Key 的 [Open-Meteo API](https://open-meteo.com/en/docs) 请求，并映射到现有 `WeatherSnapshot` 模型。

## 本地 Xcode 构建（可选）

如果拥有 Mac 与 Xcode，可在项目根目录运行 `xcodegen generate` 生成 `WeatherApp.xcodeproj`：
1. 在 **Signing & Capabilities** 中选择付费开发者团队并添加 **WeatherKit** 能力。
2. 确认 **Info.plist** 已包含 `NSLocationWhenInUseUsageDescription`。
3. 如暂未配置 WeatherKit 权限，可直接打开 `ContentView.swift` 的 `#Preview` 预览界面。
