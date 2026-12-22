import CoreMotion
import UIKit

/// 原生触觉反馈封装 —— 统一管理 UIKit FeedbackGenerator。
enum CameraHaptics {
    private static let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private static let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let notificationGenerator = UINotificationFeedbackGenerator()

    static func shutter() {
        mediumImpact.prepare()
        mediumImpact.impactOccurred()
    }

    static func tick() {
        lightImpact.prepare()
        lightImpact.impactOccurred(intensity: 0.7)
    }

    static func selection() {
        selectionGenerator.prepare()
        selectionGenerator.selectionChanged()
    }

    static func levelSnap() {
        lightImpact.prepare()
        lightImpact.impactOccurred(intensity: 0.55)
    }

    static func success() {
        notificationGenerator.prepare()
        notificationGenerator.notificationOccurred(.success)
    }

    static func warning() {
        notificationGenerator.prepare()
        notificationGenerator.notificationOccurred(.warning)
    }
}

/// 独立水平仪监听器 —— 单独作为 ObservableObject 供水平仪视图订阅，
/// 避免 30Hz 传感器回调触发整个 ContentView 重绘。
final class HorizonLevelMonitor: ObservableObject {
    @Published private(set) var rollRadians: Double = 0
    @Published private(set) var isLevel: Bool = false
    @Published private(set) var isFlat: Bool = false

    private let motionManager = CMMotionManager()
    private var wasLevel = false
    private let levelThresholdRadians = 1.0 * .pi / 180.0
    private var running = false

    func start() {
        guard !running, motionManager.isDeviceMotionAvailable else { return }
        running = true
        motionManager.deviceMotionUpdateInterval = 1.0 / 30.0
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self = self, let gravity = motion?.gravity else { return }
            // 设备平放（朝天/朝地）时横滚角不稳定，隐藏水平线
            let flat = abs(gravity.z) > 0.88
            if self.isFlat != flat { self.isFlat = flat }
            guard !flat else {
                if self.isLevel { self.isLevel = false }
                self.wasLevel = false
                return
            }

            // 根据重力方向计算相对于最近水平面（0 / ±90° / 180°）的偏差角
            let rawAngle = atan2(gravity.x, -gravity.y)
            let nearestRightAngle = (rawAngle / (.pi / 2.0)).rounded() * (.pi / 2.0)
            let deviation = rawAngle - nearestRightAngle
            self.rollRadians = deviation

            let nowLevel = abs(deviation) <= self.levelThresholdRadians
            if nowLevel != self.isLevel {
                self.isLevel = nowLevel
            }
            if nowLevel && !self.wasLevel {
                CameraHaptics.levelSnap()
            }
            self.wasLevel = nowLevel
        }
    }

    func stop() {
        guard running else { return }
        running = false
        motionManager.stopDeviceMotionUpdates()
        wasLevel = false
        isLevel = false
    }

    deinit {
        motionManager.stopDeviceMotionUpdates()
    }
}
