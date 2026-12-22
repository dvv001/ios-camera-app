import SwiftUI
import AVFoundation
import UIKit

/// 实时预览 —— 把 AVCaptureVideoPreviewLayer 桥接进 SwiftUI。
/// 点按手势在图层内换算成设备坐标（0...1），交给 CameraManager 做对焦/测光。
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    var orientation: AVCaptureVideoOrientation = .portrait
    /// (devicePoint, layerPoint)：layerPoint 供 UI 画对焦框
    var onTapDevicePoint: (CGPoint, CGPoint) -> Void

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        view.addGestureRecognizer(tap)
        return view
    }

    /// 尺寸完全听 SwiftUI 的 frame 提案，不让预览层自带固有尺寸撑大布局。
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PreviewView,
                      context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        // 刷新回调闭包：否则 coordinator 持有首次捕获的 @State 旧值，
        // 点预览收面板等逻辑会拿到过期状态失效
        context.coordinator.onTap = onTapDevicePoint
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
        if let connection = uiView.previewLayer.connection,
           connection.isVideoOrientationSupported,
           connection.videoOrientation != orientation {
            connection.videoOrientation = orientation
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTapDevicePoint)
    }

    final class Coordinator: NSObject {
        var onTap: (CGPoint, CGPoint) -> Void
        init(onTap: @escaping (CGPoint, CGPoint) -> Void) { self.onTap = onTap }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view as? PreviewView else { return }
            let layerPoint = recognizer.location(in: view)
            let devicePoint = view.previewLayer.captureDevicePointConverted(fromLayerPoint: layerPoint)
            onTap(devicePoint, layerPoint)
        }
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }
    }
}

/// 三分法网格线
struct GridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            Path { path in
                let w = geo.size.width
                let h = geo.size.height
                for i in 1...2 {
                    let x = w * CGFloat(i) / 3
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: h))
                    let y = h * CGFloat(i) / 3
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: w, y: y))
                }
            }
            .stroke(Color.white.opacity(0.42), lineWidth: 0.75)
        }
    }
}

/// 动画对焦框 —— 弹性缩小落位，带四边短刻度（贴近原生相机手感）。
struct FocusReticleView: View {
    let point: CGPoint
    @State private var appeared = false

    var body: some View {
        ZStack {
            Rectangle()
                .stroke(Color.yellow, lineWidth: 1.5)
                .frame(width: 68, height: 68)
            // 四边向内短刻度
            Path { p in
                let half: CGFloat = 34
                let tick: CGFloat = 5
                p.move(to: CGPoint(x: half, y: 0)); p.addLine(to: CGPoint(x: half, y: tick))
                p.move(to: CGPoint(x: half, y: 68)); p.addLine(to: CGPoint(x: half, y: 68 - tick))
                p.move(to: CGPoint(x: 0, y: half)); p.addLine(to: CGPoint(x: tick, y: half))
                p.move(to: CGPoint(x: 68, y: half)); p.addLine(to: CGPoint(x: 68 - tick, y: half))
            }
            .stroke(Color.yellow, lineWidth: 1.2)
            .frame(width: 68, height: 68)
        }
        .scaleEffect(appeared ? 1.0 : 1.35)
        .opacity(appeared ? 0.95 : 0.4)
        .position(point)
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.7)) {
                appeared = true
            }
        }
    }
}

/// 电子水平仪 —— 独立订阅 HorizonLevelMonitor，避免 30Hz 传感器更新拖累主界面重绘。
struct HorizonLevelOverlay: View {
    @ObservedObject var monitor: HorizonLevelMonitor

    var body: some View {
        if !monitor.isFlat {
            let color: Color = monitor.isLevel ? .yellow : .white.opacity(0.7)
            let degrees = monitor.rollRadians * 180.0 / .pi
            ZStack {
                // 中央水平基准短刻线
                HStack(spacing: 44) {
                    Rectangle().fill(color.opacity(0.85)).frame(width: 24, height: 1.5)
                    Rectangle().fill(color.opacity(0.85)).frame(width: 24, height: 1.5)
                }
                // 随手机横滚旋转的水平线
                Rectangle()
                    .fill(color)
                    .frame(width: monitor.isLevel ? 140 : 112, height: monitor.isLevel ? 2.0 : 1.5)
                    .rotationEffect(.radians(-monitor.rollRadians))
                    .shadow(color: .black.opacity(0.5), radius: 1.5)
                if abs(degrees) >= 0.5 && !monitor.isLevel {
                    Text(String(format: "%.0f°", abs(degrees)))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.85))
                        .shadow(color: .black.opacity(0.6), radius: 1.5)
                        .offset(y: -16)
                }
            }
            .animation(.easeOut(duration: 0.08), value: monitor.isLevel)
            .allowsHitTesting(false)
        }
    }
}

/// 全屏叠加图：滤镜预览 / zebra / peaking 共用。
/// 尺寸显式钉死为传入的整屏 size 并 clipped——scaledToFill 若只给
/// maxWidth/maxHeight .infinity，图片固有宽高比会把父 ZStack 撑出
/// 屏幕（build 5 控件右切、预览上下黑边的根因）。
/// 不拦截触摸，点按对焦与双指变焦仍落到下面的预览层。
struct OverlayImageView: View {
    let image: UIImage
    var opacity: Double = 1
    let size: CGSize

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipped()
            .opacity(opacity)
            .allowsHitTesting(false)
    }
}

/// 小直方图：bins（通常 64 个）按最大值归一化绘制，并在左右顶角提示死黑/过曝裁切。
struct HistogramView: View {
    let bins: [Float]
    var shadowClipRatio: Float = 0
    var highlightClipRatio: Float = 0

    var body: some View {
        VStack(spacing: 2) {
            Canvas { context, size in
                guard !bins.isEmpty else { return }
                let peak = max(bins.max() ?? 0, 0.0001)
                let barWidth = size.width / CGFloat(bins.count)
                for (index, value) in bins.enumerated() {
                    let fraction = CGFloat(max(0, min(value / peak, 1)))
                    let height = max(1, fraction * size.height)
                    let rect = CGRect(
                        x: CGFloat(index) * barWidth,
                        y: size.height - height,
                        width: max(1, barWidth - 0.5),
                        height: height
                    )
                    let barColor: Color
                    if index == bins.count - 1 && highlightClipRatio > 0.015 {
                        barColor = .red.opacity(0.95)
                    } else if index == 0 && shadowClipRatio > 0.015 {
                        barColor = .cyan.opacity(0.9)
                    } else {
                        barColor = .white.opacity(0.86)
                    }
                    context.fill(Path(rect), with: .color(barColor))
                }
            }
            .frame(width: 96, height: 36)

            // 过曝/欠曝指示条
            HStack {
                Circle()
                    .fill(shadowClipRatio > 0.015 ? Color.cyan : Color.white.opacity(0.18))
                    .frame(width: 4, height: 4)
                Spacer(minLength: 0)
                Circle()
                    .fill(highlightClipRatio > 0.015 ? Color.red : Color.white.opacity(0.18))
                    .frame(width: 4, height: 4)
            }
            .frame(width: 92, height: 4)
        }
        .padding(4)
        .background(Color.black.opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .allowsHitTesting(false)
    }
}
