import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 主界面 —— 对应 Android 版 ui 层（MainActivity + CameraViewModel）：
/// 只认 CameraManager 发布的接口与状态，不直接碰 AVCaptureSession 细节。
struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @State private var showCapability = false
    @State private var showGallery = false
    @State private var showDiagnostics = false
    @State private var showLUTImporter = false
    @State private var pinchBase: CGFloat = 1

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            CameraPreview(session: camera.session) { point in
                camera.focusAndExpose(at: point)
            }
            .ignoresSafeArea()
            .gesture(pinchGesture)

            // 滤镜预览覆盖实时预览；zebra / peaking 半透明叠加
            if let filtered = camera.filteredPreview {
                OverlayImageView(image: filtered, opacity: 1)
                    .ignoresSafeArea()
            }
            if camera.showZebra, let zebra = camera.zebraImage {
                OverlayImageView(image: zebra, opacity: 0.55)
                    .ignoresSafeArea()
            }
            if camera.showPeaking, let peaking = camera.peakingImage {
                OverlayImageView(image: peaking, opacity: 0.8)
                    .ignoresSafeArea()
            }

            if camera.showGrid {
                GridOverlay()
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            if camera.showHistogram {
                VStack {
                    HStack {
                        Spacer()
                        HistogramView(bins: camera.histogram)
                    }
                    Spacer()
                }
                .padding(.top, 60)
                .padding(.horizontal, 16)
            }

            VStack(spacing: 8) {
                topBar
                statusBanner
                Spacer(minLength: 4)
                controlsScroll
                bottomBar
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
        .alert("提示", isPresented: noticeBinding) {
            Button("好") { camera.notice = nil }
        } message: {
            Text(camera.notice ?? "")
        }
        .sheet(isPresented: $showCapability) {
            capabilitySheet
        }
        .sheet(isPresented: $showGallery) {
            GalleryView(items: camera.recentItems)
        }
        .sheet(isPresented: $showDiagnostics) {
            diagnosticsSheet
        }
        .fileImporter(
            isPresented: $showLUTImporter,
            allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data]
        ) { result in
            if case .success(let url) = result {
                camera.importLUT(from: url)
            }
        }
    }

    // MARK: - 顶部栏：能力等级 / 监看开关 / 闪光灯 / 网格 / 诊断

    private var topBar: some View {
        HStack(spacing: 4) {
            Button {
                showCapability = true
            } label: {
                Text(camera.capability?.tier.rawValue ?? "…")
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.2))
                    .clipShape(Capsule())
            }
            Spacer()
            overlayToggle(systemImage: "chart.bar", isOn: camera.showHistogram) {
                camera.showHistogram.toggle()
            }
            overlayToggle(text: "Z", isOn: camera.showZebra) {
                camera.showZebra.toggle()
            }
            overlayToggle(systemImage: "scope", isOn: camera.showPeaking) {
                camera.showPeaking.toggle()
            }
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
                    .opacity(camera.showGrid ? 1 : 0.6)
            }
            Button {
                camera.refreshDiagnostics()
                showDiagnostics = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.title3)
                    .frame(width: 38, height: 38)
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
            .background(Circle().fill(isOn ? Color.yellow : Color.white.opacity(0.15)))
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

    // MARK: - 底部控制区（可滚动，避免小屏溢出；取景器仍为主）

    private var controlsScroll: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 8) {
                lensRow
                modeRow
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
                if camera.controlMode == .auto {
                    evRow
                }
            }
            .padding(.vertical, 4)
        }
        .frame(maxHeight: camera.controlMode == .pro ? 460 : 320)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 通用 chip

    private func chip(_ title: String, selected: Bool, disabled: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.bold())
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(selected ? Color.yellow : Color.black.opacity(0.45))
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
            .padding(.horizontal, 2)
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

    // MARK: - 模式切换：照片/录像 + Auto/Pro

    private var modeRow: some View {
        HStack(spacing: 10) {
            Picker("模式", selection: Binding(
                get: { camera.mode },
                set: { camera.setMode($0) }
            )) {
                Text("照片").tag(CaptureMode.photo)
                Text("录像").tag(CaptureMode.video)
            }
            .pickerStyle(.segmented)

            Picker("控制", selection: Binding(
                get: { camera.controlMode },
                set: { camera.setControlMode($0) }
            )) {
                ForEach(ControlMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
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
        .padding(.horizontal, 8)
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
            if !camera.manualFocusSupported {
                Text("当前镜头（超广角）为固定对焦，不支持手动对焦")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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

    private var capabilitySheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("设备能力画像")
                .font(.headline)
            if let cap = camera.capability {
                ForEach(cap.summaryLines, id: \.self) { line in
                    Text(line)
                        .font(.body)
                }
            } else {
                Text("正在探测…")
            }
            Spacer()
            Button("关闭") { showCapability = false }
                .frame(maxWidth: .infinity)
        }
        .padding(20)
        .presentationDetents([.medium])
    }

    private var diagnosticsText: String {
        var lines = camera.diagnosticsLines
        if let lastError = camera.lastError {
            lines.append("lastError: \(lastError)")
        }
        return lines.joined(separator: "\n")
    }

    private var diagnosticsSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("诊断")
                    .font(.headline)
                Spacer()
                Button {
                    camera.refreshDiagnostics()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
            if let lastError = camera.lastError {
                Text(lastError)
                    .font(.caption)
                    .foregroundColor(.red)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if camera.diagnosticsLines.isEmpty {
                        Text("暂无诊断信息")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    ForEach(Array(camera.diagnosticsLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
            }
            HStack(spacing: 12) {
                Button {
                    UIPasteboard.general.string = diagnosticsText
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                ShareLink(item: diagnosticsText) {
                    Label("分享", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            Button("关闭") { showDiagnostics = false }
                .frame(maxWidth: .infinity)
        }
        .padding(20)
        .presentationDetents([.medium, .large])
        .onAppear { camera.refreshDiagnostics() }
    }
}
