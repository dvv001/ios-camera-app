import SwiftUI
import UniformTypeIdentifiers

/// 主界面 —— 对应 Android 版 ui 层（MainActivity + CameraViewModel）：
/// 只认 CameraManager 发布的接口与状态，不直接碰 AVCaptureSession 细节。
///
/// 布局（2.0 build 6，照 iOS 原生相机 / Halide 重做）：
/// - 根 GeometryReader 尊重 safeArea 读真实 insets（build 8 修：
///   GeometryReader 自己 ignoresSafeArea 时 safeAreaInsets 全为 0，
///   顶部控件钻到状态栏底下）；预览按 safeArea+insets 算整屏尺寸
///   并反向偏移铺满，控件层留在 safeArea 内。叠加图显式 frame
///   整屏并 clipped，不让 scaledToFill 撑大 ZStack（build 5 根因）。
/// - 控件全部小尺寸写死 pt + 固定字号 .system(size:)，并锁
///   dynamicTypeSize(.medium)，不受系统大字体放大。
/// - 不用系统 Picker/Slider/Toggle/Stepper（原生尺寸大、滑杆头巨型），
///   全部自绘小胶囊 / 细滑杆（轨道 4pt、滑块头 16pt）。
/// - 竖屏自上而下：顶部小图标行 → (设置面板) → (Pro 面板) → EV 细条 →
///   镜头小胶囊 → 模式小字横滚（选中黄色）→ 快门行。面板在快门行上方
///   收放，展开不遮快门；所有悬浮层宽度 = 屏宽 - 24，左右各留 12。
/// - 横屏：左侧控制列 + 右侧快门列（快门靠右居中），同样不溢出。
struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @StateObject private var levelMonitor = HorizonLevelMonitor()
    @State private var showGallery = false
    @State private var showDiagnostics = false
    @State private var showLUTImporter = false
    @State private var showSettings = false
    @State private var showProPanel = true
    @State private var pinchBase: CGFloat = 1
    @State private var focusBoxPoint: CGPoint?
    @State private var focusBoxToken = 0
    @State private var shutterFlashOpacity: Double = 0

    var body: some View {
        // 注意：GeometryReader 不能自己 ignoresSafeArea——那样 geo.safeAreaInsets
        // 全为 0，控件层顶部边距失效、钻到状态栏底下（build 7 真机问题）。
        // 正确做法：GeometryReader 尊重 safeArea 读真实 insets，
        // 预览按「safeArea 尺寸 + insets」算整屏尺寸并反向偏移铺满，
        // 控件层留在 safeArea 内。
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let fullSize = CGSize(width: geo.size.width + insets.leading + insets.trailing,
                                  height: geo.size.height + insets.top + insets.bottom)
            let landscape = fullSize.width > fullSize.height
            ZStack {
                Color.black
                    .frame(width: fullSize.width, height: fullSize.height)
                    .offset(x: -insets.leading, y: -insets.top)
                previewArea(size: fullSize)
                    .offset(x: -insets.leading, y: -insets.top)
                if landscape {
                    landscapeOverlay(size: geo.size, insets: insets)
                } else {
                    portraitOverlay(size: geo.size, insets: insets)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear { camera.setInterfaceLandscape(landscape) }
            .onChange(of: landscape) { camera.setInterfaceLandscape($0) }
        }
        .dynamicTypeSize(.medium)
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            camera.start()
            if camera.showLevel { levelMonitor.start() }
        }
        .onChange(of: camera.showLevel) { enabled in
            if enabled { levelMonitor.start() } else { levelMonitor.stop() }
        }
        .onChange(of: camera.currentLensID) { _ in pinchBase = 1 }
        .onChange(of: camera.shutterFlashToken) { _ in
            shutterFlashOpacity = 0.65
            withAnimation(.easeOut(duration: 0.16)) {
                shutterFlashOpacity = 0
            }
        }
        .onDisappear {
            levelMonitor.stop()
            camera.stop()
        }
        .alert("提示", isPresented: noticeBinding) {
            Button("好") { camera.notice = nil }
        } message: {
            Text(camera.notice ?? "")
        }
        .sheet(isPresented: $showGallery) {
            GalleryView(items: camera.recentItems, availableLUTs: camera.availableLUTs)
        }
        .sheet(isPresented: $showDiagnostics) {
            diagnosticsSheet
        }
        .fileImporter(
            isPresented: $showLUTImporter,
            allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data]
        ) { result in
            switch result {
            case .success(let url):
                camera.importLUT(from: url)
            case .failure(let error):
                camera.notice = "LUT 文件选择失败：\(error.localizedDescription)"
            }
        }
    }

    // MARK: - 预览区：显式整屏 frame，叠加图同样钉死尺寸，绝不撑大布局

    private func previewArea(size: CGSize) -> some View {
        ZStack {
            CameraPreview(session: camera.session,
                          orientation: camera.captureOrientation) { point, layerPoint in
                // 点预览区收起设置面板（对焦照常），面板不再只能靠顶部小钮收
                if showSettings {
                    withAnimation(.easeInOut(duration: 0.22)) { showSettings = false }
                }
                focusBoxPoint = layerPoint
                focusBoxToken += 1
                let token = focusBoxToken
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
                    if focusBoxToken == token { focusBoxPoint = nil }
                }
                camera.focusAndExpose(at: point)
            }
            .frame(width: size.width, height: size.height)
            .gesture(pinchGesture)

            if let filtered = camera.filteredPreview {
                OverlayImageView(image: filtered, opacity: 1, size: size)
            }
            if camera.showZebra, let zebra = camera.zebraImage {
                OverlayImageView(image: zebra, opacity: 0.55, size: size)
            }
            if camera.showPeaking, let peaking = camera.peakingImage {
                OverlayImageView(image: peaking, opacity: 0.8, size: size)
            }
            if let focusBoxPoint {
                FocusReticleView(point: focusBoxPoint)
                    .id(focusBoxToken)
            }
            if camera.showGrid {
                GridOverlay()
                    .frame(width: size.width, height: size.height)
                    .allowsHitTesting(false)
            }
            if camera.showLevel {
                HorizonLevelOverlay(monitor: levelMonitor)
                    .frame(width: size.width, height: size.height)
            }
            if camera.countdownRemaining > 0 {
                Text("\(camera.countdownRemaining)")
                    .font(.system(size: 88, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.65), radius: 10)
                    .allowsHitTesting(false)
                    .transition(.scale.combined(with: .opacity))
            }
            if shutterFlashOpacity > 0.001 {
                Color.black
                    .frame(width: size.width, height: size.height)
                    .opacity(shutterFlashOpacity)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    // MARK: - 竖屏悬浮层

    private func portraitOverlay(size: CGSize, insets: EdgeInsets) -> some View {
        let contentWidth = size.width - 24
        return VStack(spacing: 8) {
            topRow(width: contentWidth)
            statusBanner
            if camera.showHistogram && !camera.histogram.isEmpty {
                HStack {
                    HistogramView(bins: camera.histogram,
              shadowClipRatio: camera.shadowClipRatio,
              highlightClipRatio: camera.highlightClipRatio)
                    Spacer(minLength: 0)
                }
                .frame(width: contentWidth)
            }
            Spacer(minLength: 0)
            if showSettings {
                settingsPanel(width: contentWidth, maxContentHeight: 168)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if camera.controlMode == .pro {
                if showProPanel {
                    proPanel(width: contentWidth)
                } else {
                    proCollapsedPill
                }
            }
            if camera.controlMode == .auto {
                evRow(width: contentWidth)
            }
            lensRow
            modeRow(width: contentWidth)
            shutterRow(width: contentWidth)
        }
        // size 已是 safeArea 尺寸，顶部只需再留 8pt 呼吸边距，
        // 不要再加 insets.top（会双重计数、把控件压下去）
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(width: size.width, height: size.height)
    }

    // MARK: - 横屏悬浮层：左控制列 + 右快门列

    private func landscapeOverlay(size: CGSize, insets: EdgeInsets) -> some View {
        let shutterColumnWidth: CGFloat = 86
        // size 已扣除左右刘海/Home 条 safeArea，不再重复减 insets
        let leftWidth = size.width - 12 - 8 - shutterColumnWidth - 8
        return HStack(alignment: .center, spacing: 8) {
            VStack(spacing: 4) {
                topRow(width: leftWidth)
                statusBanner
                if camera.showHistogram && !camera.histogram.isEmpty {
                    HStack {
                        HistogramView(bins: camera.histogram,
              shadowClipRatio: camera.shadowClipRatio,
              highlightClipRatio: camera.highlightClipRatio)
                        Spacer(minLength: 0)
                    }
                    .frame(width: leftWidth)
                }
                Spacer(minLength: 0)
                if showSettings {
                    settingsPanel(width: leftWidth, maxContentHeight: 76)
                        .transition(.opacity)
                }
                // 横屏高度有限：设置面板展开时暂隐 Pro/EV，防上下溢出叠压
                if !showSettings {
                    if camera.controlMode == .pro {
                        if showProPanel {
                            proPanel(width: leftWidth, compact: true)
                        } else {
                            proCollapsedPill
                        }
                    }
                    if camera.controlMode == .auto {
                        evRow(width: leftWidth)
                    }
                }
                // 横屏高度有限：展开设置时暂隐镜头/模式行，防上下溢出
                if !showSettings {
                    lensRow
                    modeRow(width: leftWidth)
                }
            }
            .frame(width: leftWidth)
            .frame(maxHeight: size.height - 12)
            .clipped()

            VStack(spacing: 18) {
                thumbnail
                shutterButton
                flipButton
            }
            .frame(width: shutterColumnWidth)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .frame(width: size.width, height: size.height)
    }

    // MARK: - 顶部小图标行：自动/Pro 小胶囊 + 闪光/网格/监看/设置（30pt 圆钮）

    private func topRow(width: CGFloat) -> some View {
        HStack(spacing: 6) {
            controlModeCapsule
            Spacer(minLength: 4)
            if camera.hasFlash && camera.mode == .photo {
                iconButton(systemImage: camera.flash.iconName,
                           isOn: camera.flash != .off) {
                    camera.flash = camera.flash.next
                }
            }
            iconButton(systemImage: "grid", isOn: camera.showGrid) {
                camera.showGrid.toggle()
            }
            iconButton(systemImage: "chart.bar", isOn: camera.showHistogram) {
                camera.showHistogram.toggle()
            }
            iconButton(text: "Z", isOn: camera.showZebra) {
                camera.showZebra.toggle()
            }
            iconButton(systemImage: "scope", isOn: camera.showPeaking) {
                camera.showPeaking.toggle()
            }
            iconButton(systemImage: "slider.horizontal.3", isOn: showSettings) {
                withAnimation(.easeInOut(duration: 0.22)) {
                    showSettings.toggle()
                    // 设置与 Pro 面板互斥：同开占半屏以上（build6 投诉链条）
                    if showSettings { showProPanel = false }
                }
            }
        }
        .frame(width: width, height: 30)
    }

    private var controlModeCapsule: some View {
        HStack(spacing: 0) {
            ForEach(ControlMode.allCases) { mode in
                Button {
                    if mode == .pro && camera.controlMode == .pro {
                        // 已在 Pro 时再点 Pro = 收起/展开手动面板
                        withAnimation(.easeInOut(duration: 0.22)) {
                            showProPanel.toggle()
                        }
                    } else {
                        if mode == .pro { showProPanel = true }
                        camera.setControlMode(mode)
                    }
                } label: {
                    Text(mode.label)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .frame(width: 46, height: 26)
                        .background(camera.controlMode == mode
                                    ? Color.yellow : Color.clear)
                        .foregroundColor(camera.controlMode == mode
                                         ? .black : .white)
                        .clipShape(Capsule())
                }
            }
        }
        .padding(2)
        .background(Color.black.opacity(0.4))
        .clipShape(Capsule())
        .frame(height: 30)
    }

    private func iconButton(systemImage: String? = nil, text: String? = nil,
                            isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .medium))
                } else {
                    Text(text ?? "")
                        .font(.system(size: 14, weight: .bold))
                }
            }
            .frame(width: 30, height: 30)
            .background(Circle().fill(isOn ? Color.yellow
                                           : Color.black.opacity(0.4)))
            .foregroundColor(isOn ? .black : .white)
        }
    }

    // MARK: - 状态横幅：堆栈合成 / 间隔拍摄进度

    @ViewBuilder
    private var statusBanner: some View {
        if camera.isRecording {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 8, height: 8)
                Text(formatDuration(camera.recordingDuration))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(Color.black.opacity(0.55))
            .clipShape(Capsule())
        } else if camera.isExportingVideo {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .accentColor(.yellow)
                Text("正在导出滤镜视频…")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Color.black.opacity(0.55))
            .clipShape(Capsule())
        } else if camera.isStacking {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .accentColor(.yellow)
                Text(camera.stackProgress ?? "合成中…")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Color.black.opacity(0.5))
            .clipShape(Capsule())
        } else if camera.isTimelapse {
            Text("间隔拍摄中 · 已拍 \(camera.timelapseCount) 张")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Color.black.opacity(0.5))
                .clipShape(Capsule())
        } else if camera.selfTimer != .off && camera.mode == .photo && camera.creativeMode == .normal {
            HStack(spacing: 4) {
                Image(systemName: "timer")
                    .font(.system(size: 11, weight: .semibold))
                Text(camera.selfTimer.label)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
            }
            .foregroundColor(.yellow)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Color.black.opacity(0.45))
            .clipShape(Capsule())
        }
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let total = max(0, Int(duration.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    // MARK: - 次级设置面板：格式/Live/滤镜/视频规格/防抖/水平仪/定时/能力画像/导入 LUT
    // 宽度显式 = 传入宽度（屏宽-24），在快门行上方收放，不遮快门。

    private func settingsPanel(width: CGFloat, maxContentHeight: CGFloat) -> some View {
        // 不用 ScrollView：它在 VStack 里只给 maxHeight 时高度会塌成一条空带
        // （build 6 截图顶部空条就是它）。内容行数固定，直接 VStack 自然高度；
        // 横屏高度不够时靠外层暂隐镜头/模式行让位（maxContentHeight 保留兼容签名）。
        let innerWidth = width - 20
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("设置")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
                if let cap = camera.capability {
                    Button {
                        CameraHaptics.selection()
                        showDiagnostics = true
                    } label: {
                        HStack(spacing: 3) {
                            Text(cap.tier.rawValue)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                            Image(systemName: "info.circle")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundColor(.yellow)
                        .padding(.horizontal, 7)
                        .frame(height: 20)
                        .background(Color.white.opacity(0.14))
                        .clipShape(Capsule())
                    }
                }
                Spacer(minLength: 0)
                Button {
                    withAnimation(.easeInOut(duration: 0.22)) { showSettings = false }
                } label: {
                    HStack(spacing: 2) {
                        Text("收起")
                            .font(.system(size: 12, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundColor(.yellow)
                    .frame(height: 24)
                    .contentShape(Rectangle())
                }
            }
            .frame(height: 24)

            if camera.mode == .photo {
                if camera.creativeMode == .timelapse {
                    timelapseRow(width: innerWidth)
                }
                formatRow(width: innerWidth)
            } else {
                videoRows(width: innerWidth)
            }
            filterRow(width: innerWidth)
            utilityRow(width: innerWidth)
        }
        .frame(width: innerWidth)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.58))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .simultaneousGesture(panelSwipeDown { showSettings = false })
    }

    /// 辅助开关行：水平仪 + 定时自拍（放设置面板防顶部图标溢出小屏）
    private func utilityRow(width: CGFloat) -> some View {
        chipScroll(width: width) {
            chip("水平仪", selected: camera.showLevel) {
                CameraHaptics.selection()
                camera.showLevel.toggle()
            }
            if camera.mode == .photo && camera.creativeMode == .normal {
                ForEach(SelfTimerOption.allCases) { option in
                    chip("定时·\(option.label)", selected: camera.selfTimer == option) {
                        CameraHaptics.selection()
                        camera.selfTimer = option
                    }
                }
            }
        }
    }

    /// 面板标题行：标题 + 明确的「收起」入口（build 6 面板无收起入口被投诉）
    private func panelHeader(title: String, collapse: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.85))
            Spacer(minLength: 0)
            Button(action: collapse) {
                HStack(spacing: 2) {
                    Text("收起")
                        .font(.system(size: 12, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundColor(.yellow)
                .frame(height: 24)
                .contentShape(Rectangle())
            }
        }
        .frame(height: 24)
    }

    /// 面板上下滑收起（与滑杆横拖不冲突：只认竖直位移占优的拖动）
    private func panelSwipeDown(collapse: @escaping () -> Void) -> some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { drag in
                if drag.translation.height > 32,
                   drag.translation.height > abs(drag.translation.width) {
                    withAnimation(.easeInOut(duration: 0.22)) { collapse() }
                }
            }
    }

    /// Pro 面板收起后的小胶囊，点按重新展开
    private var proCollapsedPill: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.22)) {
                showProPanel = true
                showSettings = false
            }
        } label: {
            HStack(spacing: 4) {
                Text("Pro 手动")
                    .font(.system(size: 12, weight: .semibold))
                Image(systemName: "chevron.up")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Color.black.opacity(0.45))
            .clipShape(Capsule())
        }
    }

    // MARK: - 通用小 chip（高 30、字 13）与横滚行（宽度钉死）

    private func chip(_ title: String, selected: Bool, disabled: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(selected ? Color.yellow : Color.white.opacity(0.14))
                .foregroundColor(selected ? .black : .white)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(
                    Color.white.opacity(selected ? 0 : 0.35), lineWidth: 1))
                .opacity(disabled ? 0.35 : 1)
        }
        .disabled(disabled)
    }

    private func chipScroll<Content: View>(width: CGFloat,
                                           @ViewBuilder content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                content()
            }
            .padding(.horizontal, 1)
        }
        .frame(width: width, height: 32)
    }

    // MARK: - 照片格式 / Live Photo（Live 用 chip 开关，不用巨型 Toggle）

    private func formatRow(width: CGFloat) -> some View {
        chipScroll(width: width) {
            ForEach(PhotoFormatOption.allCases) { format in
                let needsRaw = format != .heif
                chip(
                    needsRaw && !camera.rawAvailable
                        ? "\(format.label) 不支持" : format.label,
                    selected: camera.photoFormat == format,
                    disabled: needsRaw && !camera.rawAvailable
                ) {
                    camera.setPhotoFormat(format)
                }
            }
            if camera.livePhotoAvailable {
                chip("Live", selected: camera.livePhotoEnabled) {
                    camera.setLivePhoto(!camera.livePhotoEnabled)
                }
            }
        }
    }

    // MARK: - 视频规格 / 防抖 / 180° 快门

    private func videoRows(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            chipScroll(width: width) {
                ForEach(camera.availableVideoSpecs) { spec in
                    chip(spec.label, selected: camera.videoSpec == spec) {
                        camera.setVideoSpec(spec)
                    }
                }
            }
            chipScroll(width: width) {
                ForEach(StabilizationOption.allCases) { option in
                    chip("防抖·\(option.label)",
                         selected: camera.stabilization == option) {
                        camera.setStabilization(option)
                    }
                }
                if camera.controlMode == .pro {
                    chip("180°快门", selected: camera.is180Shutter) {
                        camera.apply180Shutter()
                    }
                }
            }
        }
        .frame(width: width)
    }

    // MARK: - 滤镜条：内置滤镜 + 导入的 .cube LUT（长按自定义 LUT 可删除）

    private func filterRow(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollViewReader { proxy in
                chipScroll(width: width) {
                    // 导入 LUT 放行首：35 个 chip 时放末尾根本够不到
                    chip("导入 LUT", selected: false) {
                        showLUTImporter = true
                    }
                    ForEach(PhotoFilter.allCases) { filter in
                        chip(filter.label,
                             selected: camera.customLUT == nil && camera.filter == filter) {
                            camera.setFilter(filter, lut: nil)
                        }
                        .id(filter.id)
                    }
                    ForEach(camera.availableLUTs) { lut in
                        chip(lut.name, selected: camera.customLUT?.id == lut.id) {
                            camera.setFilter(.none, lut: lut)
                        }
                        .id("lut-\(lut.id)")
                        .contextMenu {
                            Button(role: .destructive) {
                                camera.deleteLUT(lut)
                            } label: {
                                Label("删除 LUT", systemImage: "trash")
                            }
                        }
                    }
                }
                .onAppear {
                    if let lut = camera.customLUT {
                        proxy.scrollTo("lut-\(lut.id)", anchor: .center)
                    } else {
                        proxy.scrollTo(camera.filter.id, anchor: .center)
                    }
                }
            }
            if camera.filter != .none || camera.customLUT != nil {
                filterIntensityRow(width: width)
            }
        }
    }

    private func filterIntensityRow(width: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text("强度")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.9))
                .frame(width: 30, alignment: .leading)
            ThinSlider(
                value: Binding(
                    get: { Double(camera.filterIntensity) },
                    set: { camera.setFilterIntensity(Float($0)) }
                ),
                range: 0...1,
                step: 0.05
            )
            Text("\(Int((camera.filterIntensity * 100).rounded()))%")
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.yellow)
                .frame(width: 36, alignment: .trailing)
        }
        .frame(width: width, height: 24)
    }

    // MARK: - 间隔秒数（小 +/- 钮，不用巨型 Stepper）

    private func timelapseRow(width: CGFloat) -> some View {
        HStack(spacing: 10) {
            Text("间隔")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
            smallRoundButton(systemImage: "minus") {
                camera.timelapseInterval = max(0.5, camera.timelapseInterval - 0.5)
            }
            Text(String(format: "%.1f 秒", camera.timelapseInterval))
                .font(.system(size: 13))
                .foregroundColor(.white)
                .frame(width: 52)
            smallRoundButton(systemImage: "plus") {
                camera.timelapseInterval = min(10, camera.timelapseInterval + 0.5)
            }
            Spacer(minLength: 0)
        }
        .frame(width: width, height: 30)
    }

    private func smallRoundButton(systemImage: String,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .bold))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white.opacity(0.16)))
                .foregroundColor(.white)
        }
    }

    // MARK: - 镜头小胶囊（高 28，居中；只有硬件真的有多颗后置镜头时才出现）

    @ViewBuilder
    private var lensRow: some View {
        HStack(spacing: 6) {
            if !camera.isFront, let cap = camera.capability, cap.backLenses.count > 1 {
                HStack(spacing: 2) {
                    ForEach(cap.backLenses) { lens in
                        Button {
                            camera.selectLens(lens)
                        } label: {
                            Text(lens.label)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .frame(minWidth: 40)
                                .frame(height: 24)
                                .background(
                                    Capsule().fill(
                                        camera.currentLensID == lens.id
                                            ? Color.yellow : Color.clear))
                                .foregroundColor(
                                    camera.currentLensID == lens.id ? .black : .white)
                        }
                    }
                }
                .padding(2)
                .background(Color.black.opacity(0.4))
                .clipShape(Capsule())
                .frame(height: 28)
            }
            if camera.zoomFactor > 1.05 {
                Text(String(format: "%.1f×", camera.zoomFactor))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(.yellow)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Color.black.opacity(0.45))
                    .clipShape(Capsule())
            }
        }
    }

    // MARK: - 模式小字横滚（iOS 相机式，选中黄色；录像与创意模式同行）

    private func modeRow(width: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                modeItem("录像", selected: camera.mode == .video) {
                    camera.setMode(.video)
                }
                modeItem("照片", selected: camera.mode == .photo
                         && camera.creativeMode == .normal) {
                    camera.setMode(.photo)
                    camera.setCreativeMode(.normal)
                }
                ForEach(CreativeMode.allCases.filter { $0 != .normal }) { mode in
                    modeItem(mode.label, selected: camera.mode == .photo
                             && camera.creativeMode == mode) {
                        camera.setMode(.photo)
                        camera.setCreativeMode(mode)
                    }
                }
            }
            .padding(.horizontal, 8)
            .frame(minWidth: width, alignment: .center)
            .frame(height: 28)
        }
        .frame(width: width, height: 28)
    }

    private func modeItem(_ title: String, selected: Bool,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundColor(selected ? .yellow : .white)
                .shadow(color: .black.opacity(0.6), radius: 2, x: 0, y: 1)
                .frame(height: 28)
        }
    }

    // MARK: - 曝光补偿细条（仅 Auto，高 24；Pro 用手动参数 + 测光表）

    private func evRow(width: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text("EV")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 24, alignment: .leading)
            ThinSlider(
                value: Binding(
                    get: { Double(camera.exposureBias) },
                    set: { camera.setExposureBias(Float($0)) }
                ),
                range: Double(camera.biasRange.lowerBound)
                    ... Double(camera.biasRange.upperBound),
                step: 0.1
            )
            Text(String(format: "%+.1f", camera.exposureBias))
                .font(.system(size: 12))
                .foregroundColor(.white)
                .frame(width: 36, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(width: width, height: 32)
        .background(Color.black.opacity(0.4))
        .clipShape(Capsule())
    }

    // MARK: - Pro 面板：5 行细滑杆（行高 36）+ 锁定 + 测光表，宽度钉死

    private func proPanel(width: CGFloat, compact: Bool = false) -> some View {
        VStack(spacing: 2) {
            panelHeader(title: "Pro 手动") {
                withAnimation(.easeInOut(duration: 0.22)) { showProPanel = false }
            }
            sliderRow(
                title: "ISO",
                valueText: "\(Int(camera.manualISO.rounded()))",
                binding: isoBinding,
                range: isoLogRange,
                rowHeight: compact ? 30 : 36,
                disabled: !isoRangeValid
            )
            sliderRow(
                title: "快门",
                valueText: shutterText(Double(camera.shutterSeconds)),
                binding: shutterBinding,
                range: shutterLogRange,
                rowHeight: compact ? 30 : 36,
                disabled: !shutterRangeValid
            )
            sliderRow(
                title: "对焦",
                valueText: camera.manualFocusSupported
                    ? String(format: "%.2f", camera.focusPosition)
                    : "固定对焦",
                binding: focusBinding,
                range: 0...1,
                rowHeight: compact ? 30 : 36,
                disabled: !camera.manualFocusSupported
            )
            sliderRow(
                title: "色温",
                valueText: "\(Int(camera.wbTemperature.rounded()))K",
                binding: wbTemperatureBinding,
                range: 2000...10000,
                step: 50,
                rowHeight: compact ? 30 : 36
            )
            sliderRow(
                title: "Tint",
                valueText: String(format: "%+.0f", camera.wbTint),
                binding: wbTintBinding,
                range: -50...50,
                step: 1,
                rowHeight: compact ? 30 : 36
            )
            HStack(spacing: 8) {
                chip("AE 锁", selected: camera.aeLocked) { camera.toggleAELock() }
                chip("AF 锁", selected: camera.afLocked) { camera.toggleAFLock() }
                chip("AWB 锁", selected: camera.awbLocked) { camera.toggleAWBLock() }
                Spacer(minLength: 0)
            }
            .frame(height: 32)
            HStack(spacing: 12) {
                Text("测光 \(String(format: "%+.1f", camera.meterOffset)) EV")
                Text("当前 ISO \(Int(camera.currentISO.rounded()))")
                Text("快门 \(shutterText(Double(camera.currentShutter)))")
                Spacer(minLength: 0)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.yellow)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(height: 18)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(width: width)
        .background(Color.black.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .simultaneousGesture(panelSwipeDown { showProPanel = false })
    }

    private func sliderRow(title: String, valueText: String,
                           binding: Binding<Double>,
                           range: ClosedRange<Double>,
                           step: Double? = nil,
                           rowHeight: CGFloat = 36,
                           disabled: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .frame(width: 40, alignment: .leading)
            ThinSlider(value: binding, range: range, step: step)
                .disabled(disabled)
                .opacity(disabled ? 0.35 : 1)
            Text(valueText)
                .font(.system(size: 12))
                .foregroundColor(.white)
                .lineLimit(1)
                .frame(width: 58, alignment: .trailing)
        }
        .frame(height: rowHeight)
    }

    // 对数映射：滑杆位置 = ln(值)，拖动时 exp 还原；range 非法时回退到安全区间并禁用滑杆
    private var isoRangeValid: Bool {
        camera.isoRange.lowerBound > 0
            && camera.isoRange.upperBound > camera.isoRange.lowerBound
    }

    private var isoLogRange: ClosedRange<Double> {
        guard isoRangeValid else { return log(25.0)...log(3200.0) }
        return log(Double(camera.isoRange.lowerBound))
            ... log(Double(camera.isoRange.upperBound))
    }

    private var isoBinding: Binding<Double> {
        Binding(
            get: { clamp(log(max(Double(camera.manualISO), 1)), to: isoLogRange) },
            set: { camera.setManualISO(Float(exp($0))) }
        )
    }

    private var shutterRangeValid: Bool {
        camera.shutterRange.lowerBound > 0
            && camera.shutterRange.upperBound > camera.shutterRange.lowerBound
    }

    private var shutterLogRange: ClosedRange<Double> {
        guard shutterRangeValid else { return log(1.0 / 8000.0)...log(1.0) }
        return log(Double(camera.shutterRange.lowerBound))
            ... log(Double(camera.shutterRange.upperBound))
    }

    private var shutterBinding: Binding<Double> {
        Binding(
            get: {
                clamp(log(max(Double(camera.shutterSeconds), 0.00001)),
                      to: shutterLogRange)
            },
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
            set: { camera.setWhiteBalance(temperature: camera.wbTemperature,
                                          tint: Float($0)) }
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

    // MARK: - 快门行：缩略图 44 / 快门 68 / 翻转 44（iOS 相机尺寸）

    private func shutterRow(width: CGFloat) -> some View {
        HStack {
            thumbnail
            Spacer(minLength: 0)
            shutterButton
            Spacer(minLength: 0)
            flipButton
        }
        .padding(.horizontal, 12)
        .frame(width: width, height: 72)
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
                    ZStack {
                        Color.white.opacity(0.15)
                        Image(systemName: "photo.on.rectangle")
                            .font(.system(size: 16))
                            .foregroundColor(.white.opacity(0.7))
                    }
                }
            }
            .frame(width: 44, height: 44)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.7), lineWidth: 1))
        }
        .disabled(camera.recentItems.isEmpty)
    }

    private var flipButton: some View {
        Button {
            camera.switchCamera()
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath.camera")
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(.white)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.black.opacity(0.35)))
        }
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
                    .stroke(Color.white, lineWidth: 3)
                    .frame(width: 68, height: 68)
                if camera.mode == .video {
                    RoundedRectangle(cornerRadius: camera.isRecording ? 5 : 26)
                        .fill(Color.red)
                        .frame(width: camera.isRecording ? 26 : 54,
                               height: camera.isRecording ? 26 : 54)
                } else if (isTimelapseMode && camera.isTimelapse) || camera.countdownRemaining > 0 {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(camera.countdownRemaining > 0 ? Color.yellow : Color.red)
                        .frame(width: 26, height: 26)
                } else {
                    Circle()
                        .fill(isTimelapseMode ? Color.yellow : Color.white)
                        .frame(width: 56, height: 56)
                }
            }
            .frame(width: 68, height: 68)
            .animation(.easeInOut(duration: 0.14), value: camera.isRecording)
        }
        .disabled(camera.isStacking || camera.isExportingVideo)
        .opacity((camera.isStacking || camera.isExportingVideo) ? 0.4 : 1)
    }

    // MARK: - 能力画像与诊断弹层

    private var diagnosticsSheet: some View {
        NavigationStack {
            List {
                if let cap = camera.capability {
                    Section("硬件能力画像（\(cap.tier.rawValue)）") {
                        ForEach(Array(cap.summaryLines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 13))
                        }
                    }
                }
                Section("实时诊断信息") {
                    ForEach(Array(camera.diagnosticsLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 12, design: .monospaced))
                    }
                }
            }
            .navigationTitle("设备能力与诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("刷新") { camera.refreshDiagnostics() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { showDiagnostics = false }
                }
            }
            .onAppear { camera.refreshDiagnostics() }
        }
        .preferredColorScheme(.dark)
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

/// 细滑杆：轨道 4pt、滑块头 16pt，替代系统 Slider 的巨型滑块头。
/// 拖动按 x 比例换算值，step 非空时吸附到步进。
struct ThinSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let fraction = fractionOfValue
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.3))
                    .frame(width: width, height: 4)
                Capsule()
                    .fill(Color.yellow)
                    .frame(width: max(4, width * fraction), height: 4)
                Circle()
                    .fill(Color.white)
                    .frame(width: 16, height: 16)
                    .shadow(color: .black.opacity(0.4), radius: 2, x: 0, y: 1)
                    .offset(x: min(max(0, width * fraction - 8), width - 16))
            }
            .frame(width: width, height: 32)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let f = min(max(drag.location.x / width, 0), 1)
                        var newValue = range.lowerBound
                            + f * (range.upperBound - range.lowerBound)
                        if let step, step > 0 {
                            newValue = (newValue / step).rounded() * step
                        }
                        value = min(max(newValue, range.lowerBound),
                                    range.upperBound)
                    }
            )
        }
        .frame(height: 32)
    }

    private var fractionOfValue: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        let f = (value - range.lowerBound) / span
        return CGFloat(min(max(f, 0), 1))
    }
}
