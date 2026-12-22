import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Photos
import UIKit

/// 拍摄模式
enum CaptureMode {
    case photo
    case video
}

/// 闪光灯选项（对应 AVCapturePhotoSettings.FlashMode）
enum FlashOption: String, CaseIterable {
    case off
    case auto
    case on

    var settingsMode: AVCaptureDevice.FlashMode {
        switch self {
        case .off: return .off
        case .auto: return .auto
        case .on: return .on
        }
    }

    var iconName: String {
        switch self {
        case .off: return "bolt.slash"
        case .auto: return "bolt.badge.a"
        case .on: return "bolt.fill"
        }
    }

    var next: FlashOption {
        switch self {
        case .off: return .auto
        case .auto: return .on
        case .on: return .off
        }
    }
}

/// 定时自拍选项
enum SelfTimerOption: Int, CaseIterable, Identifiable {
    case off = 0
    case s3 = 3
    case s10 = 10

    var id: Int { rawValue }
    var label: String { rawValue == 0 ? "关" : "\(rawValue)s" }
    var iconName: String {
        switch self {
        case .off: return "timer"
        case .s3: return "timer"
        case .s10: return "timer"
        }
    }

    var next: SelfTimerOption {
        switch self {
        case .off: return .s3
        case .s3: return .s10
        case .s10: return .off
        }
    }
}

/// 控制模式：全自动 3A，或 Pro 手动（ISO/快门/对焦/白平衡由用户下发）
enum ControlMode: String, CaseIterable, Identifiable {
    case auto
    case pro

    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "自动"
        case .pro: return "Pro"
        }
    }
}

/// 创意拍摄模式：决定 capturePhoto() 的分发（单拍/堆栈/长曝光/间隔/包围）
enum CreativeMode: String, CaseIterable, Identifiable {
    case normal
    case night
    case longExposure
    case timelapse
    case bracket

    var id: String { rawValue }
    var label: String {
        switch self {
        case .normal: return "普通"
        case .night: return "夜景堆栈"
        case .longExposure: return "长曝光"
        case .timelapse: return "间隔拍摄"
        case .bracket: return "曝光包围"
        }
    }
}

/// 照片格式：HEIF 单张 / 纯 RAW（DNG）/ RAW+HEIF 配对
enum PhotoFormatOption: String, CaseIterable, Identifiable {
    case heif
    case raw
    case rawPlusHEIF

    var id: String { rawValue }
    var label: String {
        switch self {
        case .heif: return "HEIF"
        case .raw: return "RAW"
        case .rawPlusHEIF: return "RAW+HEIF"
        }
    }
}

/// 视频防抖选项（对应 AVCaptureVideoStabilizationMode）
enum StabilizationOption: String, CaseIterable, Identifiable {
    case off
    case auto
    case cinematic

    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return "关"
        case .auto: return "自动"
        case .cinematic: return "电影级"
        }
    }

    var avMode: AVCaptureVideoStabilizationMode {
        switch self {
        case .off: return .off
        case .auto: return .auto
        case .cinematic: return .cinematic
        }
    }
}

/// 相机会话与拍摄 —— 对应 Android 版 capture 层（SessionController）+ domain 层用例的合并实现：
/// 负责会话配置、镜头切换、3A（自动/Pro 手动/锁定）、拍照分发（单拍/RAW/LivePhoto/
/// 夜景与长曝光堆栈/曝光包围/间隔拍摄）、录像规格与防抖、预览分析（直方图/斑马纹/峰值/
/// 滤镜预览）的编排。
/// 所有会话操作都在 sessionQueue 上串行执行，UI 状态通过 @Published 回主线程发布；
/// videoDataOutput 回调走独立队列，分析/滤镜预览再转 analysisQueue 且丢帧防堆积，
/// 回调里不做重活。拍照回调统一转回 sessionQueue 用 uniqueID 状态机配对收图。
final class CameraManager: NSObject, ObservableObject {
    let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let videoDataOutput = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "com.example.procamera.session")
    private let videoDataQueue = DispatchQueue(label: "com.example.procamera.videodata", qos: .userInteractive)
    private let analysisQueue = DispatchQueue(label: "com.example.procamera.analysis", qos: .userInitiated)
    /// 滤镜预览独立队列：与直方图/zebra/peaking 分析分开，互不排队阻塞
    private let previewQueue = DispatchQueue(label: "com.example.procamera.preview", qos: .userInteractive)

    private var configured = false
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private let stateLock = NSLock()
    private var _currentDevice: AVCaptureDevice?
    /// Thread-safe accessor for currentDevice (written on sessionQueue, read on main/videoDataQueue).
    private var currentDevice: AVCaptureDevice? {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _currentDevice
        }
        set {
            stateLock.lock()
            _currentDevice = newValue
            stateLock.unlock()
        }
    }
    /// attach 时的默认 format，切回照片模式时恢复（录像规格会改 activeFormat）
    private var defaultFormat: AVCaptureDevice.Format?
    /// videoDataOutput 是否成功加入会话（失败则分析/滤镜预览降级）
    private var analysisAvailable = false
    private var lastInterruptionReason: String?
    /// capability 的同步副本：@Published 版本经主线程异步发布，sessionQueue 上
    /// attach/switchCamera 需要立即读到，不能等主线程那一跳
    private var probedCapability: DeviceCapability?
    /// sessionQueue 同步镜像：@Published 经主线程异步发布，sessionQueue 立刻读
    /// 会拿到上一颗镜头的值（手动对焦/RAW/Live 可用性 stale-read）
    private var sessionManualFocusSupported = false
    private var sessionRawAvailable = false
    private var sessionLivePhotoAvailable = false
    private var sessionIsFront = false
    /// 生命周期代际：stop() 递增，权限等异步回调凭代际识别已过期请求
    private var lifecycleGeneration = 0
    private var lutImportSequence = 0

    // MARK: - UserDefaults keys

    private enum PrefKey {
        static let showGrid = "procamera.showGrid"
        static let showHistogram = "procamera.showHistogram"
        static let showZebra = "procamera.showZebra"
        static let showPeaking = "procamera.showPeaking"
        static let showLevel = "procamera.showLevel"
        static let selfTimer = "procamera.selfTimer"
        static let flash = "procamera.flash"
        static let photoFormat = "procamera.photoFormat"
        static let videoSpec = "procamera.videoSpec"
        static let stabilization = "procamera.stabilization"
        static let filter = "procamera.filter"
        static let filterIntensity = "procamera.filterIntensity"
    }

    // MARK: - 已发布状态（原有）

    @Published private(set) var capability: DeviceCapability?
    @Published private(set) var mode: CaptureMode = .photo
    @Published var flash: FlashOption = .off {
        didSet { UserDefaults.standard.set(flash.rawValue, forKey: PrefKey.flash) }
    }
    @Published var showGrid = false {
        didSet { UserDefaults.standard.set(showGrid, forKey: PrefKey.showGrid) }
    }
    @Published var showLevel = false {
        didSet { UserDefaults.standard.set(showLevel, forKey: PrefKey.showLevel) }
    }
    @Published var selfTimer: SelfTimerOption = .off {
        didSet { UserDefaults.standard.set(selfTimer.rawValue, forKey: PrefKey.selfTimer) }
    }
    @Published private(set) var countdownRemaining = 0
    @Published private(set) var isFront = false
    @Published private(set) var currentLensID: String = ""
    @Published private(set) var hasFlash = false
    @Published private(set) var zoomFactor: CGFloat = 1
    @Published private(set) var exposureBias: Float = 0
    @Published private(set) var biasRange: ClosedRange<Float> = -2...2
    @Published private(set) var isRecording = false
    @Published private(set) var recordingDuration: TimeInterval = 0
    @Published private(set) var isExportingVideo = false
    @Published private(set) var shutterFlashToken = 0
    /// 当前取景方向（界面方向驱动，录像/堆栈中锁定不切换）
    @Published private(set) var captureOrientation: AVCaptureVideoOrientation = .portrait
    @Published var lastThumbnail: UIImage?
    @Published private(set) var recentItems: [CapturedItem] = []
    @Published var notice: String?

    // MARK: - 已发布状态（Pro/创意/格式）

    @Published private(set) var controlMode: ControlMode = .auto
    @Published private(set) var creativeMode: CreativeMode = .normal
    @Published private(set) var photoFormat: PhotoFormatOption = .heif {
        didSet { UserDefaults.standard.set(photoFormat.rawValue, forKey: PrefKey.photoFormat) }
    }
    @Published private(set) var rawAvailable = false
    @Published private(set) var livePhotoEnabled = false
    @Published private(set) var livePhotoAvailable = false

    // MARK: - 已发布状态（手动 3A 与测光表）

    @Published private(set) var manualISO: Float = 100
    @Published private(set) var isoRange: ClosedRange<Float> = 50...3200
    @Published private(set) var shutterSeconds: Double = 1.0 / 60.0
    @Published private(set) var shutterRange: ClosedRange<Double> = (1.0 / 8000.0)...1.0
    @Published private(set) var focusPosition: Float = 0.5
    @Published private(set) var manualFocusSupported = false
    @Published private(set) var wbTemperature: Float = 5500
    @Published private(set) var wbTint: Float = 0
    @Published private(set) var aeLocked = false
    @Published private(set) var afLocked = false
    @Published private(set) var awbLocked = false
    /// 测光表：当前曝光与目标曝光的偏差（EV），节流发布
    @Published private(set) var meterOffset: Float = 0
    @Published private(set) var currentISO: Float = 0
    @Published private(set) var currentShutter: Double = 0

    var is180Shutter: Bool {
        let target = 1.0 / (2.0 * videoSpec.fps)
        guard target > 0 else { return false }
        return abs(shutterSeconds - target) / target < 0.08
    }

    // MARK: - 已发布状态（滤镜与预览分析）

    @Published private(set) var filter: PhotoFilter = .none {
        didSet { UserDefaults.standard.set(filter.rawValue, forKey: PrefKey.filter) }
    }
    @Published private(set) var filterIntensity: Float = 1.0 {
        didSet { UserDefaults.standard.set(filterIntensity, forKey: PrefKey.filterIntensity) }
    }
    @Published private(set) var customLUT: CustomLUT?
    @Published private(set) var availableLUTs: [CustomLUT] = []
    @Published private(set) var filteredPreview: UIImage?
    @Published var showHistogram = false {
        didSet { UserDefaults.standard.set(showHistogram, forKey: PrefKey.showHistogram) }
    }
    @Published var showZebra = false {
        didSet { UserDefaults.standard.set(showZebra, forKey: PrefKey.showZebra) }
    }
    @Published var showPeaking = false {
        didSet { UserDefaults.standard.set(showPeaking, forKey: PrefKey.showPeaking) }
    }
    @Published private(set) var histogram: [Float] = []
    @Published private(set) var shadowClipRatio: Float = 0
    @Published private(set) var highlightClipRatio: Float = 0
    @Published private(set) var zebraImage: UIImage?
    @Published private(set) var peakingImage: UIImage?

    // MARK: - 已发布状态（视频规格与防抖）

    @Published private(set) var videoSpec: VideoSpec = .hd30 {
        didSet { UserDefaults.standard.set(videoSpec.rawValue, forKey: PrefKey.videoSpec) }
    }
    @Published private(set) var availableVideoSpecs: [VideoSpec] = [.hd30]
    @Published private(set) var stabilization: StabilizationOption = .auto {
        didSet { UserDefaults.standard.set(stabilization.rawValue, forKey: PrefKey.stabilization) }
    }

    // MARK: - 已发布状态（堆栈/间隔/诊断）

    @Published private(set) var isStacking = false
    @Published private(set) var stackProgress: String?
    @Published private(set) var isTimelapse = false
    @Published private(set) var timelapseCount = 0
    @Published var timelapseInterval: Double = 2.0 {
        didSet {
            // 间隔拍摄进行中改间隔：立即按新间隔重排 Timer
            guard isTimelapse else { return }
            if Thread.isMainThread {
                restartTimelapseTimer()
            } else {
                DispatchQueue.main.async { [weak self] in self?.restartTimelapseTimer() }
            }
        }
    }
    @Published private(set) var diagnosticsLines: [String] = []
    @Published private(set) var lastError: String?

    // MARK: - 内部状态（sessionQueue 串行访问，除注明外）

    /// 一次 capturePhoto 时的配置快照，避免拍摄途中 UI 改动串扰收图处理
    private struct CaptureConfig {
        var controlMode: ControlMode
        var photoFormat: PhotoFormatOption
        var flash: FlashOption
        var livePhotoEnabled: Bool
        var filter: PhotoFilter
        var lut: CustomLUT?
        var filterIntensity: Float
    }

    private struct PendingCapture {
        enum Kind {
            case single          // 普通 HEIF 单张
            case rawPair         // RAW（expectedParts 1=纯 RAW，2=RAW+HEIF）
            case livePhoto       // processed 图 + LivePhoto 影片配对
            case bracket         // 一次 bracket 请求收 expectedParts 张
            case stackFrame      // 夜景/长曝光逐张连拍的一帧
            case timelapseFrame  // 间隔拍摄的一帧
        }
        var kind: Kind
        var filter: PhotoFilter
        var lut: CustomLUT?
        var filterIntensity: Float = 1.0
        var rawData: Data?
        var processedData: Data?
        var liveMovieURL: URL?
        var collected: [Data] = []
        var collectedBiases: [Float] = []
        var bracketBiases: [Float] = []
        var expectedParts = 1
        var receivedParts = 0
        /// LivePhoto 影片先失败、静态图还没到：留着条目等图到齐后按静态图保存，
        /// 不能直接删条目（否则随后到达的静态图会被当迟到回调丢掉）
        var liveMovieFailed = false
        var generation = 0
    }

    /// 在途拍照请求，按 settings.uniqueID 分组（防 RAW/HEIF/LivePhoto/包围串图）
    private var pending: [Int64: PendingCapture] = [:]

    // 堆栈（夜景/长曝光）状态机
    private var stackConfig: CaptureConfig?
    private var stackFrames: [Data] = []
    private var stackExpected = 0
    private var stackReceived = 0
    private var stackLabel = ""
    private var stackDelay: TimeInterval = 0.05

    // 间隔拍摄状态（frames 只在 sessionQueue 动，timer 只在主线程动）
    private var timelapseTimer: Timer?
    private var timelapseFrames: [Data] = []
    private var timelapseConfig: CaptureConfig?
    private let timelapseMaxFrames = 600

    // 录像时长计时器与倒计时（只在主线程动）
    private var recordingTimer: Timer?
    private var recordingStartedAt: Date?
    private var countdownTimer: Timer?
    private var pendingCountdownConfig: CaptureConfig?

    // 录像开始时的滤镜快照（stateLock 保护，供委托回调跨线程安全读取）
    private var _recordingFilter: PhotoFilter = .none
    private var _recordingLUT: CustomLUT?
    private var _recordingIntensity: Float = 1.0
    /// 录像启停过渡中（stateLock 保护）：didStartRecordingTo 到达前 isRecording
    /// 仍为 false，没有这个标志连点快门会重复 startRecording 抛异常
    private var _recordingTransition = false
    private var recordingTransition: Bool {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _recordingTransition
        }
        set {
            stateLock.lock()
            _recordingTransition = newValue
            stateLock.unlock()
        }
    }
    /// 最近一次成功下发的视频规格（下发失败时回滚发布值，界面不说谎）
    private var appliedVideoSpec: VideoSpec = .hd30
    /// 间隔拍摄代际（stateLock 保护）：迟到帧凭代际识别，不串入新一轮
    private var _timelapseGeneration = 0
    private var timelapseGeneration: Int {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _timelapseGeneration
        }
        set {
            stateLock.lock()
            _timelapseGeneration = newValue
            stateLock.unlock()
        }
    }

    // videoDataOutput 节流（lastPreviewTime 等跨线程字段均受 analysisLock 保护）
    private var lastMeterTime: TimeInterval = 0
    private var lastAnalysisTime: TimeInterval = 0
    private var lastPreviewTime: TimeInterval = 0
    private var analysisWasActive = false
    private var previewWasActive = false
    private let analysisLock = NSLock()
    private var analysisInFlight = false
    private var previewInFlight = false

    override init() {
        super.init()
        loadPreferences()
        availableLUTs = FilterEngine.availableLUTs()
        FilterEngine.prewarmAllZV1()
        // 冷启动缩略图种子：上次拍的缩略图持久化在 Documents，不再空白方框
        if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
           let data = try? Data(contentsOf: docs.appendingPathComponent("last-thumbnail.jpg")),
           let image = UIImage(data: data) {
            lastThumbnail = image
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sessionRuntimeError(_:)),
                           name: AVCaptureSession.runtimeErrorNotification, object: session)
        center.addObserver(self, selector: #selector(sessionWasInterrupted(_:)),
                           name: AVCaptureSession.wasInterruptedNotification, object: session)
        center.addObserver(self, selector: #selector(sessionInterruptionEnded(_:)),
                           name: AVCaptureSession.interruptionEndedNotification, object: session)
    }

    private func loadPreferences() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: PrefKey.showGrid) != nil {
            showGrid = defaults.bool(forKey: PrefKey.showGrid)
        }
        if defaults.object(forKey: PrefKey.showHistogram) != nil {
            showHistogram = defaults.bool(forKey: PrefKey.showHistogram)
        }
        if defaults.object(forKey: PrefKey.showZebra) != nil {
            showZebra = defaults.bool(forKey: PrefKey.showZebra)
        }
        if defaults.object(forKey: PrefKey.showPeaking) != nil {
            showPeaking = defaults.bool(forKey: PrefKey.showPeaking)
        }
        if defaults.object(forKey: PrefKey.showLevel) != nil {
            showLevel = defaults.bool(forKey: PrefKey.showLevel)
        }
        if let raw = defaults.object(forKey: PrefKey.selfTimer) as? Int,
           let option = SelfTimerOption(rawValue: raw) {
            selfTimer = option
        }
        if let raw = defaults.string(forKey: PrefKey.flash),
           let option = FlashOption(rawValue: raw) {
            flash = option
        }
        if let raw = defaults.string(forKey: PrefKey.photoFormat),
           let option = PhotoFormatOption(rawValue: raw) {
            photoFormat = option
        }
        if let raw = defaults.string(forKey: PrefKey.videoSpec),
           let option = VideoSpec(rawValue: raw) {
            videoSpec = option
            appliedVideoSpec = option
        }
        if let raw = defaults.string(forKey: PrefKey.stabilization),
           let option = StabilizationOption(rawValue: raw) {
            stabilization = option
        }
        if let raw = defaults.string(forKey: PrefKey.filter),
           let option = PhotoFilter(rawValue: raw) {
            filter = option
        }
        if defaults.object(forKey: PrefKey.filterIntensity) != nil {
            let stored = defaults.float(forKey: PrefKey.filterIntensity)
            filterIntensity = min(max(stored, 0), 1)
        }
    }

    deinit {
        timelapseTimer?.invalidate()
        recordingTimer?.invalidate()
        countdownTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - 生命周期

    func start() {
        lifecycleGeneration += 1
        let generation = lifecycleGeneration
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            sessionQueue.async { [weak self] in
                self?.configureIfNeeded()
                self?.session.startRunning()
            }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                // 权限弹窗期间已离开页面（stop 递增代际）：不复活会话
                guard let self = self, self.lifecycleGeneration == generation else { return }
                if granted {
                    self.sessionQueue.async {
                        self.configureIfNeeded()
                        self.session.startRunning()
                    }
                } else {
                    self.fail("相机权限未开启，请到系统设置里允许 ProCamera 使用相机。")
                }
            }
        default:
            fail("相机权限未开启，请到系统设置里允许 ProCamera 使用相机。")
        }
    }

    func stop() {
        lifecycleGeneration += 1
        cancelCountdown()
        stopRecordingTimer()
        // 离开页面：间隔拍摄先收尾保存，堆栈直接放弃并复位防重入标志
        if isTimelapse { finishTimelapse() }
        if isRecording || recordingTransition {
            sessionQueue.async { [weak self] in self?.movieOutput.stopRecording() }
        }
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            // 只放弃还在拍摄中的堆栈/包围；已进入融合/合成阶段的（stackConfig 已清、
            // 无在途 bracket）保留 isStacking，等融合完成自己复位，
            // 否则融合的复位会误清掉返回页面后新开始的堆栈标志
            let captureInFlight = self.stackConfig != nil
                || self.pending.values.contains { $0.kind == .bracket }
            if self.isStacking && captureInFlight {
                self.pending = self.pending.filter { $0.value.kind != .stackFrame && $0.value.kind != .bracket }
                self.stackConfig = nil
                self.publish {
                    self.isStacking = false
                    self.stackProgress = nil
                }
            }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    // MARK: - 会话配置（对应 Android 版：探测 → 选策略 → 组装）

    private func configureIfNeeded() {
        guard !configured else { return }
        // configured 在末尾按 currentDevice 是否就绪才置 true：
        // 首次 attach 失败（无可用镜头）时下次 start() 还能重试，不会永久卡死

        let cap = CapabilityProbe.probe(photoOutput: photoOutput)
        probedCapability = cap
        let specs = cap.videoSpecs.isEmpty ? [VideoSpec.hd30] : cap.videoSpecs
        publish {
            self.capability = cap
            self.availableVideoSpecs = specs
            if !specs.contains(self.videoSpec), let first = specs.first {
                self.videoSpec = first
            }
            self.appliedVideoSpec = self.videoSpec
        }

        session.beginConfiguration()
        session.sessionPreset = .photo
        // 手动管色彩空间（照片 P3 / SDR 视频 sRGB / 杜比 HLG），关自动广色域覆盖
        session.automaticallyConfiguresCaptureDeviceForWideColor = false

        // 默认用后置主摄；没有主摄就用第一颗后置；再没有就用系统默认设备
        let initial = cap.backLenses.first(where: { $0.label == "1x" })?.device
            ?? cap.backLenses.first?.device
            ?? AVCaptureDevice.default(for: .video)
        if let device = initial {
            attach(device: device)
        }

        if session.outputs.contains(where: { $0 === photoOutput }) {
            // 重试路径：上次已加入，不重复 add（重复 add 会抛异常）
        } else if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            // 上限设 .quality，各 settings 再按需降到 .speed（Pro/RAW/堆栈防 Fusion 忽略手动参数）
            photoOutput.maxPhotoQualityPrioritization = .quality
            // maxPhotoDimensions 必须取自当前 activeFormat 的 supportedMaxPhotoDimensions，
            // 在 postAttach -> refreshCaptureCapabilities 里按当前镜头设置，
            // 不能用主摄的最大值套所有镜头（超广角/前置不支持时会出问题）
        } else {
            fail("照片输出无法加入会话，拍照功能不可用。")
        }

        // 预览帧输出：直方图/斑马纹/峰值/滤镜预览/测光表的数据源
        videoDataOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        videoDataOutput.alwaysDiscardsLateVideoFrames = true
        // 分析/滤镜预览只需预览尺寸帧，避免 4K60/240fps 时多一路全幅 BGRA 流
        // 手动设 deliversPreviewSizedOutputBuffers 前必须先关自动配置（Apple 文档）
        videoDataOutput.automaticallyConfiguresOutputBufferDimensions = false
        videoDataOutput.deliversPreviewSizedOutputBuffers = true
        videoDataOutput.setSampleBufferDelegate(self, queue: videoDataQueue)
        if session.outputs.contains(where: { $0 === videoDataOutput }) {
            analysisAvailable = true
        } else if session.canAddOutput(videoDataOutput) {
            session.addOutput(videoDataOutput)
            analysisAvailable = true
        } else {
            analysisAvailable = false
            fail("预览分析输出无法加入会话，直方图/斑马纹/峰值与滤镜预览已降级关闭。")
        }
        session.commitConfiguration()
        configured = currentDevice != nil
        postAttach()
    }

    /// 把当前输入换成指定设备（必须在 begin/commit 之间调用）。
    /// 新输入加不进去时把旧输入加回去回滚，不能让会话裸奔（无输入时
    /// currentDevice 还是旧值，拍照 guard 会误判就绪）。
    private func attach(device: AVCaptureDevice) {
        guard let input = try? AVCaptureDeviceInput(device: device) else {
            fail("镜头 \(device.localizedName) 无法加入会话。")
            return
        }
        let old = videoInput
        if let old = old {
            session.removeInput(old)
        }
        guard session.canAddInput(input) else {
            if let old = old, session.canAddInput(old) {
                session.addInput(old)
            } else {
                videoInput = nil
                currentDevice = nil
            }
            fail("镜头 \(device.localizedName) 无法加入会话。")
            return
        }
        session.addInput(input)
        videoInput = input
        currentDevice = device
        defaultFormat = device.activeFormat

        // 手动范围以 activeFormat 运行时值为准（LensOption 的静态值作兜底）
        let lens = probedCapability?.backLenses.first(where: { $0.device.uniqueID == device.uniqueID })
        let format = device.activeFormat
        var isoLo = format.minISO
        var isoHi = format.maxISO
        if !(isoLo > 0 && isoHi > isoLo), let lens = lens, lens.isoMax > lens.isoMin {
            isoLo = lens.isoMin
            isoHi = lens.isoMax
        }
        var shutterLo = CMTimeGetSeconds(format.minExposureDuration)
        var shutterHi = CMTimeGetSeconds(format.maxExposureDuration)
        if !(shutterLo > 0 && shutterHi > shutterLo), let lens = lens,
           lens.shutterMaxSeconds > lens.shutterMinSeconds, lens.shutterMinSeconds > 0 {
            shutterLo = lens.shutterMinSeconds
            shutterHi = lens.shutterMaxSeconds
        }
        if isoLo <= 0 { isoLo = 50 }
        if isoHi <= isoLo { isoHi = 3200 }
        if shutterLo <= 0 { shutterLo = 1.0 / 8000.0 }
        if shutterHi <= shutterLo { shutterHi = 1.0 }
        let isoRange = isoLo...isoHi
        let shutterRange = shutterLo...shutterHi
        let manualFocus = device.isLockingFocusWithCustomLensPositionSupported
            && (lens?.supportsManualFocus ?? true)
        sessionManualFocusSupported = manualFocus
        sessionIsFront = device.position == .front
        // 硬件归一化：界面发布 zoom=1/bias=0，硬件也必须真的归位，
        // 否则切回曾用过的镜头实际变焦/补偿与界面不一致
        if (try? device.lockForConfiguration()) != nil {
            device.videoZoomFactor = max(device.minAvailableVideoZoomFactor, 1)
            device.setExposureTargetBias(0, completionHandler: nil)
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5)
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = CGPoint(x: 0.5, y: 0.5)
            }
            device.unlockForConfiguration()
        }

        publish {
            self.currentLensID = device.uniqueID
            self.hasFlash = device.hasFlash
            self.isFront = device.position == .front
            self.zoomFactor = 1
            self.biasRange = device.minExposureTargetBias...device.maxExposureTargetBias
            self.exposureBias = 0
            self.isoRange = isoRange
            self.shutterRange = shutterRange
            self.manualISO = min(max(self.manualISO, isoRange.lowerBound), isoRange.upperBound)
            self.shutterSeconds = min(max(self.shutterSeconds, shutterRange.lowerBound), shutterRange.upperBound)
            self.manualFocusSupported = manualFocus
            self.aeLocked = false
            self.afLocked = false
            self.awbLocked = false
            self.currentISO = device.iso
            self.currentShutter = CMTimeGetSeconds(device.exposureDuration)
        }
    }

    /// attach + commit 之后（sessionQueue）：刷新 RAW/LivePhoto 可用性、连接方向，
    /// 并按当前模式重新应用 Pro 手动参数 / 视频规格（切镜头后硬件状态已重置）。
    private func postAttach() {
        refreshCaptureCapabilities()
        applyConnectionOrientation()
        if mode == .video {
            applyVideoSpec(videoSpec)
            applyStabilization()
        }
        if controlMode == .pro {
            applyManualExposure(iso: manualISO, shutter: shutterSeconds)
            if sessionManualFocusSupported { applyManualFocus(position: focusPosition) }
            applyWhiteBalance(temperature: wbTemperature, tint: wbTint, quiet: true)
        } else if let device = currentDevice,
                  (try? device.lockForConfiguration()) != nil {
            // Auto 归一化：同一物理设备复用时旧手动/锁定/变焦/bias 不能残留
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            device.setExposureTargetBias(0, completionHandler: nil)
            device.videoZoomFactor = max(device.minAvailableVideoZoomFactor, 1)
            device.unlockForConfiguration()
        }
        refreshDiagnostics()
    }

    /// 必须在配置事务之外调用（内部自己 begin/commit）：
    /// isLivePhotoCaptureEnabled / maxPhotoDimensions 改动会让管线重配，
    /// 按 Apple 文档应在 begin/commit 之间设置。
    private func refreshCaptureCapabilities() {
        let raw = !photoOutput.availableRawPhotoPixelFormatTypes.isEmpty
        let live = photoOutput.isLivePhotoCaptureSupported
        sessionRawAvailable = raw
        sessionLivePhotoAvailable = live
        // ProRAW 支持与否只有在 photoOutput 已连入会话、接上视频源后查询才有效；
        // CapabilityProbe 阶段查到的恒为 false，这里纠正画像与等级
        let proRAW = photoOutput.isAppleProRAWSupported
        var updatedCapability: DeviceCapability?
        if var cap = probedCapability, cap.proRAWSupported != proRAW {
            cap.proRAWSupported = proRAW
            if proRAW { cap.tier = .pro }
            probedCapability = cap
            updatedCapability = cap
        }

        session.beginConfiguration()
        if live {
            photoOutput.isLivePhotoCaptureEnabled = livePhotoEnabled
            // LivePhoto 影片带声音，需要音频输入连入会话（Apple 文档要求）；
            // 麦克风未授权时不硬加，影片无声但静态图照常
            if livePhotoEnabled,
               AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                ensureAudioInput()
            }
        }
        // maxPhotoDimensions 必须取自当前 activeFormat 的 supportedMaxPhotoDimensions
        if let device = currentDevice,
           let largest = device.activeFormat.supportedMaxPhotoDimensions.max(by: {
               Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
           }) {
            photoOutput.maxPhotoDimensions = largest
        }
        session.commitConfiguration()

        publish {
            self.rawAvailable = raw
            self.livePhotoAvailable = live
            if let updatedCapability = updatedCapability {
                self.capability = updatedCapability
            }
        }
    }

    private func applyConnectionOrientation(orientation: AVCaptureVideoOrientation? = nil) {
        let targetOrientation = orientation ?? captureOrientation
        for output in [photoOutput, movieOutput, videoDataOutput] as [AVCaptureOutput] {
            guard session.outputs.contains(where: { $0 === output }),
                  let connection = output.connection(with: .video) else { continue }
            if connection.isVideoOrientationSupported {
                connection.videoOrientation = targetOrientation
            }
            if output === videoDataOutput {
                // 分析/滤镜覆盖层与预览同向：前置时 data 帧同步镜像
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = currentDevice?.position == .front
                }
            }
            if output === movieOutput, connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = stabilization.avMode
            }
        }
    }

    /// 界面方向变化（ContentView 按宽高比调用）：同步三条输出连接，
    /// 预览层由 ContentView 把 captureOrientation 传给 CameraPreview。
    /// 录像/堆栈/间隔进行中锁定方向，避免成片中途转幅。
    func setInterfaceLandscape(_ landscape: Bool) {
        if isRecording || recordingTransition || isStacking || isTimelapse || isExportingVideo { return }
        let orientation: AVCaptureVideoOrientation
        if landscape {
            // UIDevice 方向与视频方向左右相反（Apple 惯例映射）
            orientation = UIDevice.current.orientation == .landscapeRight
                ? .landscapeLeft : .landscapeRight
        } else {
            orientation = UIDevice.current.orientation == .portraitUpsideDown
                ? .portraitUpsideDown : .portrait
        }
        guard orientation != captureOrientation else { return }
        publish { self.captureOrientation = orientation }
        sessionQueue.async { [weak self] in
            self?.applyConnectionOrientation(orientation: orientation)
        }
    }

    private func clearTransientOverlays() {
        publish {
            self.filteredPreview = nil
            self.zebraImage = nil
            self.peakingImage = nil
        }
    }

    // MARK: - 镜头与前后切换

    func switchCamera() {
        if isRecording || recordingTransition || isExportingVideo {
            warn("录像或导出进行中，暂不能切换镜头。")
            return
        }
        if isStacking {
            warn("堆栈拍摄进行中，暂不能切换镜头。")
            return
        }
        if isTimelapse {
            warn("间隔拍摄进行中，暂不能切换镜头。")
            return
        }
        cancelCountdown()
        CameraHaptics.selection()
        clearTransientOverlays()
        sessionQueue.async { [weak self] in
            guard let self = self, let cap = self.probedCapability else { return }
            self.session.beginConfiguration()
            if self.sessionIsFront {
                let back = cap.backLenses.first(where: { $0.label == "1x" })?.device
                    ?? cap.backLenses.first?.device
                if let back = back { self.attach(device: back) }
            } else {
                let discovery = AVCaptureDevice.DiscoverySession(
                    deviceTypes: [.builtInTrueDepthCamera, .builtInWideAngleCamera],
                    mediaType: .video, position: .front
                )
                if let front = discovery.devices.first {
                    self.attach(device: front)
                } else {
                    self.fail("未找到前置镜头。")
                }
            }
            self.session.commitConfiguration()
            self.postAttach()
        }
    }

    func selectLens(_ lens: LensOption) {
        if isRecording || recordingTransition || isExportingVideo {
            warn("录像或导出进行中，暂不能切换镜头。")
            return
        }
        if isStacking {
            warn("堆栈拍摄进行中，暂不能切换镜头。")
            return
        }
        if isTimelapse {
            warn("间隔拍摄进行中，暂不能切换镜头。")
            return
        }
        guard currentLensID != lens.id else { return }
        cancelCountdown()
        CameraHaptics.selection()
        clearTransientOverlays()
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.session.beginConfiguration()
            self.attach(device: lens.device)
            self.session.commitConfiguration()
            self.postAttach()
        }
    }

    // MARK: - 模式切换（拍照 preset 与录像 inputPriority 不同，切换时重配会话）

    func setMode(_ newMode: CaptureMode) {
        guard newMode != mode else { return }
        if isStacking || isExportingVideo {
            fail("拍摄或导出进行中，暂不能切换模式。")
            return
        }
        if isRecording || recordingTransition {
            warn("录像进行中，暂不能切换模式。")
            return
        }
        cancelCountdown()
        CameraHaptics.selection()
        if isTimelapse { finishTimelapse() }
        publish { self.mode = newMode }
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.session.beginConfiguration()
            if newMode == .video {
                // inputPriority：activeFormat 由 setVideoSpec 选定的 format 决定，不被 preset 覆盖
                self.session.sessionPreset = .inputPriority
                if !self.session.outputs.contains(where: { $0 === self.movieOutput }) {
                    if self.session.canAddOutput(self.movieOutput) {
                        self.session.addOutput(self.movieOutput)
                    } else {
                        self.fail("录像输出无法加入会话，录像功能不可用。")
                    }
                }
            } else {
                if self.session.outputs.contains(where: { $0 === self.movieOutput }) {
                    self.session.removeOutput(self.movieOutput)
                }
                self.session.sessionPreset = .photo
            }
            self.session.commitConfiguration()

            if newMode == .video {
                self.applyVideoSpec(self.videoSpec)
                self.applyStabilization()
                self.applyConnectionOrientation()
            } else {
                self.restoreDefaultFormat()
                self.refreshManualRanges()
                // format 已恢复，RAW/LivePhoto 可用性与 maxPhotoDimensions 按新 format 刷新
                self.refreshCaptureCapabilities()
                self.applyConnectionOrientation()
                if self.controlMode == .pro {
                    self.applyManualExposure(iso: self.manualISO, shutter: self.shutterSeconds)
                    if self.manualFocusSupported {
                        self.applyManualFocus(position: self.focusPosition)
                    }
                    self.applyWhiteBalance(temperature: self.wbTemperature,
                                           tint: self.wbTint, quiet: true)
                }
            }
            self.refreshDiagnostics()
        }
    }

    /// 切回照片模式：恢复 attach 时的默认 format 与 sRGB 色彩空间，
    /// 并把帧时长放宽回预览常用范围（否则 240fps 录像后预览帧时长被锁死）。
    private func restoreDefaultFormat() {
        guard let device = currentDevice else { return }
        session.beginConfiguration()
        // 同 format 也要归一化：录像改过的色彩空间/帧时长不能残留到照片模式
        if let format = defaultFormat,
           device.formats.contains(where: { $0 === format }) {
            if (try? device.lockForConfiguration()) != nil {
                device.activeFormat = format
                // 照片模式回广色域 P3（进过录像模式不降格为 sRGB）
                if format.supportedColorSpaces.contains(.P3_D65) {
                    device.activeColorSpace = .P3_D65
                } else if format.supportedColorSpaces.contains(.sRGB) {
                    device.activeColorSpace = .sRGB
                }
                // 帧时长必须落在 format 支持范围内，越界会抛 NSException，先 clamp 再下发
                device.activeVideoMinFrameDuration = Self.clampedFrameDuration(
                    CMTime(value: 1, timescale: 30), for: format)
                device.activeVideoMaxFrameDuration = Self.clampedFrameDuration(
                    CMTime(value: 1, timescale: 10), for: format)
                device.unlockForConfiguration()
            }
        }
        session.commitConfiguration()
    }

    // MARK: - 控制模式与创意模式

    func setControlMode(_ newMode: ControlMode) {
        guard newMode != controlMode else { return }
        if isStacking || isTimelapse {
            warn("堆栈/间隔拍摄进行中，暂不能切换自动/Pro。")
            return
        }
        publish { self.controlMode = newMode }
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.currentDevice else { return }
            switch newMode {
            case .auto:
                // 恢复全自动 3A，清掉所有锁定
                if (try? device.lockForConfiguration()) != nil {
                    if device.isExposureModeSupported(.continuousAutoExposure) {
                        device.exposureMode = .continuousAutoExposure
                    }
                    if device.isFocusModeSupported(.continuousAutoFocus) {
                        device.focusMode = .continuousAutoFocus
                    }
                    if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                        device.whiteBalanceMode = .continuousAutoWhiteBalance
                    }
                    device.unlockForConfiguration()
                }
                self.publish {
                    self.aeLocked = false
                    self.afLocked = false
                    self.awbLocked = false
                }
            case .pro:
                // 应用当前手动值（曝光/对焦/白平衡）
                self.applyManualExposure(iso: self.manualISO, shutter: self.shutterSeconds)
                if self.manualFocusSupported {
                    self.applyManualFocus(position: self.focusPosition)
                }
                self.applyWhiteBalance(temperature: self.wbTemperature, tint: self.wbTint, quiet: true)
            }
        }
    }

    func setCreativeMode(_ newMode: CreativeMode) {
        if isStacking || isRecording || recordingTransition {
            warn("拍摄进行中，暂不能切换创意模式。")
            return
        }
        if isTimelapse && newMode != .timelapse { finishTimelapse() }
        publish { self.creativeMode = newMode }
    }

    // MARK: - 手动 3A（Pro 模式下发；自动模式只记录数值，切到 Pro 时统一应用）

    func setManualISO(_ value: Float) {
        let clamped = min(max(value, isoRange.lowerBound), isoRange.upperBound)
        publish { self.manualISO = clamped }
        guard controlMode == .pro else { return }
        let shutter = shutterSeconds
        sessionQueue.async { [weak self] in
            self?.applyManualExposure(iso: clamped, shutter: shutter)
        }
    }

    func setShutter(_ seconds: Double) {
        let clamped = min(max(seconds, shutterRange.lowerBound), shutterRange.upperBound)
        publish { self.shutterSeconds = clamped }
        guard controlMode == .pro else { return }
        let iso = manualISO
        sessionQueue.async { [weak self] in
            self?.applyManualExposure(iso: iso, shutter: clamped)
        }
    }

    /// ISO 与快门任一改动都用当前两者一起下发（setExposureModeCustom 是整组生效的）
    private func applyManualExposure(iso: Float, shutter: Double) {
        guard let device = currentDevice else { return }
        guard device.isExposureModeSupported(.custom) else {
            fail("当前镜头不支持手动曝光。")
            return
        }
        // 最后一道防线：以当前 activeFormat 实时范围 clamp（缓存范围在
        // format 变更后可能过期，越界 setExposureModeCustom 会抛异常崩溃）
        let format = device.activeFormat
        let clampedISO = min(max(iso, format.minISO), format.maxISO)
        let minShutter = CMTimeGetSeconds(format.minExposureDuration)
        let maxShutter = CMTimeGetSeconds(format.maxExposureDuration)
        let clampedShutter = (minShutter > 0 && maxShutter > minShutter)
            ? min(max(shutter, minShutter), maxShutter) : shutter
        guard (try? device.lockForConfiguration()) != nil else {
            fail("无法锁定设备配置，手动曝光未下发。")
            return
        }
        device.setExposureModeCustom(
            duration: CMTime(seconds: clampedShutter, preferredTimescale: 1_000_000),
            iso: clampedISO,
            completionHandler: nil
        )
        device.unlockForConfiguration()
        // 自定义曝光 supersede AE 锁定状态
        publish { self.aeLocked = false }
    }

    func setFocusPosition(_ position: Float) {
        let clamped = min(max(position, 0), 1)
        publish { self.focusPosition = clamped }
        guard manualFocusSupported else {
            fail("当前镜头不支持手动对焦（超广角多为固定焦距）。")
            return
        }
        guard controlMode == .pro else { return }
        sessionQueue.async { [weak self] in
            self?.applyManualFocus(position: clamped)
        }
    }

    private func applyManualFocus(position: Float) {
        guard let device = currentDevice else { return }
        guard device.isLockingFocusWithCustomLensPositionSupported else {
            fail("当前镜头不支持手动对焦（超广角多为固定焦距）。")
            return
        }
        guard (try? device.lockForConfiguration()) != nil else {
            fail("无法锁定设备配置，手动对焦未下发。")
            return
        }
        device.setFocusModeLocked(lensPosition: min(max(position, 0), 1), completionHandler: nil)
        device.unlockForConfiguration()
        // 手动对焦本质就是锁定在指定镜片位置
        publish { self.afLocked = true }
    }

    func setWhiteBalance(temperature: Float, tint: Float) {
        publish {
            self.wbTemperature = temperature
            self.wbTint = tint
        }
        guard controlMode == .pro else { return }
        sessionQueue.async { [weak self] in
            self?.applyWhiteBalance(temperature: temperature, tint: tint, quiet: false)
        }
    }

    private func applyWhiteBalance(temperature: Float, tint: Float, quiet: Bool) {
        guard let device = currentDevice else { return }
        guard device.isWhiteBalanceModeSupported(.locked) else {
            if !quiet { fail("当前镜头不支持锁定白平衡。") }
            return
        }
        let values = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(
            temperature: temperature, tint: tint
        )
        var gains = device.deviceWhiteBalanceGains(for: values)
        let maxGain = device.maxWhiteBalanceGain
        gains.redGain = min(max(gains.redGain, 1), maxGain)
        gains.greenGain = min(max(gains.greenGain, 1), maxGain)
        gains.blueGain = min(max(gains.blueGain, 1), maxGain)
        guard (try? device.lockForConfiguration()) != nil else {
            if !quiet { fail("无法锁定设备配置，白平衡未下发。") }
            return
        }
        device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
        device.unlockForConfiguration()
        publish { self.awbLocked = true }
    }

    // MARK: - 3A 锁定开关

    func toggleAELock() {
        let locking = !aeLocked
        publish { self.aeLocked = locking }
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.currentDevice else { return }
            if locking {
                guard device.isExposureModeSupported(.locked),
                      (try? device.lockForConfiguration()) != nil else {
                    self.fail("当前镜头不支持锁定曝光。")
                    self.publish { self.aeLocked = false }
                    return
                }
                device.exposureMode = .locked
                device.unlockForConfiguration()
            } else if self.controlMode == .pro {
                // Pro 模式解锁 AE = 回到自定义 ISO/快门，而不是全自动
                self.applyManualExposure(iso: self.manualISO, shutter: self.shutterSeconds)
            } else {
                guard (try? device.lockForConfiguration()) != nil else { return }
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            }
        }
    }

    func toggleAFLock() {
        let locking = !afLocked
        publish { self.afLocked = locking }
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.currentDevice else { return }
            guard (try? device.lockForConfiguration()) != nil else {
                self.publish { self.afLocked = !locking }
                return
            }
            if locking {
                if device.isFocusModeSupported(.locked) {
                    device.focusMode = .locked
                } else {
                    self.fail("当前镜头不支持锁定对焦。")
                    self.publish { self.afLocked = false }
                }
            } else if self.controlMode == .pro, self.manualFocusSupported {
                device.unlockForConfiguration()
                // Pro 解锁 AF 回到滑杆镜片位置，不跳连续自动
                self.applyManualFocus(position: self.focusPosition)
                return
            } else if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            device.unlockForConfiguration()
        }
    }

    func toggleAWBLock() {
        let locking = !awbLocked
        publish { self.awbLocked = locking }
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.currentDevice else { return }
            guard (try? device.lockForConfiguration()) != nil else {
                self.publish { self.awbLocked = !locking }
                return
            }
            if locking {
                if device.isWhiteBalanceModeSupported(.locked) {
                    device.whiteBalanceMode = .locked
                } else {
                    self.fail("当前镜头不支持锁定白平衡。")
                    self.publish { self.awbLocked = false }
                }
            } else if self.controlMode == .pro {
                device.unlockForConfiguration()
                self.applyWhiteBalance(temperature: self.wbTemperature,
                                       tint: self.wbTint, quiet: true)
                return
            } else if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            device.unlockForConfiguration()
        }
    }

    // MARK: - 点按对焦/测光、曝光补偿、变焦

    func focusAndExpose(at devicePoint: CGPoint) {
        guard let device = currentDevice else { return }
        let isPro = controlMode == .pro
        sessionQueue.async {
            guard (try? device.lockForConfiguration()) != nil else { return }
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = devicePoint
                // Pro 模式只更新测光/对焦点，不动手动对焦与曝光模式（保留锁定）
                if !isPro, device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = devicePoint
                if !isPro, device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
            }
            device.unlockForConfiguration()
        }
    }

    func setExposureBias(_ value: Float) {
        guard let device = currentDevice else { return }
        let clamped = min(max(value, device.minExposureTargetBias), device.maxExposureTargetBias)
        publish { self.exposureBias = clamped }
        sessionQueue.async {
            guard (try? device.lockForConfiguration()) != nil else { return }
            device.setExposureTargetBias(clamped, completionHandler: nil)
            device.unlockForConfiguration()
        }
    }

    func setZoom(_ factor: CGFloat) {
        guard let device = currentDevice else { return }
        let maxZoom = min(device.maxAvailableVideoZoomFactor, 10)
        let clamped = min(max(factor, max(device.minAvailableVideoZoomFactor, 1)), maxZoom)
        publish { self.zoomFactor = clamped }
        sessionQueue.async {
            guard (try? device.lockForConfiguration()) != nil else { return }
            device.cancelVideoZoomRamp()
            device.videoZoomFactor = clamped
            device.unlockForConfiguration()
        }
    }

    // MARK: - 照片格式与 LivePhoto

    func setPhotoFormat(_ format: PhotoFormatOption) {
        publish { self.photoFormat = format }
        if format != .heif && !rawAvailable {
            fail("当前镜头不支持 RAW 拍摄，将按 HEIF 保存。")
        } else if format != .heif, filter != .none || customLUT != nil {
            warn("RAW 拍摄不套滤镜（保 DNG 原始数据），预览滤镜仅供参考。")
        }
    }

    func setLivePhoto(_ enabled: Bool) {
        if isRecording || recordingTransition || isStacking || isTimelapse {
            warn("拍摄进行中，暂不能切换 LivePhoto。")
            return
        }
        if enabled, filter != .none || customLUT != nil {
            warn("LivePhoto 不套滤镜（保配对标识），预览滤镜仅供参考。")
        }
        publish { self.livePhotoEnabled = enabled }
        guard enabled else {
            sessionQueue.async { [weak self] in
                guard let self = self else { return }
                self.session.beginConfiguration()
                if self.photoOutput.isLivePhotoCaptureSupported {
                    self.photoOutput.isLivePhotoCaptureEnabled = false
                }
                self.session.commitConfiguration()
            }
            return
        }
        // LivePhoto 影片带声音：先要麦克风权限，拿到后把音频输入连入会话；
        // 未授权也照常开启（影片无声），只提示一次
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            guard let self = self else { return }
            if !granted {
                self.warn("麦克风未授权，LivePhoto 影片将无声。")
            }
            self.sessionQueue.async {
                // 权限询问期间用户可能已关掉开关：复查，不覆盖后续操作
                guard self.livePhotoEnabled else { return }
                guard self.photoOutput.isLivePhotoCaptureSupported else {
                    self.fail("当前镜头/模式不支持 LivePhoto。")
                    self.publish { self.livePhotoEnabled = false }
                    return
                }
                self.session.beginConfiguration()
                if granted { self.ensureAudioInput() }
                self.photoOutput.isLivePhotoCaptureEnabled = true
                self.session.commitConfiguration()
            }
        }
    }

    // MARK: - 滤镜与 LUT

    func setFilter(_ newFilter: PhotoFilter, lut: CustomLUT?) {
        // 后台预烘焙 cube，点选后首帧不等烘焙；重置预览节流让下一帧立即出图，
        // 不等 1/24s 窗口（切换迟钝感来源之一）
        CameraHaptics.selection()
        FilterEngine.prewarm(filter: newFilter, lut: lut)
        analysisLock.lock()
        lastPreviewTime = 0
        analysisLock.unlock()
        publish {
            self.filter = newFilter
            self.customLUT = lut
            if newFilter == .none && lut == nil {
                self.filteredPreview = nil
            }
        }
    }

    func setFilterIntensity(_ value: Float) {
        let clamped = min(max(value, 0), 1)
        analysisLock.lock()
        lastPreviewTime = 0
        analysisLock.unlock()
        publish {
            self.filterIntensity = clamped
            if clamped <= 0.001 {
                self.filteredPreview = nil
            }
        }
    }

    func deleteLUT(_ lut: CustomLUT) {
        do {
            try FilterEngine.deleteLUT(lut)
            let updated = FilterEngine.availableLUTs()
            CameraHaptics.warning()
            publish {
                self.availableLUTs = updated
                if self.customLUT?.id == lut.id {
                    self.customLUT = nil
                    self.filteredPreview = nil
                }
            }
        } catch {
            fail("删除 LUT 失败：\(error.localizedDescription)")
        }
    }

    func importLUT(from url: URL) {
        // 文件选择器给的 URL 需要安全作用域访问；解析放全局队列不堵 UI，
        // 作用域保持到导入完成才释放。序号只认最后一次选择，防并发完成顺序颠倒。
        lutImportSequence += 1
        let sequence = lutImportSequence
        let scoped = url.startAccessingSecurityScopedResource()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let self = self else { return }
            do {
                let lut = try FilterEngine.importLUT(from: url)
                let luts = FilterEngine.availableLUTs()
                self.publish {
                    self.availableLUTs = luts
                    guard self.lutImportSequence == sequence else { return }
                    self.filter = .none
                    self.customLUT = lut
                }
                FilterEngine.prewarm(filter: .none, lut: lut)
            } catch {
                // 透传具体原因（非 .cube/过大/1D/尺寸/数据不完整），不统一误报
                self.fail("LUT 导入失败：\(error.localizedDescription)")
            }
        }
    }

    // MARK: - 视频规格、防抖、180° 快门

    func setVideoSpec(_ spec: VideoSpec) {
        if isRecording || recordingTransition {
            warn("录像进行中，暂不能切换视频规格。")
            return
        }
        publish { self.videoSpec = spec }
        guard mode == .video else { return }  // 照片模式只记录，进录像模式时应用
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.applyVideoSpec(spec)
            self.applyStabilization()
            self.refreshDiagnostics()
        }
    }

    /// 在 device.formats 里找尺寸匹配且帧率范围支持目标 fps 的 format 并下发。
    /// 杜比规格优先 supportedColorSpaces 含 HLG_BT2020 的 format。找不到则 notice 并保持现状。
    private func applyVideoSpec(_ spec: VideoSpec) {
        guard let device = currentDevice else { return }
        func supportsFPS(_ format: AVCaptureDevice.Format) -> Bool {
            format.videoSupportedFrameRateRanges.contains {
                spec.fps >= $0.minFrameRate - 0.5 && spec.fps <= $0.maxFrameRate + 0.5
            }
        }
        func dims(_ format: AVCaptureDevice.Format) -> CMVideoDimensions {
            CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        }
        let candidates = device.formats.filter(supportsFPS)
        let exact = candidates.filter {
            let d = dims($0)
            return d.width == spec.width && d.height == spec.height
        }
        // 精确尺寸优先；没有则退而求其次取不小于目标尺寸的最小 format
        let pool = !exact.isEmpty ? exact : candidates.filter {
            let d = dims($0)
            return d.width >= spec.width && d.height >= spec.height
        }.sorted {
            let a = dims($0), b = dims($1)
            return Int64(a.width) * Int64(a.height) < Int64(b.width) * Int64(b.height)
        }
        // 同尺寸多 format 按质量排序：非 binned、电影级防抖、HDR、FOV 大优先
        let ranked = pool.sorted { a, b in
            if a.isVideoBinned != b.isVideoBinned { return !a.isVideoBinned }
            let aCine = a.isVideoStabilizationModeSupported(.cinematic)
            let bCine = b.isVideoStabilizationModeSupported(.cinematic)
            if aCine != bCine { return aCine }
            if a.isVideoHDRSupported != b.isVideoHDRSupported { return a.isVideoHDRSupported }
            return a.videoFieldOfView > b.videoFieldOfView
        }
        guard let format = ranked.first(where: {
            !spec.isDolby || $0.supportedColorSpaces.contains(.HLG_BT2020)
        }) ?? ranked.first else {
            fail("当前镜头不支持视频规格 \(spec.label)，保持原规格。")
            publish { self.videoSpec = self.appliedVideoSpec }
            return
        }
        let chosenDims = dims(format)
        if chosenDims.width != spec.width || chosenDims.height != spec.height {
            warn("当前镜头无 \(spec.label) 精确规格，实际录制 \(chosenDims.width)×\(chosenDims.height)。")
        }
        if spec.isDolby && !format.supportedColorSpaces.contains(.HLG_BT2020) {
            fail("当前镜头该规格不支持杜比视界（HLG），将按普通色彩录制。")
        }

        session.beginConfiguration()
        session.sessionPreset = .inputPriority
        guard (try? device.lockForConfiguration()) != nil else {
            session.commitConfiguration()
            fail("无法锁定设备配置，视频规格未下发。")
            return
        }
        device.activeFormat = format
        // 标称 60fps 的 format 实际可能是 59.94，帧时长 clamp 进支持范围防越界异常
        let frameDuration = Self.clampedFrameDuration(
            CMTime(seconds: 1.0 / spec.fps, preferredTimescale: 100_000), for: format)
        device.activeVideoMinFrameDuration = frameDuration
        device.activeVideoMaxFrameDuration = frameDuration
        if spec.isDolby && format.supportedColorSpaces.contains(.HLG_BT2020) {
            device.activeColorSpace = .HLG_BT2020
        } else if format.supportedColorSpaces.contains(.sRGB) {
            device.activeColorSpace = .sRGB
        }
        device.unlockForConfiguration()
        session.commitConfiguration()
        appliedVideoSpec = spec
        refreshManualRanges()
        if controlMode == .pro {
            applyManualExposure(iso: manualISO, shutter: shutterSeconds)
        }
        applyConnectionOrientation()
    }

    /// format 变更后按新 activeFormat 刷新手动范围并 clamp 已发布手动值
    private func refreshManualRanges() {
        guard let device = currentDevice else { return }
        let format = device.activeFormat
        let isoLo = format.minISO, isoHi = format.maxISO
        let shutterLo = CMTimeGetSeconds(format.minExposureDuration)
        let shutterHi = CMTimeGetSeconds(format.maxExposureDuration)
        guard isoHi > isoLo, isoLo > 0, shutterHi > shutterLo, shutterLo > 0 else { return }
        publish {
            self.isoRange = isoLo...isoHi
            self.shutterRange = shutterLo...shutterHi
            self.manualISO = min(max(self.manualISO, isoLo), isoHi)
            self.shutterSeconds = min(max(self.shutterSeconds, shutterLo), shutterHi)
        }
    }

    func setStabilization(_ option: StabilizationOption) {
        if isRecording || recordingTransition {
            warn("录像进行中，暂不能切换防抖。")
            return
        }
        publish { self.stabilization = option }
        sessionQueue.async { [weak self] in
            self?.applyStabilization()
        }
    }

    private func applyStabilization() {
        guard session.outputs.contains(where: { $0 === movieOutput }),
              let connection = movieOutput.connection(with: .video) else { return }
        guard connection.isVideoStabilizationSupported else {
            if stabilization != .off {
                fail("当前规格不支持视频防抖。")
                publish { self.stabilization = .off }
            }
            return
        }
        if stabilization == .cinematic,
           let device = currentDevice,
           !device.activeFormat.isVideoStabilizationModeSupported(.cinematic) {
            fail("当前规格不支持电影级防抖，已改用自动防抖。")
            connection.preferredVideoStabilizationMode = .auto
            publish { self.stabilization = .auto }
            return
        }
        connection.preferredVideoStabilizationMode = stabilization.avMode
    }

    /// 180° 快门：快门 = 1 / (2 × fps)，Pro 模式立即下发，自动模式只记录数值并提示
    func apply180Shutter() {
        let target = 1.0 / (2.0 * videoSpec.fps)
        let clamped = min(max(target, shutterRange.lowerBound), shutterRange.upperBound)
        publish { self.shutterSeconds = clamped }
        if controlMode == .pro {
            let iso = manualISO
            sessionQueue.async { [weak self] in
                self?.applyManualExposure(iso: iso, shutter: clamped)
            }
        } else {
            fail("180° 快门已记录（\(Self.shutterText(clamped))），切到 Pro 模式后生效。")
        }
    }

    // MARK: - 诊断

    func refreshDiagnostics() {
        var lines: [String] = []
        if let cap = capability {
            lines.append(contentsOf: cap.summaryLines)
        } else {
            lines.append("能力画像：尚未探测")
        }
        let lensLabel = capability?.backLenses
            .first(where: { $0.device.uniqueID == currentLensID })?.label
            ?? (isFront ? "前置" : currentLensID)
        lines.append("当前镜头：\(lensLabel)")
        lines.append("模式：\(mode == .photo ? "照片" : "录像") / \(controlMode.label) / \(creativeMode.label)")
        if let device = currentDevice {
            let d = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            lines.append("当前 format：\(d.width) × \(d.height)")
        }
        lines.append("ISO 范围：\(Int(isoRange.lowerBound))–\(Int(isoRange.upperBound))，当前 \(Int(currentISO))")
        lines.append("快门范围：\(Self.shutterText(shutterRange.lowerBound))–\(Self.shutterText(shutterRange.upperBound))，当前 \(Self.shutterText(currentShutter))")
        lines.append("手动对焦：\(manualFocusSupported ? "支持" : "不支持")")
        lines.append("RAW：\(rawAvailable ? "可用" : "不可用")（格式 \(photoFormat.label)）")
        lines.append("LivePhoto：\(livePhotoAvailable ? "可用" : "不可用")（\(livePhotoEnabled ? "开" : "关")）")
        lines.append("视频规格：\(videoSpec.label)")
        if let device = currentDevice {
            let cinematic = device.activeFormat.isVideoStabilizationModeSupported(.cinematic)
            lines.append("防抖：\(stabilization.label)（电影级\(cinematic ? "支持" : "不支持")）")
        } else {
            lines.append("防抖：\(stabilization.label)")
        }
        lines.append("滤镜：\(filter.label)\(customLUT.map { " + LUT \($0.name)" } ?? "")")
        lines.append("预览分析：\(analysisAvailable ? "可用" : "已降级")")
        lines.append("会话运行：\(session.isRunning ? "是" : "否")")
        if let reason = lastInterruptionReason {
            lines.append("最近中断：\(reason)")
        }
        lines.append("相机权限：\(Self.authText(AVCaptureDevice.authorizationStatus(for: .video)))")
        lines.append("麦克风权限：\(Self.authText(AVCaptureDevice.authorizationStatus(for: .audio)))")
        lines.append("相册权限：\(Self.photoAuthText(PHPhotoLibrary.authorizationStatus(for: .readWrite)))")
        if let lastError = lastError {
            lines.append("最近错误：\(lastError)")
        }
        publish { if self.diagnosticsLines != lines { self.diagnosticsLines = lines } }
    }

    /// 把帧时长 clamp 进 format 的帧率范围（minFrameDuration 最短、maxFrameDuration 最长）
    private static func clampedFrameDuration(_ duration: CMTime,
                                             for format: AVCaptureDevice.Format) -> CMTime {
        let ranges = format.videoSupportedFrameRateRanges
        guard let shortest = ranges.map(\.minFrameDuration)
                .min(by: { CMTimeCompare($0, $1) < 0 }),
              let longest = ranges.map(\.maxFrameDuration)
                .max(by: { CMTimeCompare($0, $1) < 0 }) else {
            return duration
        }
        if CMTimeCompare(duration, shortest) < 0 { return shortest }
        if CMTimeCompare(duration, longest) > 0 { return longest }
        return duration
    }

    private static func shutterText(_ seconds: Double) -> String {
        if seconds <= 0 { return "—" }
        if seconds < 1 {
            return "1/\(Int((1.0 / seconds).rounded()))s"
        }
        return String(format: "%.1fs", seconds)
    }

    private static func authText(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "已授权"
        case .denied: return "已拒绝"
        case .restricted: return "受限制"
        case .notDetermined: return "未询问"
        @unknown default: return "未知"
        }
    }

    private static func photoAuthText(_ status: PHAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "已授权"
        case .limited: return "有限授权"
        case .denied: return "已拒绝"
        case .restricted: return "受限制"
        case .notDetermined: return "未询问"
        @unknown default: return "未知"
        }
    }

    // MARK: - 会话通知

    @objc private func sessionRuntimeError(_ notification: Notification) {
        let error = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
        let message = error?.localizedDescription ?? "未知运行时错误"
        fail("相机会话出错：\(message)")
        // 媒体服务重置后重启会话即可恢复
        if let error = error, AVError.Code(rawValue: error.code) == .mediaServicesWereReset {
            sessionQueue.async { [weak self] in
                guard let self = self else { return }
                self.configureIfNeeded()
                if !self.session.isRunning { self.session.startRunning() }
            }
        }
        refreshDiagnostics()
    }

    @objc private func sessionWasInterrupted(_ notification: Notification) {
        var reasonText = "未知原因"
        if let raw = notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int,
           let reason = AVCaptureSession.InterruptionReason(rawValue: raw) {
            switch reason {
            case .videoDeviceNotAvailableInBackground:
                reasonText = "App 进入后台"
            case .audioDeviceInUseByAnotherClient:
                reasonText = "音频设备被其他 App 占用"
            case .videoDeviceInUseByAnotherClient:
                reasonText = "相机被其他 App 占用"
            case .videoDeviceNotAvailableWithMultipleForegroundApps:
                reasonText = "多 App 前台，相机不可用"
            case .videoDeviceNotAvailableDueToSystemPressure:
                reasonText = "系统压力过大（过热/资源不足）"
            @unknown default:
                reasonText = "未知原因（\(raw)）"
            }
        }
        lastInterruptionReason = reasonText
        if reasonText != "App 进入后台" {
            fail("相机会话被中断：\(reasonText)")
        }
        refreshDiagnostics()
    }

    @objc private func sessionInterruptionEnded(_ notification: Notification) {
        publish { self.notice = nil }
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if !self.session.isRunning { self.session.startRunning() }
            self.postAttach()
        }
    }

    // MARK: - 工具

    private func publish(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    /// 所有失败路径统一走这里：notice 弹给用户，lastError 留给诊断页，不静默
    private func fail(_ message: String) {
        publish {
            self.notice = message
            self.lastError = message
        }
    }

    private func snapshotConfig() -> CaptureConfig {
        CaptureConfig(
            controlMode: controlMode,
            photoFormat: photoFormat,
            flash: flash,
            livePhotoEnabled: livePhotoEnabled,
            filter: filter,
            lut: customLUT,
            filterIntensity: filterIntensity
        )
    }

    /// pending 超时兜底：回调永不来时 15s 后走完成兜底，防状态机挂死
    private func schedulePendingTimeout(id: Int64) {
        sessionQueue.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self = self, self.pending[id] != nil else { return }
            self.handleCaptureFinished(id: id, errorMessage: "拍摄超时")
        }
    }

    private func warn(_ message: String) {
        publish { self.notice = message }
    }

    // MARK: - 拍照分发（含定时自拍倒计时）

    func cancelCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        pendingCountdownConfig = nil
        if countdownRemaining != 0 {
            publish { self.countdownRemaining = 0 }
        }
    }

    func capturePhoto() {
        if countdownRemaining > 0 {
            cancelCountdown()
            CameraHaptics.tick()
            return
        }
        if mode != .photo || isRecording || recordingTransition || isExportingVideo {
            warn("录像或导出进行中，暂不能拍照。")
            return
        }
        if isStacking {
            warn("堆栈/合成进行中，请等它完成。")
            return
        }
        if creativeMode == .timelapse {
            CameraHaptics.shutter()
            toggleTimelapse()
            return
        }
        let config = snapshotConfig()
        if selfTimer != .off && creativeMode == .normal {
            startCountdown(seconds: selfTimer.rawValue, config: config)
            return
        }
        performPhotoCapture(config: config)
    }

    private func startCountdown(seconds: Int, config: CaptureConfig) {
        cancelCountdown()
        pendingCountdownConfig = config
        countdownRemaining = seconds
        CameraHaptics.tick()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            guard let self = self else {
                timer.invalidate()
                return
            }
            if self.countdownRemaining > 1 {
                self.countdownRemaining -= 1
                CameraHaptics.tick()
            } else {
                let capturedConfig = self.pendingCountdownConfig
                self.cancelCountdown()
                if let capturedConfig = capturedConfig {
                    self.performPhotoCapture(config: capturedConfig)
                }
            }
        }
    }

    private func performPhotoCapture(config: CaptureConfig) {
        CameraHaptics.shutter()
        publish { self.shutterFlashToken &+= 1 }
        switch creativeMode {
        case .normal:
            sessionQueue.async { [weak self] in self?.captureSingle(config: config) }
        case .bracket:
            if controlMode == .pro {
                // 手动曝光下系统包围的基准不确定，建议自动模式用包围；仍照常拍摄
                warn("Pro 手动曝光下曝光包围效果有限，建议切自动模式。")
            }
            publish {
                self.isStacking = true
                self.stackProgress = "曝光包围 0/3"
            }
            sessionQueue.async { [weak self] in self?.captureBracket(config: config) }
        case .night:
            startStack(count: 8, label: "夜景堆栈", delay: 0.05, config: config)
        case .longExposure:
            startStack(count: 16, label: "长曝光", delay: 0.1, config: config)
        case .timelapse:
            break  // 上面已处理
        }
    }

    private enum CapturePurpose {
        case normal
        case stackFrame
        case timelapseFrame
    }

    /// 组装单拍 settings 并判定收图类型。flash 只给普通 HEIF；
    /// LivePhoto 只在普通 HEIF 模式（RAW/堆栈/包围不带）；
    /// qualityPrioritization：Pro/RAW/堆栈用 .speed，防多帧 Fusion 忽略手动参数/拖慢连拍，
    /// 自动普通单拍用 .quality 吃满画质。
    private func makeSettings(config: CaptureConfig, purpose: CapturePurpose)
        -> (settings: AVCapturePhotoSettings, kind: PendingCapture.Kind, expectedParts: Int) {
        let hevcFormat: [String: Any]? = photoOutput.availablePhotoCodecTypes.contains(.hevc)
            ? [AVVideoCodecKey: AVVideoCodecType.hevc] : nil
        let processedFormat = hevcFormat ?? [AVVideoCodecKey: AVVideoCodecType.jpeg]

        // 明确选 Bayer RAW（DNG）；ProRAW 未启用时列表里只有 Bayer，
        // 显式过滤可防将来启用 ProRAW 后 first 拿到 ProRAW 格式串档
        let bayerType = photoOutput.availableRawPhotoPixelFormatTypes
            .first(where: { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) })
        if purpose == .normal, config.photoFormat != .heif, sessionRawAvailable,
           let rawType = bayerType {
            let settings = AVCapturePhotoSettings(
                rawPixelFormatType: rawType,
                processedFormat: config.photoFormat == .rawPlusHEIF ? processedFormat : nil
            )
            settings.photoQualityPrioritization = AVCapturePhotoOutput.QualityPrioritization.speed
            if currentDevice?.hasFlash == true,
               photoOutput.supportedFlashModes.contains(config.flash.settingsMode) {
                settings.flashMode = config.flash.settingsMode
            }
            return (settings, .rawPair, config.photoFormat == .rawPlusHEIF ? 2 : 1)
        }

        let settings = hevcFormat != nil
            ? AVCapturePhotoSettings(format: processedFormat)
            : AVCapturePhotoSettings()
        switch purpose {
        case .normal:
            settings.photoQualityPrioritization = config.controlMode == .pro ? .speed : .quality
            // flashMode 必须在 supportedFlashModes 内，否则 capturePhoto 抛异常；
            // hasFlash 为真不等于当前管线配置支持该闪光模式
            if currentDevice?.hasFlash == true,
               photoOutput.supportedFlashModes.contains(config.flash.settingsMode) {
                settings.flashMode = config.flash.settingsMode
            }
            if config.livePhotoEnabled, sessionLivePhotoAvailable, photoOutput.isLivePhotoCaptureEnabled {
                settings.livePhotoMovieFileURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension("mov")
                return (settings, .livePhoto, 2)
            }
            return (settings, .single, 1)
        case .stackFrame:
            settings.photoQualityPrioritization = .speed
            return (settings, .stackFrame, 1)
        case .timelapseFrame:
            settings.photoQualityPrioritization = .speed
            return (settings, .timelapseFrame, 1)
        }
    }

    private func captureSingle(config: CaptureConfig) {
        guard currentDevice != nil,
              session.outputs.contains(where: { $0 === photoOutput }) else {
            fail("相机尚未就绪，无法拍照。")
            return
        }
        let made = makeSettings(config: config, purpose: .normal)
        pending[made.settings.uniqueID] = PendingCapture(
            kind: made.kind, filter: config.filter, lut: config.lut,
            filterIntensity: config.filterIntensity,
            expectedParts: made.expectedParts
        )
        schedulePendingTimeout(id: made.settings.uniqueID)
        photoOutput.capturePhoto(with: made.settings, delegate: self)
    }

    /// 曝光包围：一次 bracket 请求收 -2/0/+2 三档（clamp 到 biasRange），
    /// 收齐后融合，只存融合图（每张原图不另存，避免相册刷屏）。
    private func captureBracket(config: CaptureConfig) {
        guard currentDevice != nil,
              session.outputs.contains(where: { $0 === photoOutput }) else {
            fail("相机尚未就绪，无法拍照。")
            publish {
                self.isStacking = false
                self.stackProgress = nil
            }
            return
        }
        let biases: [Float] = [-2, 0, 2].map {
            min(max($0, biasRange.lowerBound), biasRange.upperBound)
        }
        // bracketedSettings.count 超过 maxBracketedCapturePhotoCount 会抛
        // NSInvalidArgumentException 直接崩；某些 format 下该值可为 0
        guard photoOutput.maxBracketedCapturePhotoCount >= biases.count else {
            fail("当前镜头/模式不支持曝光包围。")
            publish {
                self.isStacking = false
                self.stackProgress = nil
            }
            return
        }
        let processedFormat: [String: Any] = photoOutput.availablePhotoCodecTypes.contains(.hevc)
            ? [AVVideoCodecKey: AVVideoCodecType.hevc]
            : [AVVideoCodecKey: AVVideoCodecType.jpeg]
        let settings = AVCapturePhotoBracketSettings(
            rawPixelFormatType: 0,
            processedFormat: processedFormat,
            bracketedSettings: biases.map {
                AVCaptureAutoExposureBracketedStillImageSettings
                    .autoExposureSettings(exposureTargetBias: $0)
            }
        )
        settings.photoQualityPrioritization = AVCapturePhotoOutput.QualityPrioritization.speed
        var bracketEntry = PendingCapture(
            kind: .bracket, filter: config.filter, lut: config.lut,
            filterIntensity: config.filterIntensity,
            expectedParts: biases.count
        )
        bracketEntry.bracketBiases = biases
        pending[settings.uniqueID] = bracketEntry
        schedulePendingTimeout(id: settings.uniqueID)
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    // MARK: - 夜景/长曝光堆栈（逐张连拍，收齐融合）

    private func startStack(count: Int, label: String, delay: TimeInterval, config: CaptureConfig) {
        publish {
            self.isStacking = true
            self.stackProgress = "\(label) 0/\(count)"
        }
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.stackConfig = config
            self.stackFrames = []
            self.stackExpected = count
            self.stackReceived = 0
            self.stackLabel = label
            self.stackDelay = delay
            self.captureNextStackFrame()
        }
    }

    private func captureNextStackFrame() {
        guard let config = stackConfig else { return }
        guard currentDevice != nil,
              session.outputs.contains(where: { $0 === photoOutput }) else {
            fail("相机尚未就绪，堆栈拍摄中止。")
            stackConfig = nil
            publish {
                self.isStacking = false
                self.stackProgress = nil
            }
            return
        }
        let made = makeSettings(config: config, purpose: .stackFrame)
        pending[made.settings.uniqueID] = PendingCapture(
            kind: .stackFrame, filter: config.filter, lut: config.lut,
            filterIntensity: config.filterIntensity
        )
        schedulePendingTimeout(id: made.settings.uniqueID)
        photoOutput.capturePhoto(with: made.settings, delegate: self)
    }

    /// 一帧到达（data 为 nil 表示该帧失败，仍计入已收以免状态机挂死）
    private func stackFrameReceived(_ data: Data?) {
        if let data = data { stackFrames.append(data) }
        stackReceived += 1
        let label = stackLabel
        let received = min(stackReceived, stackExpected)
        let expected = stackExpected
        publish { self.stackProgress = "\(label) \(received)/\(expected)" }
        if stackReceived < stackExpected {
            sessionQueue.asyncAfter(deadline: .now() + stackDelay) { [weak self] in
                self?.captureNextStackFrame()
            }
        } else {
            finishStack()
        }
    }

    private func finishStack() {
        let frames = stackFrames
        let label = stackLabel
        let config = stackConfig
        stackConfig = nil
        stackFrames = []
        stackExpected = 0
        stackReceived = 0
        fuseAndSave(frames: frames, label: label,
                    filter: config?.filter ?? .none, lut: config?.lut,
                    intensity: config?.filterIntensity ?? 1.0)
    }

    /// 堆栈/包围共用：多帧融合保存（只存融合图），单帧直接存，零帧报错。
    /// 融合是重活，放全局队列，不堵 sessionQueue；isStacking 在融合结束才复位防重入。
    private func fuseAndSave(frames: [Data],
                             label: String,
                             filter: PhotoFilter,
                             lut: CustomLUT?,
                             intensity: Float = 1.0,
                             isBracket: Bool = false,
                             bracketBiases: [Float] = []) {
        guard frames.count >= 2 else {
            publish {
                self.isStacking = false
                self.stackProgress = nil
            }
            if let only = frames.first {
                warn("\(label)只拍到 1 张，已按单张保存。")
                processSingle(data: only, filter: filter, lut: lut, intensity: intensity)
            } else {
                fail("\(label)拍摄失败，没有可用帧。")
            }
            return
        }
        publish { self.stackProgress = "\(label)融合中…" }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let fused = isBracket ? StackEngine.stackBracketImages(frames, biases: bracketBiases)
                                  : StackEngine.stackImages(frames)
            self.publish {
                self.isStacking = false
                self.stackProgress = nil
            }
            if let fused = fused {
                self.processSingle(data: fused, filter: filter, lut: lut,
                                   intensity: intensity,
                                   noticeAfter: "\(label)已融合 \(frames.count) 张并保存。")
            } else {
                self.fail("\(label)融合失败，已保存第一张原图。")
                if let first = frames.first {
                    self.processSingle(data: first, filter: filter, lut: lut, intensity: intensity)
                }
            }
        }
    }

    // MARK: - 间隔拍摄（capturePhoto 开/关切换，停止时合成视频）

    private func toggleTimelapse() {
        if isTimelapse {
            finishTimelapse()
            return
        }
        let config = snapshotConfig()
        timelapseGeneration += 1
        publish {
            self.isTimelapse = true
            self.timelapseCount = 0
        }
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.timelapseFrames = []
            self.timelapseConfig = config
            self.captureTimelapseFrame()
        }
        restartTimelapseTimer()
    }

    private func restartTimelapseTimer() {
        timelapseTimer?.invalidate()
        timelapseTimer = nil
        guard isTimelapse else { return }
        let interval = max(timelapseInterval, 0.5)
        timelapseTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self = self, self.isTimelapse else { return }
            self.sessionQueue.async { self.captureTimelapseFrame() }
        }
    }

    private func captureTimelapseFrame() {
        guard let config = timelapseConfig, currentDevice != nil,
              session.outputs.contains(where: { $0 === photoOutput }) else { return }
        let made = makeSettings(config: config, purpose: .timelapseFrame)
        var entry = PendingCapture(
            kind: .timelapseFrame, filter: config.filter, lut: config.lut,
            filterIntensity: config.filterIntensity
        )
        entry.generation = timelapseGeneration
        pending[made.settings.uniqueID] = entry
        schedulePendingTimeout(id: made.settings.uniqueID)
        photoOutput.capturePhoto(with: made.settings, delegate: self)
    }

    private func timelapseFrameReceived(_ data: Data,
                                        filter: PhotoFilter,
                                        lut: CustomLUT?,
                                        intensity: Float) {
        // 帧降采样成 JPEG 存数组（上限 600 帧），有滤镜先套在降采样帧上
        var frame = Self.downsampledJPEG(data, maxDimension: 1280) ?? data
        if (filter != .none || lut != nil) && intensity > 0.001,
           let filtered = FilterEngine.filteredPhotoData(
               frame, filter: filter, lut: lut, intensity: intensity
           ) {
            frame = filtered
        }
        timelapseFrames.append(frame)
        let count = timelapseFrames.count
        publish { self.timelapseCount = count }
        if count >= timelapseMaxFrames {
            DispatchQueue.main.async { [weak self] in
                self?.warn("间隔拍摄已达 \(self?.timelapseMaxFrames ?? 600) 帧上限，自动合成视频。")
                self?.finishTimelapse()
            }
        }
    }

    private func finishTimelapse() {
        // 防重入：600 帧上限与 stop/切模式并发调用时，第二次会误清合成标志
        guard isTimelapse else { return }
        timelapseTimer?.invalidate()
        timelapseTimer = nil
        timelapseGeneration += 1
        // 同步置防重入：异步置位有窗口期可启动新堆栈并被合成完成误清
        publish {
            self.isTimelapse = false
            self.isStacking = true
            self.stackProgress = "间隔视频合成中…"
        }
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            let frames = self.timelapseFrames
            self.timelapseFrames = []
            self.timelapseConfig = nil
            guard frames.count >= 2 else {
                self.publish {
                    self.isStacking = false
                    self.stackProgress = nil
                }
                if !frames.isEmpty {
                    self.warn("间隔拍摄帧数不足，未合成视频。")
                }
                return
            }
            StackEngine.makeTimelapseVideo(frames: frames, fps: 24) { [weak self] url in
                guard let self = self else { return }
                self.publish {
                    self.isStacking = false
                    self.stackProgress = nil
                }
                guard let url = url else {
                    self.fail("间隔视频合成失败。")
                    return
                }
                self.finalizeRecording(fileURL: url, extraDelete: [])
                self.warn("间隔拍摄已合成 \(frames.count) 帧视频并保存。")
            }
        }
    }

    // MARK: - 收图状态机（全部在 sessionQueue）

    private func handlePhoto(id: Int64, data: Data?, isRaw: Bool, bracketBias: Float? = nil) {
        guard var entry = pending[id] else { return }  // 已被 stop() 清掉的迟到回调直接忽略
        guard let data = data else {
            handleCaptureError(id: id, message: "照片数据为空")
            return
        }
        switch entry.kind {
        case .single:
            pending.removeValue(forKey: id)
            processSingle(data: data, filter: entry.filter, lut: entry.lut,
                          intensity: entry.filterIntensity)
        case .rawPair:
            if isRaw { entry.rawData = data } else { entry.processedData = data }
            entry.receivedParts += 1
            if entry.receivedParts >= entry.expectedParts {
                pending.removeValue(forKey: id)
                processRawPair(rawData: entry.rawData, heifData: entry.processedData)
            } else {
                pending[id] = entry
            }
        case .livePhoto:
            if entry.liveMovieFailed {
                // 影片已先失败，只剩静态图：直接按静态照片保存
                pending.removeValue(forKey: id)
                fail("LivePhoto 影片失败，已按静态照片保存。")
                processSingle(data: data, filter: entry.filter, lut: entry.lut,
                              intensity: entry.filterIntensity)
                return
            }
            entry.processedData = data
            entry.receivedParts += 1
            pending[id] = entry
            completeLivePhotoIfReady(id: id)
        case .bracket:
            // 优先使用硬件回报的真实 bracketSettings EV 档位，防乱序/缺档错位
            if let actualBias = bracketBias {
                entry.collectedBiases.append(actualBias)
            } else if entry.receivedParts < entry.bracketBiases.count {
                entry.collectedBiases.append(entry.bracketBiases[entry.receivedParts])
            }
            entry.collected.append(data)
            entry.receivedParts += 1
            let received = entry.receivedParts
            let expected = entry.expectedParts
            publish { self.stackProgress = "曝光包围 \(received)/\(expected)" }
            if entry.receivedParts >= entry.expectedParts {
                pending.removeValue(forKey: id)
                fuseAndSave(frames: entry.collected, label: "曝光包围",
                            filter: entry.filter, lut: entry.lut,
                            intensity: entry.filterIntensity,
                            isBracket: true,
                            bracketBiases: entry.collectedBiases)
            } else {
                pending[id] = entry
            }
        case .stackFrame:
            pending.removeValue(forKey: id)
            stackFrameReceived(data)
        case .timelapseFrame:
            pending.removeValue(forKey: id)
            if timelapseConfig != nil, entry.generation == timelapseGeneration {
                timelapseFrameReceived(data, filter: entry.filter, lut: entry.lut,
                                       intensity: entry.filterIntensity)
            }
        }
    }

    private func handleLiveMovie(id: Int64, url: URL?, errorMessage: String?) {
        guard var entry = pending[id] else {
            if let url = url { try? FileManager.default.removeItem(at: url) }
            return
        }
        if let url = url, errorMessage == nil {
            entry.liveMovieURL = url
            entry.receivedParts += 1
            pending[id] = entry
            completeLivePhotoIfReady(id: id)
        } else {
            if let url = url { try? FileManager.default.removeItem(at: url) }
            if let photoData = entry.processedData {
                pending.removeValue(forKey: id)
                fail("LivePhoto 影片失败，已按静态照片保存。")
                processSingle(data: photoData, filter: entry.filter, lut: entry.lut,
                              intensity: entry.filterIntensity)
            } else {
                // 静态图还没到：标记影片失败并保留条目，等图到达后按静态图保存；
                // 若图也失败，handleCaptureError / handleCaptureFinished 会收尾
                entry.liveMovieFailed = true
                entry.receivedParts += 1
                pending[id] = entry
            }
        }
    }

    private func completeLivePhotoIfReady(id: Int64) {
        guard let entry = pending[id],
              let photoData = entry.processedData,
              let movieURL = entry.liveMovieURL else { return }
        pending.removeValue(forKey: id)
        // LivePhoto 不套滤镜：重编码静态图会破坏与影片的内容标识配对
        insertRecentPhoto(data: photoData)
        PhotoSaver.saveLivePhoto(photoData: photoData, movieURL: movieURL) { [weak self] ok, errorMessage in
            try? FileManager.default.removeItem(at: movieURL)
            if !ok {
                self?.fail(errorMessage ?? "LivePhoto 未能存入相册，请检查相册权限。")
            }
        }
    }

    private func handleCaptureError(id: Int64, message: String) {
        guard var entry = pending[id] else {
            fail("拍照失败：\(message)")
            return
        }
        switch entry.kind {
        case .bracket:
            entry.receivedParts += 1
            let received = entry.receivedParts
            let expected = entry.expectedParts
            publish { self.stackProgress = "曝光包围 \(received)/\(expected)" }
            if entry.receivedParts >= entry.expectedParts {
                pending.removeValue(forKey: id)
                fuseAndSave(frames: entry.collected, label: "曝光包围",
                            filter: entry.filter, lut: entry.lut,
                            intensity: entry.filterIntensity,
                            isBracket: true,
                            bracketBiases: entry.collectedBiases)
            } else {
                pending[id] = entry
                warn("曝光包围有一档拍摄失败：\(message)")
            }
        case .stackFrame:
            pending.removeValue(forKey: id)
            stackFrameReceived(nil)
        case .timelapseFrame:
            pending.removeValue(forKey: id)
            warn("间隔拍摄有一帧失败：\(message)")
        case .livePhoto:
            pending.removeValue(forKey: id)
            if let movieURL = entry.liveMovieURL {
                try? FileManager.default.removeItem(at: movieURL)
            }
            if let photoData = entry.processedData {
                fail("LivePhoto 拍摄失败，已按静态照片保存。")
                processSingle(data: photoData, filter: entry.filter, lut: entry.lut,
                              intensity: entry.filterIntensity)
            } else {
                fail("拍照失败：\(message)")
            }
        case .rawPair:
            // 一部分失败不删条目：另一部分可能还没到（RAW/HEIF 分别回调），
            // 计数到齐就用已收到的部分保存；始终不到齐由 didFinishCaptureFor 兜底
            entry.receivedParts += 1
            if entry.receivedParts >= entry.expectedParts {
                pending.removeValue(forKey: id)
                if entry.rawData != nil || entry.processedData != nil {
                    fail("RAW 配对有一部分拍摄失败，已保存可用部分。")
                    processRawPair(rawData: entry.rawData, heifData: entry.processedData)
                } else {
                    fail("拍照失败：\(message)")
                }
            } else {
                pending[id] = entry
                warn("RAW 配对有一部分拍摄失败：\(message)")
            }
        case .single:
            pending.removeValue(forKey: id)
            fail("拍照失败：\(message)")
        }
    }

    /// didFinishCaptureFor 是每个请求的最后一个回调：pending 还在说明有部件没到齐，
    /// 用已收到的部分兜底保存，避免请求挂死或丢图。
    private func handleCaptureFinished(id: Int64, errorMessage: String?) {
        guard let entry = pending[id] else { return }
        pending.removeValue(forKey: id)
        switch entry.kind {
        case .bracket:
            fuseAndSave(frames: entry.collected, label: "曝光包围",
                        filter: entry.filter, lut: entry.lut,
                        intensity: entry.filterIntensity,
                        isBracket: true,
                        bracketBiases: entry.collectedBiases)
        case .livePhoto:
            if let photoData = entry.processedData {
                warn("LivePhoto 影片未完成，已按静态照片保存。")
                processSingle(data: photoData, filter: entry.filter, lut: entry.lut,
                              intensity: entry.filterIntensity)
            } else {
                fail("拍照失败：\(errorMessage ?? "未知错误")")
            }
            if let url = entry.liveMovieURL {
                try? FileManager.default.removeItem(at: url)
            }
        case .rawPair:
            if entry.rawData != nil || entry.processedData != nil {
                processRawPair(rawData: entry.rawData, heifData: entry.processedData)
            } else {
                fail("拍照失败：\(errorMessage ?? "未知错误")")
            }
        case .single:
            if let data = entry.processedData {
                processSingle(data: data, filter: entry.filter, lut: entry.lut,
                              intensity: entry.filterIntensity)
            } else {
                fail("拍照失败：\(errorMessage ?? "未知错误")")
            }
        case .stackFrame:
            stackFrameReceived(nil)
        case .timelapseFrame:
            break
        }
    }

    // MARK: - 保存编排

    /// 普通单张：有滤镜先套滤镜再存（原图不另存）。滤镜处理放全局队列。
    private func processSingle(data: Data,
                               filter: PhotoFilter,
                               lut: CustomLUT?,
                               intensity: Float = 1.0,
                               noticeAfter: String? = nil) {
        guard (filter != .none || lut != nil) && intensity > 0.001 else {
            saveSingle(data: data, noticeAfter: noticeAfter)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            if let filtered = FilterEngine.filteredPhotoData(
                data, filter: filter, lut: lut, intensity: intensity
            ) {
                self.saveSingle(data: filtered, noticeAfter: noticeAfter)
            } else {
                self.fail("滤镜处理失败，已保存原图。")
                self.saveSingle(data: data, noticeAfter: noticeAfter)
            }
        }
    }

    private func saveSingle(data: Data, noticeAfter: String?) {
        insertRecentPhoto(data: data)
        PhotoSaver.savePhoto(data: data) { [weak self] ok, errorMessage in
            if !ok {
                self?.fail(errorMessage ?? "照片未能存入相册，请检查相册权限。")
            } else if let noticeAfter = noticeAfter {
                self?.warn(noticeAfter)
            }
        }
    }

    /// RAW 配对保存（不套滤镜：DNG 是未显影数据，重编码 HEIF 也会破坏配对）。
    /// 纯 RAW 时缩略图靠 StackEngine.developRAW 显影。
    private func processRawPair(rawData: Data?, heifData: Data?) {
        guard let rawData = rawData else {
            if let heifData = heifData {
                fail("RAW 数据缺失，已按 HEIF 保存。")
                saveSingle(data: heifData, noticeAfter: nil)
            } else {
                fail("RAW 拍摄失败：没有可用数据。")
            }
            return
        }
        PhotoSaver.saveRawPair(heifData: heifData, dngData: rawData) { [weak self] ok, errorMessage in
            if !ok {
                self?.fail(errorMessage ?? "RAW 照片未能存入相册，请检查相册权限。")
            }
        }
        if let heifData = heifData {
            insertRecentPhoto(data: heifData)
        } else {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self = self else { return }
                if let developed = StackEngine.developRAW(rawData) {
                    self.insertRecentPhoto(data: developed)
                } else {
                    self.warn("RAW 已保存，但显影预览失败，画廊里不显示这一张。")
                }
            }
        }
    }

    private func insertRecentPhoto(data: Data) {
        guard let thumb = Self.makeThumbnail(data: data, maxDimension: 400) else { return }
        persistThumbnail(thumb)
        publish {
            self.lastThumbnail = thumb
            self.recentItems.insert(CapturedItem(kind: .photo(data), thumbnail: thumb), at: 0)
            self.trimRecentItems()
        }
    }

    private func persistThumbnail(_ thumb: UIImage) {
        DispatchQueue.global(qos: .utility).async {
            guard let docs = FileManager.default.urls(
                for: .documentDirectory, in: .userDomainMask).first,
                  let jpeg = thumb.jpegData(compressionQuality: 0.8) else { return }
            try? jpeg.write(to: docs.appendingPathComponent("last-thumbnail.jpg"),
                            options: .atomic)
        }
    }

    /// 只保留最近 12 项（须在主线程调用）
    private func trimRecentItems() {
        while recentItems.count > 12 {
            let removed = recentItems.removeLast()
            if case .video(let url) = removed.kind {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private static func makeThumbnail(data: Data, maxDimension: CGFloat) -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height)
        guard longest > maxDimension else { return image }
        let scale = maxDimension / longest
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static func downsampledJPEG(_ data: Data, maxDimension: CGFloat) -> Data? {
        guard let thumb = makeThumbnail(data: data, maxDimension: maxDimension) else { return nil }
        return thumb.jpegData(compressionQuality: 0.85)
    }

    // MARK: - 录像

    func toggleRecording() {
        if isStacking || isTimelapse || isExportingVideo {
            warn("拍摄或视频导出进行中，请稍后再试。")
            return
        }
        if isRecording {
            sessionQueue.async { [weak self] in self?.movieOutput.stopRecording() }
            return
        }
        // didStartRecordingTo 到达前 isRecording 仍为 false，连点会重复
        // startRecording 抛异常，过渡期直接忽略
        guard !recordingTransition else { return }
        guard mode == .video else {
            warn("请先切换到录像模式。")
            return
        }
        cancelCountdown()
        recordingTransition = true
        stateLock.lock()
        _recordingFilter = filter
        _recordingLUT = customLUT
        _recordingIntensity = filterIntensity
        stateLock.unlock()
        let generation = lifecycleGeneration
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            guard let self = self else { return }
            guard self.lifecycleGeneration == generation else {
                // 权限期间已离开页面：不复活录像，复位过渡标志防卡死
                self.recordingTransition = false
                return
            }
            if !granted {
                self.warn("麦克风未授权，录像将无声。")
            }
            self.sessionQueue.async {
                guard self.session.outputs.contains(where: { $0 === self.movieOutput }) else {
                    self.fail("录像输出尚未就绪。")
                    self.recordingTransition = false
                    return
                }
                self.session.beginConfiguration()
                if granted { self.ensureAudioInput() }
                self.session.commitConfiguration()
                self.applyStabilization()
                self.applyConnectionOrientation()
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension("mov")
                self.movieOutput.startRecording(to: url, recordingDelegate: self)
            }
        }
    }

    private func startRecordingTimer() {
        recordingTimer?.invalidate()
        recordingStartedAt = Date()
        recordingDuration = 0
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self = self, let started = self.recordingStartedAt else { return }
            self.recordingDuration = Date().timeIntervalSince(started)
        }
    }

    private func stopRecordingTimer() {
        recordingTimer?.invalidate()
        recordingTimer = nil
        recordingStartedAt = nil
        recordingDuration = 0
    }

    private func ensureAudioInput() {
        guard audioInput == nil,
              let mic = AVCaptureDevice.default(for: .audio),
              let input = try? AVCaptureDeviceInput(device: mic),
              session.canAddInput(input) else { return }
        session.addInput(input)
        audioInput = input
    }

    /// 录像收尾：沙盒留副本供画廊回放，原文件存相册后删除
    private func finalizeRecording(fileURL: URL, extraDelete: [URL]) {
        let storedURL = storedCopy(of: fileURL)
        if let thumb = thumbnail(forVideoAt: fileURL) {
            persistThumbnail(thumb)
            publish {
                self.lastThumbnail = thumb
                if let storedURL = storedURL {
                    self.recentItems.insert(CapturedItem(kind: .video(storedURL), thumbnail: thumb), at: 0)
                    self.trimRecentItems()
                }
            }
        }
        PhotoSaver.saveVideo(fileURL: fileURL) { [weak self] ok, errorMessage in
            try? FileManager.default.removeItem(at: fileURL)
            for url in extraDelete {
                try? FileManager.default.removeItem(at: url)
            }
            if !ok {
                self?.fail(errorMessage ?? "录像未能存入相册，请检查相册权限。")
            }
        }
    }

    /// 有滤镜时导出一版套了滤镜的视频（AVMutableVideoComposition + CI handler），
    /// 失败回调 nil，调用方存原片并提示。
    private func exportFilteredVideo(source: URL,
                                     filter: PhotoFilter,
                                     lut: CustomLUT?,
                                     intensity: Float,
                                     completion: @escaping (URL?) -> Void) {
        let asset = AVURLAsset(url: source)
        let composition = AVMutableVideoComposition(asset: asset) { request in
            let extent = request.sourceImage.extent
            let clamped = request.sourceImage.clampedToExtent()
            let output = FilterEngine.apply(filter, lut: lut, to: clamped, intensity: intensity)
                .cropped(to: extent)
            request.finish(with: output, context: nil)
        }
        guard let export = AVAssetExportSession(
            asset: asset, presetName: AVAssetExportPresetHighestQuality
        ) else {
            completion(nil)
            return
        }
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mov")
        export.outputURL = outputURL
        export.outputFileType = .mov
        export.videoComposition = composition
        export.exportAsynchronously {
            if export.status == .completed,
               FileManager.default.fileExists(atPath: outputURL.path) {
                completion(outputURL)
            } else {
                try? FileManager.default.removeItem(at: outputURL)
                completion(nil)
            }
        }
    }

    private func storedCopy(of url: URL) -> URL? {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ProCameraCaptures")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            return dest
        } catch {
            return nil
        }
    }

    private func thumbnail(forVideoAt url: URL) -> UIImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 400, height: 400)
        let time = CMTime(seconds: 0.1, preferredTimescale: 600)
        guard let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

// MARK: - 拍照回调（转 sessionQueue 进状态机）

extension CameraManager: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        if let error = error {
            let message = error.localizedDescription
            sessionQueue.async { [weak self] in
                self?.handleCaptureError(id: id, message: message)
            }
            return
        }
        let data = photo.fileDataRepresentation()
        let isRaw = photo.isRawPhoto
        let actualBracketBias = (photo.bracketSettings as? AVCaptureAutoExposureBracketedStillImageSettings)?
            .exposureTargetBias
        sessionQueue.async { [weak self] in
            self?.handlePhoto(id: id, data: data, isRaw: isRaw, bracketBias: actualBracketBias)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingLivePhotoToMovieFileAt outputFileURL: URL,
                     duration: CMTime,
                     photoDisplayTime: CMTime,
                     resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        let id = resolvedSettings.uniqueID
        let message = error?.localizedDescription
        sessionQueue.async { [weak self] in
            self?.handleLiveMovie(id: id, url: outputFileURL, errorMessage: message)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        let id = resolvedSettings.uniqueID
        let message = error?.localizedDescription
        sessionQueue.async { [weak self] in
            self?.handleCaptureFinished(id: id, errorMessage: message)
        }
    }
}

// MARK: - 录像回调

extension CameraManager: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput,
                    didStartRecordingTo fileURL: URL,
                    from connections: [AVCaptureConnection]) {
        CameraHaptics.tick()
        recordingTransition = false
        publish {
            self.isRecording = true
            self.startRecordingTimer()
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput,
                    didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection],
                    error: Error?) {
        recordingTransition = false
        CameraHaptics.tick()
        publish {
            self.isRecording = false
            self.stopRecordingTimer()
        }
        // 某些 error（如达到最大时长）下文件仍然可用，以文件存在为准
        guard FileManager.default.fileExists(atPath: outputFileURL.path) else {
            if let error = error {
                fail("录像失败：\(error.localizedDescription)")
            }
            return
        }
        stateLock.lock()
        let filter = _recordingFilter
        let lut = _recordingLUT
        let intensity = _recordingIntensity
        stateLock.unlock()

        if (filter != .none || lut != nil) && intensity > 0.001 {
            publish { self.isExportingVideo = true }
            exportFilteredVideo(source: outputFileURL, filter: filter, lut: lut,
                                intensity: intensity) { [weak self] exported in
                guard let self = self else { return }
                self.publish { self.isExportingVideo = false }
                if let exported = exported {
                    self.finalizeRecording(fileURL: exported, extraDelete: [outputFileURL])
                } else {
                    self.fail("滤镜导出失败，已保存原片。")
                    self.finalizeRecording(fileURL: outputFileURL, extraDelete: [])
                }
            }
        } else {
            finalizeRecording(fileURL: outputFileURL, extraDelete: [])
        }
    }
}

// MARK: - 预览帧回调（测光表 + 分析 + 滤镜预览，全部节流）

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = Date().timeIntervalSince1970

        // 测光表 ~0.25s 节流；只在 Pro 面板显示，自动模式不发布，
        // 免得每 0.25s 触发整屏 SwiftUI 重算
        if controlMode == .pro, now - lastMeterTime >= 0.25 {
            lastMeterTime = now
            if let device = currentDevice {
                let offset = device.exposureTargetOffset
                let iso = device.iso
                let shutter = CMTimeGetSeconds(device.exposureDuration)
                publish {
                    self.meterOffset = offset
                    self.currentISO = iso
                    self.currentShutter = shutter
                }
            }
        }

        // @Published 在此只读快照（UI 在主线程写），取一次本地值避免帧内不一致
        let wantAnalysis = showHistogram || showZebra || showPeaking
        let currentFilter = filter
        let currentLUT = customLUT
        let currentIntensity = filterIntensity
        let wantPreview = (currentFilter != .none || currentLUT != nil) && currentIntensity > 0.001

        if !wantAnalysis && analysisWasActive {
            analysisWasActive = false
            publish {
                self.histogram = []
                self.shadowClipRatio = 0
                self.highlightClipRatio = 0
                self.zebraImage = nil
                self.peakingImage = nil
            }
        }
        if !wantPreview && previewWasActive {
            previewWasActive = false
            publish { self.filteredPreview = nil }
        }
        // 分析（直方图/zebra/peaking）~10fps 足够；滤镜预览是取景画面本身，
        // 必须 ~24fps——两者独立节流、独立队列、独立丢帧。
        if wantAnalysis, now - lastAnalysisTime >= 0.1 {
            analysisLock.lock()
            let busy = analysisInFlight
            if !busy { analysisInFlight = true }
            analysisLock.unlock()
            if !busy {
                lastAnalysisTime = now
                analysisWasActive = true
                let zebra = showZebra
                let peaking = showPeaking
                analysisQueue.async { [weak self] in
                    guard let self = self else { return }
                    let result = AnalysisEngine.analyze(
                        pixelBuffer: pixelBuffer, zebra: zebra, peaking: peaking
                    )
                    // 发布前在主线程复查开关：分析期间用户关掉监看时，
                    // 不能把已清除的叠加图又发布回来（之后没人再清）
                    self.publish {
                        if self.showHistogram {
                            self.histogram = result.histogram
                            self.shadowClipRatio = result.shadowClipRatio
                            self.highlightClipRatio = result.highlightClipRatio
                        }
                        self.zebraImage = (zebra && self.showZebra) ? result.zebra : nil
                        self.peakingImage = (peaking && self.showPeaking) ? result.peaking : nil
                    }
                    self.analysisLock.lock()
                    self.analysisInFlight = false
                    self.analysisLock.unlock()
                }
            }
        }
        if wantPreview {
            analysisLock.lock()
            let canRun = !previewInFlight && (now - lastPreviewTime >= 1.0 / 24.0)
            if canRun {
                previewInFlight = true
                lastPreviewTime = now
            }
            analysisLock.unlock()
            if canRun {
                previewWasActive = true
                previewQueue.async { [weak self] in
                    guard let self = self else { return }
                    let image = FilterEngine.previewImage(
                        from: pixelBuffer,
                        filter: currentFilter,
                        lut: currentLUT,
                        intensity: currentIntensity,
                        maxDimension: 720
                    )
                    // 滤镜或强度已切换/关闭时丢弃这帧旧预览，避免覆盖新状态
                    self.publish {
                        if self.filter == currentFilter,
                           self.customLUT == currentLUT,
                           abs(self.filterIntensity - currentIntensity) < 0.001 {
                            self.filteredPreview = image
                        }
                    }
                    self.analysisLock.lock()
                    self.previewInFlight = false
                    self.analysisLock.unlock()
                }
            }
        }
    }
}
