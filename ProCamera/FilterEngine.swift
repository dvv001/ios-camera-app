import CoreImage
import CoreVideo
import Foundation
import ImageIO
import Metal
import UIKit

// MARK: - Filter definitions

enum PhotoFilter: String, CaseIterable, Identifiable {
    case none
    case film
    case mono
    case vintage
    case vivid
    case warm
    case cool
    case fade
    case noir
    // ZV1-Custom 26 款（参数见 ZV1Looks.json，MIT，见 ZV1Looks-MIT.txt）
    case zv1ST, zv1PT, zv1NT, zv1FL, zv1FL2, zv1FL3, zv1IN, zv1SH
    case zv1ClassicChrome, zv1ClassicNeg, zv1NostalgicNeg, zv1Astia, zv1Velvia
    case zv1ProNegHi, zv1ProNegStd, zv1Provia, zv1RealaAce, zv1Eterna
    case zv1BleachBypass, zv1Acros, zv1GRPositive, zv1GRNegative
    case zv1SigmaPowderBlue, zv1SigmaWarmGold, zv1SigmaForestGreen, zv1SigmaTealOrange

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "原图"
        case .film: return "胶片"
        case .mono: return "黑白"
        case .vintage: return "复古"
        case .vivid: return "鲜艳"
        case .warm: return "暖调"
        case .cool: return "冷调"
        case .fade: return "褪色"
        case .noir: return "黑金"
        case .zv1ST: return "ST"
        case .zv1PT: return "PT"
        case .zv1NT: return "NT"
        case .zv1FL: return "FL"
        case .zv1FL2: return "FL2"
        case .zv1FL3: return "FL3"
        case .zv1IN: return "IN"
        case .zv1SH: return "SH"
        case .zv1ClassicChrome: return "ClassicChrome"
        case .zv1ClassicNeg: return "ClassicNeg"
        case .zv1NostalgicNeg: return "NostalgicNeg"
        case .zv1Astia: return "Astia"
        case .zv1Velvia: return "Velvia"
        case .zv1ProNegHi: return "ProNegHi"
        case .zv1ProNegStd: return "ProNegStd"
        case .zv1Provia: return "Provia"
        case .zv1RealaAce: return "RealaAce"
        case .zv1Eterna: return "Eterna"
        case .zv1BleachBypass: return "BleachBypass"
        case .zv1Acros: return "Acros"
        case .zv1GRPositive: return "GR_Positive"
        case .zv1GRNegative: return "GR_Negative"
        case .zv1SigmaPowderBlue: return "Sigma PowderBlue"
        case .zv1SigmaWarmGold: return "Sigma WarmGold"
        case .zv1SigmaForestGreen: return "Sigma ForestGreen"
        case .zv1SigmaTealOrange: return "Sigma Teal&Orange"
        }
    }

    /// ZV1Looks.json 里的参数 id；非 ZV1 滤镜为 nil。
    var zv1LookID: String? {
        switch self {
        case .zv1ST: return "zv1m2-st"
        case .zv1PT: return "zv1m2-pt"
        case .zv1NT: return "zv1m2-nt"
        case .zv1FL: return "zv1m2-fl"
        case .zv1FL2: return "sony-fl2"
        case .zv1FL3: return "sony-fl3"
        case .zv1IN: return "zv1m2-in"
        case .zv1SH: return "zv1m2-sh"
        case .zv1ClassicChrome: return "fuji-cc"
        case .zv1ClassicNeg: return "fuji-nc"
        case .zv1NostalgicNeg: return "fuji-nn"
        case .zv1Astia: return "fuji-astia"
        case .zv1Velvia: return "fuji-velvia"
        case .zv1ProNegHi: return "fuji-pnhi"
        case .zv1ProNegStd: return "fuji-pnstd"
        case .zv1Provia: return "fuji-provia"
        case .zv1RealaAce: return "fuji-reala"
        case .zv1Eterna: return "fuji-eterna"
        case .zv1BleachBypass: return "fuji-ebb"
        case .zv1Acros: return "fuji-acros"
        case .zv1GRPositive: return "ricoh-gr-pos"
        case .zv1GRNegative: return "ricoh-gr-neg"
        case .zv1SigmaPowderBlue: return "sigma-fp2-powder-blue"
        case .zv1SigmaWarmGold: return "sigma-fp2-warm-gold"
        case .zv1SigmaForestGreen: return "sigma-fp2-forest-green"
        case .zv1SigmaTealOrange: return "sigma-fp2-teal-orange"
        default: return nil
        }
    }
}

struct CustomLUT: Identifiable, Equatable {
    let name: String
    let url: URL

    var id: String { name }
}

// MARK: - FilterEngine (pipeline layer)

enum FilterEngine {

    /// Shared context; Metal-backed when available. Intermediates are not
    /// cached because preview frames are never reused.
    private static let context: CIContext = {
        let options: [CIContextOption: Any] = [.cacheIntermediates: false]
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }()

    /// 预览专用 context：8-bit 工作格式，预览是 8-bit 显示没必要半浮点线性
    /// 全精度（成片仍走上面的全精度 context + P3，不降格）
    private static let previewContext: CIContext = {
        let options: [CIContextOption: Any] = [
            .cacheIntermediates: false,
            .workingFormat: CIFormat.RGBA8
        ]
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }()

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)
    private static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)

    /// Upper bound for a .cube dimension. 64^3 RGBA floats = 4 MB of cube
    /// data; anything larger is rejected instead of risking memory blow-up
    /// from a hostile or corrupt file.
    private static let maxLUTDimension = 64
    private static let maxLUTFileBytes = 32 * 1024 * 1024

    // MARK: Public API

    /// Applies `lut` when non-nil (falling back to the built-in filter if
    /// the LUT cannot be parsed), otherwise the built-in `filter`.
    /// `intensity` in 0...1 blends between the original image and filtered result.
    static func apply(_ filter: PhotoFilter,
                      lut: CustomLUT?,
                      to image: CIImage,
                      intensity: Float = 1.0) -> CIImage {
        let clampedIntensity = min(max(intensity, 0), 1)
        guard clampedIntensity > 0.001 else { return image }

        let baseExtent = image.extent
        let filtered: CIImage
        if let lut = lut, let result = applyLUT(lut, to: image) {
            filtered = result
        } else {
            filtered = applyBuiltIn(filter, to: image)
        }
        let aligned = baseExtent.isInfinite ? filtered : filtered.cropped(to: baseExtent)
        guard clampedIntensity < 0.999 else { return aligned }
        return blend(original: image, filtered: aligned, intensity: CGFloat(clampedIntensity))
    }

    /// Decodes photo data (honouring EXIF orientation), applies the filter,
    /// preserves camera/GPS/EXIF metadata (with orientation reset to upright),
    /// and re-encodes as Display P3 HEIF (fallback sRGB JPEG). With no filter
    /// and no LUT (or intensity == 0) the original data is returned untouched.
    static func filteredPhotoData(_ data: Data,
                                  filter: PhotoFilter,
                                  lut: CustomLUT?,
                                  intensity: Float = 1.0) -> Data? {
        if (filter == .none && lut == nil) || intensity <= 0.001 {
            return data
        }
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]),
              !image.extent.isInfinite, !image.extent.isEmpty else {
            return nil
        }
        let preserved = preservedMetadata(from: image.properties)
        let filtered = apply(filter, lut: lut, to: image, intensity: intensity)
            .cropped(to: image.extent)
            .settingProperties(preserved)

        // 成片不降格：HEIF + Display P3（保广色域），失败回退 sRGB JPEG
        if let p3 = displayP3,
           let heif = context.heifRepresentation(of: filtered, format: .RGBA8,
                                                 colorSpace: p3, options: [:]) {
            return heif
        }
        guard let colorSpace = sRGB else { return nil }
        return context.jpegRepresentation(of: filtered, colorSpace: colorSpace, options: [:])
    }

    /// Renders a camera pixel buffer through the filter, scaled so the
    /// longest side is at most `maxDimension`. Scaling happens before the
    /// filter so per-frame cost stays bounded.
    static func previewImage(from pixelBuffer: CVPixelBuffer,
                             filter: PhotoFilter,
                             lut: CustomLUT?,
                             intensity: Float = 1.0,
                             maxDimension: CGFloat) -> UIImage? {
        guard maxDimension > 0 else { return nil }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = image.extent
        guard !extent.isInfinite, !extent.isEmpty else { return nil }

        let longest = max(extent.width, extent.height)
        var scaled = image
        if longest > maxDimension {
            let scale = maxDimension / longest
            scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let filtered = apply(filter, lut: lut, to: scaled, intensity: intensity)
        let rect = filtered.extent.integral
        // 与成片同一输出色彩空间（Display P3），预览不走样
        guard !rect.isEmpty,
              let cgImage = previewContext.createCGImage(filtered, from: rect,
                                                  format: .RGBA8,
                                                  colorSpace: displayP3 ?? sRGB) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    /// Copies a .cube file into Documents/LUTs/ and validates it parses.
    /// Throws (and removes the copy) for non-.cube or malformed files.
    static func importLUT(from url: URL) throws -> CustomLUT {
        guard url.pathExtension.lowercased() == "cube" else {
            throw lutError("只支持 .cube 格式的 LUT 文件")
        }
        let directory = try lutsDirectory()
        let destination = directory.appendingPathComponent(url.lastPathComponent)

        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }

        let fileManager = FileManager.default
        if url.standardizedFileURL != destination.standardizedFileURL {
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: url, to: destination)
        }

        do {
            _ = try parseCube(at: destination)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
        invalidateCache(forPath: destination.path)
        return CustomLUT(name: destination.deletingPathExtension().lastPathComponent,
                         url: destination)
    }

    /// Deletes an imported .cube LUT file and removes it from the parsed cache.
    static func deleteLUT(_ lut: CustomLUT) throws {
        invalidateCache(forPath: lut.url.path)
        let fm = FileManager.default
        if fm.fileExists(atPath: lut.url.path) {
            try fm.removeItem(at: lut.url)
        }
    }

    /// All .cube files currently in Documents/LUTs/, sorted by name.
    static func availableLUTs() -> [CustomLUT] {
        guard let directory = try? lutsDirectory(),
              let urls = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]) else {
            return []
        }
        return urls
            .filter { $0.pathExtension.lowercased() == "cube" }
            .map { CustomLUT(name: $0.deletingPathExtension().lastPathComponent, url: $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 选中滤镜时后台预烘焙/预解析 cube，避免首帧预览在渲染队列里现烘焙 32^3
    /// （或现解析大 .cube）造成点选后卡顿/延迟出图。
    static func prewarm(filter: PhotoFilter, lut: CustomLUT?) {
        DispatchQueue.global(qos: .userInitiated).async {
            if let lut = lut {
                _ = cachedCube(at: lut.url)
            } else if let lookID = filter.zv1LookID {
                _ = zv1CubeData(lookID: lookID)
            } else if filter == .noir {
                _ = blackGoldCubeData
            }
        }
    }

    /// 启动后空闲时后台预烘焙全部 26 款，之后切换零等待（总耗时零点几秒，
    /// 只占后台队列）。重复调用无害（已缓存的直接命中）。
    static func prewarmAllZV1() {
        DispatchQueue.global(qos: .utility).async {
            for lookID in zv1Looks.keys {
                _ = zv1CubeData(lookID: lookID)
            }
            _ = blackGoldCubeData
        }
    }

    // MARK: Built-in filters

    private static func applyBuiltIn(_ filter: PhotoFilter, to image: CIImage) -> CIImage {
        switch filter {
        case .none:
            return image
        case .film:
            var result = run("CIPhotoEffectChrome", on: image)
            result = colorControls(result, saturation: 0.92, brightness: 0.0, contrast: 1.05)
            return result
        case .mono:
            var result = run("CIPhotoEffectMono", on: image)
            result = colorControls(result, saturation: 1.0, brightness: 0.0, contrast: 1.08)
            return result
        case .vintage:
            var result = run("CIPhotoEffectInstant", on: image)
            result = channelScale(result, red: 1.06, green: 1.0, blue: 0.88)
            result = colorControls(result, saturation: 0.85, brightness: 0.02, contrast: 0.95)
            return result
        case .vivid:
            var result = run("CIVibrance", on: image) { $0.setValue(0.45, forKey: "inputAmount") }
            result = colorControls(result, saturation: 1.35, brightness: 0.0, contrast: 1.10)
            return result
        case .warm:
            var result = channelScale(image, red: 1.10, green: 1.02, blue: 0.88)
            result = colorControls(result, saturation: 1.05, brightness: 0.01, contrast: 1.0)
            return result
        case .cool:
            var result = channelScale(image, red: 0.90, green: 1.0, blue: 1.12)
            result = colorControls(result, saturation: 1.02, brightness: 0.0, contrast: 1.02)
            return result
        case .fade:
            var result = run("CIPhotoEffectFade", on: image)
            result = colorControls(result, saturation: 0.90, brightness: 0.03, contrast: 0.92)
            return result
        case .noir:
            // 黑金 is selective colour, not CIPhotoEffectNoir (that is
            // plain black-and-white): gold hues stay, everything else
            // drops to a contrasty grey. See blackGoldCubeData().
            return run("CIColorCubeWithColorSpace", on: image) { filter in
                filter.setValue(blackGoldCubeDimension, forKey: "inputCubeDimension")
                filter.setValue(blackGoldCubeData, forKey: "inputCubeData")
                if let colorSpace = sRGB {
                    filter.setValue(colorSpace, forKey: "inputColorSpace")
                }
            }
        default:
            // ZV1-Custom 26 款：烘焙 cube 与黑金/导入 LUT 同一
            // CIColorCubeWithColorSpace(sRGB) 通道，预览/成片同源。
            if let lookID = filter.zv1LookID,
               let cube = zv1CubeData(lookID: lookID) {
                return run("CIColorCubeWithColorSpace", on: image) { filter in
                    filter.setValue(zv1CubeDimension, forKey: "inputCubeDimension")
                    filter.setValue(cube, forKey: "inputCubeData")
                    if let colorSpace = sRGB {
                        filter.setValue(colorSpace, forKey: "inputColorSpace")
                    }
                }
            }
            return image
        }
    }

    // MARK: 黑金 (black-gold) selective colour

    private static let blackGoldCubeDimension = 32

    /// 32^3 cube, built once. Each entry: gold hues (roughly 28-55
    /// degrees, feathered out to 12 and 75) keep and slightly boost
    /// their colour; all other hues become contrast-curved luminance.
    /// The blend is also scaled by saturation, so near-grey pixels
    /// stay grey instead of picking up a warm cast.
    private static let blackGoldCubeData: Data = {
        let dimension = blackGoldCubeDimension
        var floats: [Float] = []
        floats.reserveCapacity(dimension * dimension * dimension * 4)
        for blueIndex in 0..<dimension {
            for greenIndex in 0..<dimension {
                for redIndex in 0..<dimension {
                    let r = Double(redIndex) / Double(dimension - 1)
                    let g = Double(greenIndex) / Double(dimension - 1)
                    let b = Double(blueIndex) / Double(dimension - 1)
                    let mapped = blackGoldMap(red: r, green: g, blue: b)
                    floats.append(Float(mapped.0))
                    floats.append(Float(mapped.1))
                    floats.append(Float(mapped.2))
                    floats.append(1)
                }
            }
        }
        return floats.withUnsafeBufferPointer { Data(buffer: $0) }
    }()

    private static func blackGoldMap(red r: Double, green g: Double, blue b: Double)
        -> (Double, Double, Double) {
        let maxChannel = max(r, g, b)
        let minChannel = min(r, g, b)
        let delta = maxChannel - minChannel
        let saturation = maxChannel > 0 ? delta / maxChannel : 0

        var hue = 0.0 // degrees, 0..<360
        if delta > 0 {
            if maxChannel == r {
                hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxChannel == g {
                hue = 60 * ((b - r) / delta + 2)
            } else {
                hue = 60 * ((r - g) / delta + 4)
            }
            if hue < 0 { hue += 360 }
        }

        // Gold window: full keep 28-55 degrees, smooth feather to
        // 12 degrees (deep orange/red) and 75 degrees (yellow-green).
        func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
            let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
            return t * t * (3 - 2 * t)
        }
        let keep = smoothstep(12, 28, hue) * (1 - smoothstep(55, 75, hue))
        let blend = keep * min(saturation * 1.8, 1)

        // Grey base: luminance with an S-curve for the 黑 half.
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let curved = min(max((luminance - 0.5) * 1.18 + 0.48, 0), 1)
        let grey = curved * curved * (3 - 2 * curved) * 0.35 + curved * 0.65

        // Gold half: push saturation a little so kept colour reads
        // as gold against the grey, without clipping highlights.
        let boost = 1.22
        let goldR = min(max(grey + (r - luminance) * boost, 0), 1)
        let goldG = min(max(grey + (g - luminance) * boost, 0), 1)
        let goldB = min(max(grey + (b - luminance) * boost, 0), 1)

        return (grey + (goldR - grey) * blend,
                grey + (goldG - grey) * blend,
                grey + (goldB - grey) * blend)
    }

    /// Runs a single-input CIFilter by name; returns the input unchanged if
    /// the filter is unavailable or produces no output.
    private static func run(_ name: String,
                            on image: CIImage,
                            configure: ((CIFilter) -> Void)? = nil) -> CIImage {
        guard let filter = CIFilter(name: name) else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        configure?(filter)
        return filter.outputImage ?? image
    }

    private static func colorControls(_ image: CIImage,
                                      saturation: Float,
                                      brightness: Float,
                                      contrast: Float) -> CIImage {
        run("CIColorControls", on: image) { filter in
            filter.setValue(saturation, forKey: "inputSaturation")
            filter.setValue(brightness, forKey: "inputBrightness")
            filter.setValue(contrast, forKey: "inputContrast")
        }
    }

    private static func channelScale(_ image: CIImage,
                                     red: CGFloat,
                                     green: CGFloat,
                                     blue: CGFloat) -> CIImage {
        run("CIColorMatrix", on: image) { filter in
            filter.setValue(CIVector(x: red, y: 0, z: 0, w: 0), forKey: "inputRVector")
            filter.setValue(CIVector(x: 0, y: green, z: 0, w: 0), forKey: "inputGVector")
            filter.setValue(CIVector(x: 0, y: 0, z: blue, w: 0), forKey: "inputBVector")
            filter.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
            filter.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBiasVector")
        }
    }


    // MARK: ZV1-Custom 26 款滤镜（matrix + gamma96 烘焙）

    // 参数来源：MaxDYF/ZV1-Custom looks/builtin 三包去重 26 款，
    // 上游 dino2048/ZV-E10-Custom-LUT，MIT 许可（ZV1Looks-MIT.txt）。
    // 只烘焙 matrix（3x3/1024）→ gamma96（96 点 10bit 曲线，x=i/95
    // 线性插值）两组：影调与整体色偏的主体。grid_1620（5x9x9 网格）
    // 与 coef（8 项色度系数）的坐标系/编码上游未公开（grid 为 405 个
    // 三字节打包值、轴序不明），暂忽略——局部色相微调会有缺失，
    // 与 ZV-1 同场景对照时以此为准。输入按 sRGB 显示空间近似
    // （机内是在索尼线性管线后套用），色偏需真机对照校正。

    private struct ZV1Look: Decodable {
        let id: String
        let name: String
        let matrix: [Double]
        let gamma96: [Double]
    }

    private static let zv1CubeDimension = 32
    private static var zv1CubeCache: [String: Data] = [:]

    private static let zv1Looks: [String: ZV1Look] = {
        guard let url = Bundle.main.url(forResource: "ZV1Looks", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let looks = try? JSONDecoder().decode([ZV1Look].self, from: data) else {
            return [:]
        }
        return Dictionary(uniqueKeysWithValues: looks.map { ($0.id, $0) })
    }()

    /// 首次选中时烘焙 32^3 cube 并缓存（26 款全量常驻，约 13MB）。
    private static func zv1CubeData(lookID: String) -> Data? {
        cacheLock.lock()
        let cached = zv1CubeCache[lookID]
        cacheLock.unlock()
        if let cached = cached { return cached }
        guard let look = zv1Looks[lookID],
              look.matrix.count == 9, look.gamma96.count == 96 else { return nil }

        let dimension = zv1CubeDimension
        var floats: [Float] = []
        floats.reserveCapacity(dimension * dimension * dimension * 4)
        for blueIndex in 0..<dimension {
            for greenIndex in 0..<dimension {
                for redIndex in 0..<dimension {
                    let inv = 1.0 / Double(dimension - 1)
                    let r = Double(redIndex) * inv
                    let g = Double(greenIndex) * inv
                    let b = Double(blueIndex) * inv
                    for row in 0..<3 {
                        let mixed = (look.matrix[row * 3] * r
                                     + look.matrix[row * 3 + 1] * g
                                     + look.matrix[row * 3 + 2] * b) / 1024
                        floats.append(Float(zv1Gamma(mixed, curve: look.gamma96)))
                    }
                    floats.append(1)
                }
            }
        }
        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        cacheLock.lock()
        zv1CubeCache[lookID] = data
        // 26 款全量常驻：每 cube 512KB，共约 13MB；上限 6 时来回刷滤镜
        // 回头必然重烘焙，「每个滤镜第一次都慢」反复发生
        while zv1CubeCache.count > 26,
              let victim = zv1CubeCache.keys.first(where: { $0 != lookID }) {
            zv1CubeCache.removeValue(forKey: victim)
        }
        cacheLock.unlock()
        return data
    }

    private static func zv1Gamma(_ value: Double, curve: [Double]) -> Double {
        let clamped = min(max(value, 0), 1)
        let x = clamped * 95
        let index = min(Int(x), 94)
        let fraction = x - Double(index)
        return (curve[index] * (1 - fraction) + curve[index + 1] * fraction) / 1023
    }

    // MARK: Intensity blend & metadata preservation

    /// Uses Core Image's built-in CIDissolveTransition (0 = original, 1 = filtered)
    /// to avoid premultiplied-alpha pitfalls across linear/display color spaces.
    private static func blend(original: CIImage, filtered: CIImage, intensity: CGFloat) -> CIImage {
        guard let dissolve = CIFilter(name: "CIDissolveTransition") else { return filtered }
        dissolve.setValue(original, forKey: kCIInputImageKey)
        dissolve.setValue(filtered, forKey: kCIInputTargetImageKey)
        dissolve.setValue(intensity, forKey: kCIInputTimeKey)
        return dissolve.outputImage ?? filtered
    }

    /// Keeps safe camera/GPS/EXIF metadata while resetting orientation to upright (1),
    /// because `.applyOrientationProperty: true` already rotated the decoded pixels.
    private static func preservedMetadata(from properties: [String: Any]) -> [String: Any] {
        var result = properties
        result[kCGImagePropertyOrientation as String] = 1
        if var tiff = result[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            result[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        return result
    }

    // MARK: LUT (.cube) support

    private struct CubeData {
        let dimension: Int
        let data: Data
        let domainMin: (Float, Float, Float)
        let domainMax: (Float, Float, Float)

        var hasCustomDomain: Bool {
            domainMin.0 != 0 || domainMin.1 != 0 || domainMin.2 != 0
                || domainMax.0 != 1 || domainMax.1 != 1 || domainMax.2 != 1
        }
    }

    private static var cubeCache: [String: CubeData] = [:]
    private static let cacheLock = NSLock()

    private static func applyLUT(_ lut: CustomLUT, to image: CIImage) -> CIImage? {
        guard let cube = cachedCube(at: lut.url),
              let colorSpace = sRGB,
              let filter = CIFilter(name: "CIColorCubeWithColorSpace") else {
            return nil
        }
        var input = image
        if cube.hasCustomDomain {
            let sr = CGFloat(1.0 / max(cube.domainMax.0 - cube.domainMin.0, 1e-6))
            let sg = CGFloat(1.0 / max(cube.domainMax.1 - cube.domainMin.1, 1e-6))
            let sb = CGFloat(1.0 / max(cube.domainMax.2 - cube.domainMin.2, 1e-6))
            let br = -CGFloat(cube.domainMin.0) * sr
            let bg = -CGFloat(cube.domainMin.1) * sg
            let bb = -CGFloat(cube.domainMin.2) * sb
            input = run("CIColorMatrix", on: input) { matrix in
                matrix.setValue(CIVector(x: sr, y: 0, z: 0, w: 0), forKey: "inputRVector")
                matrix.setValue(CIVector(x: 0, y: sg, z: 0, w: 0), forKey: "inputGVector")
                matrix.setValue(CIVector(x: 0, y: 0, z: sb, w: 0), forKey: "inputBVector")
                matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
                matrix.setValue(CIVector(x: br, y: bg, z: bb, w: 0), forKey: "inputBiasVector")
            }
        }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(cube.dimension, forKey: "inputCubeDimension")
        filter.setValue(cube.data, forKey: "inputCubeData")
        filter.setValue(colorSpace, forKey: "inputColorSpace")
        return filter.outputImage
    }

    private static func cachedCube(at url: URL) -> CubeData? {
        // Key includes size + mtime so a re-imported file of the same name
        // is not served stale.
        var key = url.path
        if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) {
            let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            key += "|\(size)|\(modified)"
        }
        cacheLock.lock()
        let cached = cubeCache[key]
        cacheLock.unlock()
        if let cached = cached { return cached }

        guard let parsed = try? parseCube(at: url) else { return nil }
        cacheLock.lock()
        cubeCache[key] = parsed
        // 缓存上限 6 个（每个最大约 4MB），超出淘汰任意旧条目防无界增长
        while cubeCache.count > 6, let victim = cubeCache.keys.first(where: { $0 != key }) {
            cubeCache.removeValue(forKey: victim)
        }
        cacheLock.unlock()
        return parsed
    }

    private static func invalidateCache(forPath path: String) {
        cacheLock.lock()
        cubeCache = cubeCache.filter { !$0.key.hasPrefix(path + "|") }
        cacheLock.unlock()
    }

    /// Parses an Adobe .cube 3D LUT. Rows are R-fastest, which matches the
    /// ordering CIColorCubeWithColorSpace expects. DOMAIN_MIN / DOMAIN_MAX
    /// are parsed and normalized prior to cube lookup.
    private static func parseCube(at url: URL) throws -> CubeData {
        // 先查大小再读入，防误选大文件先吃内存
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size]
            as? NSNumber, size.int64Value > Int64(maxLUTFileBytes) {
            throw lutError("LUT 文件过大")
        }
        let raw = try Data(contentsOf: url)
        guard raw.count <= maxLUTFileBytes else {
            throw lutError("LUT 文件过大")
        }
        let text = String(decoding: raw, as: UTF8.self)

        var dimension = 0
        var domainMin: (Float, Float, Float) = (0, 0, 0)
        var domainMax: (Float, Float, Float) = (1, 1, 1)
        var floats: [Float] = []

        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }

            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = tokens.first else { continue }
            let keyword = first.uppercased()

            if keyword == "LUT_3D_SIZE" {
                guard tokens.count >= 2, let size = Int(tokens[1]),
                      size >= 2, size <= maxLUTDimension else {
                    throw lutError("LUT 尺寸不支持（上限 \(maxLUTDimension)）")
                }
                dimension = size
                floats.reserveCapacity(size * size * size * 4)
                continue
            }
            if keyword == "LUT_1D_SIZE" {
                throw lutError("不支持 1D LUT")
            }
            if keyword == "DOMAIN_MIN", tokens.count >= 4,
               let r = Float(tokens[1]), r.isFinite,
               let g = Float(tokens[2]), g.isFinite,
               let b = Float(tokens[3]), b.isFinite {
                domainMin = (r, g, b)
                continue
            }
            if keyword == "DOMAIN_MAX", tokens.count >= 4,
               let r = Float(tokens[1]), r.isFinite,
               let g = Float(tokens[2]), g.isFinite,
               let b = Float(tokens[3]), b.isFinite {
                domainMax = (r, g, b)
                continue
            }
            // TITLE and any other keyword lines.
            if first.first?.isLetter == true { continue }

            guard tokens.count >= 3,
                  let r = Float(tokens[0]), r.isFinite,
                  let g = Float(tokens[1]), g.isFinite,
                  let b = Float(tokens[2]), b.isFinite else {
                throw lutError("LUT 数据行格式错误")
            }
            // Bail out early on oversized data instead of allocating first.
            guard floats.count + 4 <= maxLUTDimension * maxLUTDimension * maxLUTDimension * 4 else {
                throw lutError("LUT 数据量过大")
            }
            floats.append(min(max(r, 0), 1))
            floats.append(min(max(g, 0), 1))
            floats.append(min(max(b, 0), 1))
            floats.append(1)
        }

        guard dimension >= 2, floats.count == dimension * dimension * dimension * 4 else {
            throw lutError("LUT 数据不完整")
        }
        guard domainMax.0 > domainMin.0,
              domainMax.1 > domainMin.1,
              domainMax.2 > domainMin.2 else {
            throw lutError("LUT DOMAIN 范围无效")
        }
        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        return CubeData(dimension: dimension, data: data,
                        domainMin: domainMin, domainMax: domainMax)
    }

    private static func lutsDirectory() throws -> URL {
        guard let documents = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask).first else {
            throw lutError("找不到 Documents 目录")
        }
        let directory = documents.appendingPathComponent("LUTs", isDirectory: true)
        try FileManager.default.createDirectory(at: directory,
                                                withIntermediateDirectories: true,
                                                attributes: nil)
        return directory
    }

    private static func lutError(_ message: String) -> NSError {
        NSError(domain: "ProCamera.FilterEngine",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }
}
