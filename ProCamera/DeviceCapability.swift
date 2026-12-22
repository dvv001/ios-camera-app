import AVFoundation
import CoreMedia
import Foundation

/// 硬件能力等级 —— 对应 Android 版 DeviceCapability.hardwareLevel 的分层思路：
/// 同一份代码按设备能力自动分级，功能随等级增减，永远保证能出图。
enum CapabilityTier: String {
    case pro = "PRO"            // 支持 ProRAW（iPhone Pro 系列）
    case full = "FULL"          // 多镜头后置
    case standard = "STANDARD"  // 单后置主摄
    case basic = "BASIC"        // 兜底
}

/// 可选视频规格 —— 由 CapabilityProbe 从主摄 formats 实际探测，
/// 界面只显示本机真支持的规格，不出现假入口
/// （iPhone 12 无 ProRes，这里也不设 ProRes 规格）。
enum VideoSpec: String, CaseIterable, Identifiable {
    case uhd60 = "4K60"
    case uhd30 = "4K30"
    case uhd24 = "4K24"
    case dolby4k30 = "杜比4K30"
    case hd240 = "1080p240"
    case hd60 = "1080p60"
    case hd30 = "1080p30"

    var id: String { rawValue }
    var label: String { rawValue }

    var width: Int32 {
        switch self {
        case .uhd60, .uhd30, .uhd24, .dolby4k30:
            return 3840
        case .hd240, .hd60, .hd30:
            return 1920
        }
    }

    var height: Int32 {
        switch self {
        case .uhd60, .uhd30, .uhd24, .dolby4k30:
            return 2160
        case .hd240, .hd60, .hd30:
            return 1080
        }
    }

    var fps: Double {
        switch self {
        case .uhd60, .hd60:
            return 60
        case .uhd30, .dolby4k30, .hd30:
            return 30
        case .uhd24:
            return 24
        case .hd240:
            return 240
        }
    }

    var isDolby: Bool { self == .dolby4k30 }
}

/// 一颗可选的物理镜头（后置）
struct LensOption: Identifiable, Equatable {
    var id: String { device.uniqueID }
    let device: AVCaptureDevice
    let label: String      // "0.5x" / "1x" / "Tele"
    let sortOrder: Double
    // 以下为手动控制范围，probe 时从 device.activeFormat 读取；
    // 带默认值以保持旧的三参数构造方式可用。
    var isoMin: Float = 0
    var isoMax: Float = 0
    var shutterMinSeconds: Double = 0   // 最快快门（秒）
    var shutterMaxSeconds: Double = 0   // 最慢快门（秒）
    var supportsManualFocus: Bool = false
    /// Bayer RAW（DNG）支持与否在 probe 阶段无法确知——它依赖
    /// AVCaptureSession 的输入连接状态（photoOutput.isRawPhotoPixelFormatTypesAvailable
    /// 需在 session 配好输入后才有意义），故此处恒填 false，
    /// 实际以 CameraManager.rawAvailable 为准，不要拿这个字段做入口判断。
    var rawSupported: Bool = false

    static func == (lhs: LensOption, rhs: LensOption) -> Bool {
        lhs.device.uniqueID == rhs.device.uniqueID
    }
}

/// 设备能力画像：把 AVCaptureDevice 的原始信息翻译成结构化数据。
/// 对应 Android 版 hal 层的 DeviceCapability —— 上层只读画像，不直接碰硬件细节。
struct DeviceCapability {
    var tier: CapabilityTier
    var backLenses: [LensOption]
    var hasFrontCamera: Bool
    var proRAWSupported: Bool
    var maxPhotoWidth: Int32
    var maxPhotoHeight: Int32
    /// 主摄实际支持的视频规格（probe 探测，顺序同 VideoSpec.allCases）
    var videoSpecs: [VideoSpec] = []

    var summaryLines: [String] {
        var lines: [String] = []
        lines.append("能力等级：\(tier.rawValue)")
        let names = backLenses.map(\.label).joined(separator: " / ")
        lines.append("后置镜头：\(names.isEmpty ? "无" : names)")
        lines.append("前置镜头：\(hasFrontCamera ? "有" : "无")")
        lines.append("最大照片：\(maxPhotoWidth) × \(maxPhotoHeight)")
        for lens in backLenses {
            lines.append(
                "\(lens.label)：ISO \(Int(lens.isoMin.rounded()))–\(Int(lens.isoMax.rounded()))，"
                + "快门 \(Self.formatShutter(lens.shutterMinSeconds))–\(Self.formatShutter(lens.shutterMaxSeconds))，"
                + "手动对焦\(lens.supportsManualFocus ? "支持" : "不支持")"
            )
        }
        let specNames = videoSpecs.map(\.label).joined(separator: " / ")
        lines.append("视频规格：\(specNames.isEmpty ? "未探测到" : specNames)")
        // Bayer RAW 在画像阶段不预判（见 LensOption.rawSupported 注释），
        // 只说明判定方式，不假装支持或不支持。
        lines.append("Bayer RAW（DNG）：以拍摄时 CameraManager.rawAvailable 探测为准")
        lines.append(proRAWSupported
            ? "ProRAW：支持"
            : "ProRAW：不支持（本机无 ProRAW，不提供假入口）")
        return lines
    }

    /// 快门秒数格式化：>= 1 秒显示 "2.0s"，更短显示 "1/8000s"。
    private static func formatShutter(_ seconds: Double) -> String {
        guard seconds > 0 else { return "—" }
        if seconds >= 1 {
            return String(format: "%.1fs", seconds)
        }
        return "1/\(Int((1.0 / seconds).rounded()))s"
    }
}

/// 传感器探测器 —— 对应 Android 版 hal 层的 SensorProber。
enum CapabilityProbe {
    static func probe(photoOutput: AVCapturePhotoOutput) -> DeviceCapability {
        let backTypes: [AVCaptureDevice.DeviceType] = [
            .builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera
        ]
        let backDevices = AVCaptureDevice.DiscoverySession(
            deviceTypes: backTypes, mediaType: .video, position: .back
        ).devices

        var lenses: [LensOption] = []
        for device in backDevices {
            switch device.deviceType {
            case .builtInUltraWideCamera:
                lenses.append(makeLens(device: device, label: "0.5x", sortOrder: 0))
            case .builtInWideAngleCamera:
                lenses.append(makeLens(device: device, label: "1x", sortOrder: 1))
            case .builtInTelephotoCamera:
                lenses.append(makeLens(device: device, label: "Tele", sortOrder: 2))
            default:
                break
            }
        }
        lenses.sort { $0.sortOrder < $1.sortOrder }

        let frontDevices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInTrueDepthCamera, .builtInWideAngleCamera],
            mediaType: .video, position: .front
        ).devices

        // 最大照片尺寸 + 视频规格：都取自主摄（wide）的 formats
        var maxW: Int32 = 0
        var maxH: Int32 = 0
        var videoSpecs: [VideoSpec] = []
        if let wide = backDevices.first(where: { $0.deviceType == .builtInWideAngleCamera }) {
            for format in wide.formats {
                for dims in format.supportedMaxPhotoDimensions {
                    if Int64(dims.width) * Int64(dims.height) > Int64(maxW) * Int64(maxH) {
                        maxW = dims.width
                        maxH = dims.height
                    }
                }
            }
            videoSpecs = probeVideoSpecs(device: wide)
        }

        let proRAW = photoOutput.isAppleProRAWSupported

        let tier: CapabilityTier
        if proRAW {
            tier = .pro
        } else if lenses.count >= 2 {
            tier = .full
        } else if lenses.count == 1 {
            tier = .standard
        } else {
            tier = .basic
        }

        return DeviceCapability(
            tier: tier,
            backLenses: lenses,
            hasFrontCamera: !frontDevices.isEmpty,
            proRAWSupported: proRAW,
            maxPhotoWidth: maxW,
            maxPhotoHeight: maxH,
            videoSpecs: videoSpecs
        )
    }

    /// 从 device.activeFormat 读手动控制范围，组装一颗镜头画像。
    private static func makeLens(device: AVCaptureDevice, label: String, sortOrder: Double) -> LensOption {
        let format = device.activeFormat
        return LensOption(
            device: device,
            label: label,
            sortOrder: sortOrder,
            isoMin: format.minISO,
            isoMax: format.maxISO,
            shutterMinSeconds: CMTimeGetSeconds(format.minExposureDuration),
            shutterMaxSeconds: CMTimeGetSeconds(format.maxExposureDuration),
            // 超广角是定焦（无对焦马达），即使系统报告支持 .locked 也不给手动对焦入口
            supportsManualFocus: device.isFocusModeSupported(.locked)
                && device.deviceType != .builtInUltraWideCamera,
            // probe 阶段无法确知，恒 false；以 CameraManager.rawAvailable 为准
            rawSupported: false
        )
    }

    /// 遍历主摄 formats，按「分辨率 + 最高帧率（+ 杜比需 HLG 色彩空间）」匹配规格。
    /// 帧率阈值留 1fps 容差（部分格式报告 59.94 之类的非整值）。
    private static func probeVideoSpecs(device: AVCaptureDevice) -> [VideoSpec] {
        var found: Set<VideoSpec> = []
        for format in device.formats {
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let maxFPS = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
            let isHLG = format.supportedColorSpaces.contains(.HLG_BT2020)

            for spec in VideoSpec.allCases {
                guard dims.width == spec.width, dims.height == spec.height else { continue }
                guard maxFPS >= spec.fps - 1 else { continue }
                if spec.isDolby && !isHLG { continue }
                found.insert(spec)
            }
        }
        // 按枚举声明顺序输出，保证界面排序稳定（4K 在前、慢动作居中）
        return VideoSpec.allCases.filter { found.contains($0) }
    }
}
