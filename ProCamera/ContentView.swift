import SwiftUI
import UniformTypeIdentifiers

/// 主界面 —— 对应 Android 版 ui 层（MainActivity + CameraViewModel）：
/// 只认 CameraManager 发布的接口与状态，不直接碰 AVCaptureSession 细节。
struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @State private var showGallery = false
    @State private var showLUTImporter = false
    @State private var pinchBase: CGFloat = 1

    var body: some View {
        // 布局：设置放上下黑边区，取景画面只留监看辅助（直方图 / 斑马纹 / 对焦峰值 / EV 横条）。
        // 竖屏：顶部黑边（自动/Pro、闪光灯、网格）+ 预览 + 底部黑边（模式/格式/滤镜/快门）。
        // 横屏：预览在左，设置收进右侧黑边栏，避免底部面板把预览压扁。
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                if geo.size.width > geo.size.height {
                    HStack(spacing: 0) {
                        previewArea
                        VStack(spacing: 8) {
                            topBar
                            captureModePicker
                            controlsScroll(maxHeight: nil)
                            bottomBar
                        }
                        .frame(width: 320)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                } else {
                    VStack(spacing: 0) {
                        topBar
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        previewArea
                        bottomPanel
                    }
                }
            }
            .onAppear { camera.setInterfaceLandscape(geo.size.width > geo.size.height) }
            .onChange(of: geo.size.width > geo.size.height) { landscape in
                camera.setInterfaceLandscape(landscape)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { camera.start() }
        .onChange(of: camera.currentLensID) { _ in pinchBase = 1 }
        .onDisappear { camera.stop() }
        .alert("提示", isPresented: noticeBinding) {
            Button("好") { camera.notice = nil }
        } message: {
            Text(camera.notice ?? "")
        }
        .sheet(isPresented: $showGallery) {
            GalleryView(items: camera.recentItems)
        }
        .fileImporter(
            isPresented: $showLUTImporter,
            allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data]
        ) { result in
            switch result {
            case .success(let url):
                camera.importLUT(from: url)
            case .failure:
                camera.notice = "LUT 文件选择失败，请重试。"
            }
        }
    }

    // MARK: - 预览区：画面 + 监看辅助（直方图 / 斑马纹 / 对焦峰值 / 镜头 / EV 横条）

    private var previewArea: some View {
        ZStack {
            CameraPreview(session: camera.session,
                          orientation: camera.captureOrientation) { point in
                camera.focusAndExpose(at: point)
            }
            .gesture(pinchGesture)

            // 滤镜预览覆盖实时预览；zebra / peaking 半透明叠加
            if let filtered = camera.filteredPreview {
                OverlayImageView(image: filtered, opacity: 1)
            }
            if camera.showZebra, let zebra = camera.zebraImage {
                OverlayImageView(image: zebra, opacity: 0.55)
            }
            if camera.showPeaking, let peaking = camera.peakingImage {
                OverlayImageView(image: peaking, opacity: 0.8)
            }

            if camera.showGrid {
                GridOverlay()
                    .allowsHitTesting(false)
            }

            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    if camera.showHistogram {
                        HistogramView(bins: camera.histogram)
                    }
                    Spacer()
                    monitorToggles
                }
                statusBanner
                Spacer(minLength: 4)
                lensRow
                if camera.controlMode == .auto {
                    evRow
                }
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    /// 监看开关留在预览右上角：直方图 / 斑马纹 Z / 对焦峰值。
    private var monitorToggles: some View {
        HStack(spacing: 6) {
            overlayToggle(systemImage: "chart.bar", isOn: camera.showHistogram) {
                camera.showHistogram.toggle()
            }
            overlayToggle(text: "Z", isOn: camera.showZebra) {
                camera.showZebra.toggle()
            }
            overlayToggle(systemImage: "scope", isOn: camera.showPeaking) {
                camera.showPeaking.toggle()
            }
        }
    }

    // MARK: - 顶部黑边：自动/Pro + 闪光灯 / 网格（低频开关）

    private var topBar: some View {
        HStack(spacing: 4) {
            controlModePicker
            Spacer()
            if camera.hasFlash && camera.mode == .photo {
                Button {
                    camera.flash = camera.flash.next
                } label: {
                    Image(systemName: camera.flash.iconName)
                        .font(.title3)
                        .frame(width: 38, height: 38)
                }
            }
            Button {
                camera.showGrid.toggle()
            } label: {
                Image(systemName: "grid")
                    .font(.title3)
                    .frame(width: 38, height: 38)
                    .foregroundColor(camera.showGrid ? .yellow : .white.opacity(0.6))
            }
        }
        .foregroundColor(.white)
    }

    private func overlayToggle(systemImage: String? = nil, text: String? = nil,
                               isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.body)
                } else {
                    Text(text ?? "")
                        .font(.body.bold())
                }
            }
            .frame(width: 38, height: 38)
            .background(Circle().fill(isOn ? Color.yellow : Color.black.opacity(0.45)))
            .foregroundColor(isOn ? .black : .white)
        }
    }

    // MARK: - 顶部横幅：堆栈合成 / 间隔拍摄进度

    @ViewBuilder
    private var statusBanner: some View {
        if camera.isStacking {
            HStack(spacing: 10) {
                ProgressView()
                    .accentColor(.yellow)
                Text(camera.stackProgress ?? "合成中…")
                    .font(.caption.bold())
                    .foregroundColor(.white)
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.5))
            .clipShape(Capsule())
        } else if camera.isTimelapse {
            Text("间隔拍摄中 · 已拍 \(camera.timelapseCount) 张")
                .font(.caption.bold())
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.5))
                .clipShape(Capsule())
        }
    }

    // MARK: - 底部黑边：照片/录像 + 拍摄设置行 + 快门栏（拇指区）

    private var bottomPanel: some View {
        VStack(spacing: 8) {
            captureModePicker
            controlsScroll(maxHeight: camera.controlMode == .pro ? 320 : 180)
            bottomBar
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    /// 拍摄设置行（创意/格式/视频规格/Pro 面板/滤镜）收在黑边区滚动，
    /// 不再压在取景画面上；横屏侧栏时 maxHeight 传 nil 占满剩余高度。
    private func controlsScroll(maxHeight: CGFloat?) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 8) {
                if camera.mode == .photo {
                    creativeRow
                    if camera.creativeMode == .timelapse {
                        timelapseRow
                    }
                    formatRow
                } else {
                    videoRow
                }
                if camera.controlMode == .pro {
                    proPanel
                }
                filterRow
            }
            .padding(.vertical, 4)
        }
        .fixedSize(horizontal: false, vertical: maxHeight != nil)
        .frame(maxHeight: maxHeight)
    }

    // MARK: - 通用 chip

    private func chip(_ title: String, selected: Bool, disabled: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.bold())
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(selected ? Color.yellow : Color.white.opacity(0.14))
                .foregroundColor(selected ? .black : .white)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(selected ? 0 : 0.35), lineWidth: 1))
                .opacity(disabled ? 0.35 : 1)
        }
        .disabled(disabled)
    }

    private func chipScroll<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                content()
            }
            .padding(.leading, 2)
            .padding(.trailing, 16)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 镜头切换（只有硬件真的有多颗后置镜头时才出现）

    @ViewBuilder
    private var lensRow: some View {
        if !camera.isFront, let cap = camera.capability, cap.backLenses.count > 1 {
            HStack(spacing: 10) {
                ForEach(cap.backLenses) { lens in
                    Button {
                        camera.selectLens(lens)
                    } label: {
                        Text(lens.label)
                            .font(.caption.bold())
                            .frame(width: 40, height: 40)
                            .background(
                                Circle().fill(
                                    camera.currentLensID == lens.id
                                        ? Color.yellow
                                        : Color.white.opacity(0.25)
                                )
                            )
                            .foregroundColor(
                                camera.currentLensID == lens.id ? .black : .white
                            )
                    }
                }
            }
        }
    }

    // MARK: - 模式切换：照片/录像（底部黑边，靠快门）+ 自动/Pro（顶部黑边）

    private var captureModePicker: some View {
        Picker("模式", selection: Binding(
            get: { camera.mode },
            set: { camera.setMode($0) }
        )) {
            Text("照片").tag(CaptureMode.photo)
            Text("录像").tag(CaptureMode.video)
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 280)
    }

    private var controlModePicker: some View {
        Picker("控制", selection: Binding(
            get: { camera.controlMode },
            set: { camera.setControlMode($0) }
        )) {
            ForEach(ControlMode.allCases) { mode in
                Text(mode.label).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .frame(width: 132)
    }

    // MARK: - 创意模式（仅照片）

    private var creativeRow: some View {
        chipScroll {
            ForEach(CreativeMode.allCases) { mode in
                chip(mode.label, selected: camera.creativeMode == mode) {
                    camera.setCreativeMode(mode)
                }
            }
        }
    }

    private var timelapseRow: some View {
        HStack(spacing: 8) {
            Text("间隔")
                .font(.caption.bold())
                .foregroundColor(.white)
            Stepper(
                value: Binding(
                    get: { camera.timelapseInterval },
                    set: { camera.timelapseInterval = $0 }
                ),
                in: 0.5...10,
                step: 0.5
            ) {
                Text(String(format: "%.1f 秒", camera.timelapseInterval))
                    .font(.caption)
                    .foregroundColor(.white)
            }
            .accentColor(.yellow)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - 照片格式 / Live Photo

    private var formatRow: some View {
        HStack(spacing: 8) {
            chipScroll {
                ForEach(PhotoFormatOption.allCases) { format in
                    let needsRaw = format != .heif
                    chip(
                        needsRaw && !camera.rawAvailable ? "\(format.label) 不支持" : format.label,
                        selected: camera.photoFormat == format,
                        disabled: needsRaw && !camera.rawAvailable
                    ) {
                        camera.setPhotoFormat(format)
                    }
                }
            }
            if camera.livePhotoAvailable {
                Toggle(isOn: Binding(
                    get: { camera.livePhotoEnabled },
                    set: { camera.setLivePhoto($0) }
                )) {
                    Text("Live")
                        .font(.caption.bold())
                        .foregroundColor(.white)
                }
                .toggleStyle(.switch)
                .fixedSize()
            }
        }
    }

    // MARK: - 视频规格 / 防抖 / 180° 快门

    private var videoRow: some View {
        VStack(spacing: 8) {
            chipScroll {
                ForEach(camera.availableVideoSpecs) { spec in
                    chip(spec.label, selected: camera.videoSpec == spec) {
                        camera.setVideoSpec(spec)
                    }
                }
            }
            HStack(spacing: 8) {
                chipScroll {
                    ForEach(StabilizationOption.allCases) { option in
                        chip(option.label, selected: camera.stabilization == option) {
                            camera.setStabilization(option)
                        }
                    }
                }
                if camera.controlMode == .pro {
                    chip("180°快门", selected: false) {
                        camera.apply180Shutter()
                    }
                    .fixedSize()
                }
            }
        }
    }

    // MARK: - 滤镜条：内置滤镜 + 导入的 .cube LUT

    private var filterRow: some View {
        chipScroll {
            ForEach(PhotoFilter.allCases) { filter in
                chip(filter.label,
                     selected: camera.customLUT == nil && camera.filter == filter) {
                    camera.setFilter(filter, lut: nil)
                }
            }
            ForEach(camera.availableLUTs) { lut in
                chip(lut.name, selected: camera.customLUT?.id == lut.id) {
                    camera.setFilter(.none, lut: lut)
                }
            }
            chip("导入 LUT", selected: false) {
                showLUTImporter = true
            }
        }
    }

    // MARK: - 曝光补偿（仅 Auto；Pro 用手动参数 + 测光表）

    private var evRow: some View {
        HStack(spacing: 8) {
            Text("EV")
                .font(.caption.bold())
                .foregroundColor(.white)
            Slider(
                value: Binding(
                    get: { camera.exposureBias },
                    set: { camera.setExposureBias($0) }
                ),
                in: camera.biasRange,
                step: 0.1
            )
            .accentColor(.yellow)
            Text(String(format: "%+.1f", camera.exposureBias))
                .font(.caption)
                .foregroundColor(.white)
                .frame(width: 36)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.45))
        .clipShape(Capsule())
    }

    // MARK: - Pro 面板：手动 ISO / 快门 / 对焦 / 白平衡 / 锁定 / 测光表

    private var proPanel: some View {
        VStack(spacing: 8) {
            sliderRow(
                title: "ISO",
                valueText: "\(Int(camera.manualISO.rounded()))",
                binding: isoBinding,
                range: isoLogRange,
                disabled: !isoRangeValid
            )
            sliderRow(
                title: "快门",
                valueText: shutterText(Double(camera.shutterSeconds)),
                binding: shutterBinding,
                range: shutterLogRange,
                disabled: !shutterRangeValid
            )
            sliderRow(
                title: "对焦",
                valueText: camera.manualFocusSupported
                    ? String(format: "%.2f", camera.focusPosition)
                    : "固定对焦",
                binding: focusBinding,
                range: 0...1,
                disabled: !camera.manualFocusSupported
            )
            sliderRow(
                title: "色温",
                valueText: "\(Int(camera.wbTemperature.rounded()))K",
                binding: wbTemperatureBinding,
                range: 2000...10000,
                step: 50
            )
            sliderRow(
                title: "Tint",
                valueText: String(format: "%+.0f", camera.wbTint),
                binding: wbTintBinding,
                range: -50...50,
                step: 1
            )
            HStack(spacing: 8) {
                chip("AE 锁", selected: camera.aeLocked) { camera.toggleAELock() }
                chip("AF 锁", selected: camera.afLocked) { camera.toggleAFLock() }
                chip("AWB 锁", selected: camera.awbLocked) { camera.toggleAWBLock() }
                Spacer()
            }
            HStack(spacing: 12) {
                Text("测光 \(String(format: "%+.1f", camera.meterOffset)) EV")
                Text("当前 ISO \(Int(camera.currentISO.rounded()))")
                Text("快门 \(shutterText(Double(camera.currentShutter)))")
                Spacer()
            }
            .font(.caption.bold())
            .foregroundColor(.yellow)
        }
        .padding(10)
        .background(Color.black.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func sliderRow(title: String, valueText: String,
                           binding: Binding<Double>,
                           range: ClosedRange<Double>,
                           step: Double? = nil,
                           disabled: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.caption.bold())
                .foregroundColor(.white)
                .frame(width: 36, alignment: .leading)
            Group {
                if let step {
                    Slider(value: binding, in: range, step: step)
                } else {
                    Slider(value: binding, in: range)
                }
            }
            .accentColor(.yellow)
            .disabled(disabled)
            .opacity(disabled ? 0.35 : 1)
            Text(valueText)
                .font(.caption)
                .foregroundColor(.white)
                .frame(width: 64, alignment: .trailing)
        }
    }

    // 对数映射：滑杆位置 = ln(值)，拖动时 exp 还原；range 非法时回退到安全区间并禁用滑杆
    private var isoRangeValid: Bool {
        camera.isoRange.lowerBound > 0 && camera.isoRange.upperBound > camera.isoRange.lowerBound
    }

    private var isoLogRange: ClosedRange<Double> {
        guard isoRangeValid else { return log(25.0)...log(3200.0) }
        return log(Double(camera.isoRange.lowerBound))...log(Double(camera.isoRange.upperBound))
    }

    private var isoBinding: Binding<Double> {
        Binding(
            get: { clamp(log(max(Double(camera.manualISO), 1)), to: isoLogRange) },
            set: { camera.setManualISO(Float(exp($0))) }
        )
    }

    private var shutterRangeValid: Bool {
        camera.shutterRange.lowerBound > 0 && camera.shutterRange.upperBound > camera.shutterRange.lowerBound
    }

    private var shutterLogRange: ClosedRange<Double> {
        guard shutterRangeValid else { return log(1.0 / 8000.0)...log(1.0) }
        return log(Double(camera.shutterRange.lowerBound))...log(Double(camera.shutterRange.upperBound))
    }

    private var shutterBinding: Binding<Double> {
        Binding(
            get: { clamp(log(max(Double(camera.shutterSeconds), 0.00001)), to: shutterLogRange) },
            set: { camera.setShutter(exp($0)) }
        )
    }

    private var focusBinding: Binding<Double> {
        Binding(
            get: { Double(camera.focusPosition) },
            set: { camera.setFocusPosition(Float($0)) }
        )
    }

    private var wbTemperatureBinding: Binding<Double> {
        Binding(
            get: { Double(camera.wbTemperature) },
            set: { camera.setWhiteBalance(temperature: Float($0), tint: camera.wbTint) }
        )
    }

    private var wbTintBinding: Binding<Double> {
        Binding(
            get: { Double(camera.wbTint) },
            set: { camera.setWhiteBalance(temperature: camera.wbTemperature, tint: Float($0)) }
        )
    }

    private func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private func shutterText(_ seconds: Double) -> String {
        guard seconds > 0 else { return "—" }
        if seconds >= 1 {
            return seconds == seconds.rounded()
                ? "\(Int(seconds))s"
                : String(format: "%.1fs", seconds)
        }
        return "1/\(Int((1 / seconds).rounded()))"
    }

    // MARK: - 底部栏：缩略图 / 快门 / 前后切换

    private var bottomBar: some View {
        HStack {
            thumbnail
                .frame(width: 48, height: 48)
            Spacer()
            shutterButton
            Spacer()
            Button {
                camera.switchCamera()
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .font(.title2)
                    .foregroundColor(.white)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(Color.white.opacity(0.2)))
            }
        }
    }

    private var thumbnail: some View {
        Button {
            showGallery = true
        } label: {
            Group {
                if let image = camera.lastThumbnail {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.white.opacity(0.15)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .disabled(camera.recentItems.isEmpty)
    }

    private var isTimelapseMode: Bool {
        camera.mode == .photo && camera.creativeMode == .timelapse
    }

    private var shutterButton: some View {
        Button {
            if camera.mode == .photo {
                camera.capturePhoto()
            } else {
                camera.toggleRecording()
            }
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.white, lineWidth: 4)
                    .frame(width: 74, height: 74)
                if camera.mode == .video {
                    RoundedRectangle(cornerRadius: camera.isRecording ? 6 : 28)
                        .fill(Color.red)
                        .frame(width: camera.isRecording ? 30 : 56,
                               height: camera.isRecording ? 30 : 56)
                } else if isTimelapseMode && camera.isTimelapse {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.red)
                        .frame(width: 30, height: 30)
                } else {
                    Circle()
                        .fill(isTimelapseMode ? Color.yellow : Color.white)
                        .frame(width: 62, height: 62)
                }
            }
        }
        .disabled(camera.isStacking)
        .opacity(camera.isStacking ? 0.4 : 1)
    }

    // MARK: - 手势与弹层

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                camera.setZoom(pinchBase * value)
            }
            .onEnded { _ in
                pinchBase = camera.zoomFactor
            }
    }

    private var noticeBinding: Binding<Bool> {
        Binding(
            get: { camera.notice != nil },
            set: { if !$0 { camera.notice = nil } }
        )
    }
}
