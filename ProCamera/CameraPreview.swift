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
            .stroke(Color.white.opacity(0.45), lineWidth: 1)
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

/// 小直方图：bins（通常 64 个）按最大值归一化画竖条。
struct HistogramView: View {
    let bins: [Float]

    var body: some View {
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
                context.fill(Path(rect), with: .color(Color.white.opacity(0.85)))
            }
        }
        .frame(width: 96, height: 40)
        .padding(4)
        .background(Color.black.opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .allowsHitTesting(false)
    }
}
