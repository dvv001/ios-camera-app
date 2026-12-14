import SpriteKit
import UIKit

/// 原 XNA FramesTexture 的等价物：PNG 精灵表按帧数（可多行）切分。
/// 原图 1 像素 = 1 逻辑点（480x800 坐标系），scale 默认 1。
struct Tex {
    let frames: [SKTexture]
    let frameSize: CGSize

    init(_ name: String, frames count: Int = 1, perRow: Int? = nil) {
        let image = EmbeddedAssets.image(name) ?? UIImage()
        let base = SKTexture(image: image)
        base.filteringMode = .linear
        let cols = perRow ?? count
        let rows = Int(ceil(Double(count) / Double(cols)))
        let w = image.size.width / CGFloat(cols)
        let h = image.size.height / CGFloat(rows)
        frameSize = CGSize(width: w, height: h)
        var result: [SKTexture] = []
        for i in 0..<count {
            let col = i % cols
            let row = i / cols
            // SKTexture rect 原点在左下，精灵表行序自上而下，需翻转
            let rect = CGRect(x: CGFloat(col) / CGFloat(cols),
                              y: 1 - CGFloat(row + 1) / CGFloat(rows),
                              width: 1 / CGFloat(cols),
                              height: 1 / CGFloat(rows))
            let t = SKTexture(rect: rect, in: base)
            t.filteringMode = .linear
            result.append(t)
        }
        frames = result
    }

    func node(frame: Int = 0) -> SKSpriteNode {
        let n = SKSpriteNode(texture: frames[min(frame, frames.count - 1)])
        n.size = frameSize
        return n
    }

    /// 循环帧动画（手绘抖动感：原游戏多为 2 帧交替）
    func animate(_ node: SKSpriteNode, fps: Double = 6) {
        guard frames.count > 1 else { return }
        node.removeAction(forKey: "frames")
        node.run(.repeatForever(.animate(with: frames, timePerFrame: 1.0 / fps,
                                         resize: false, restore: false)),
                 withKey: "frames")
    }
}

/// 原游戏坐标：左上原点、y 向下、480x800。SpriteKit 左下原点。
func ppY(_ yFromTop: CGFloat) -> CGFloat { 800 - yFromTop }

extension SKScene {
    func addPaperBackground() {
        let paper = Tex("paper").node()
        paper.size = CGSize(width: 530, height: 850)
        paper.position = CGPoint(x: 240, y: 400)
        paper.zPosition = -100
        addChild(paper)
    }
}
