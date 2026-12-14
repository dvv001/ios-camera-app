import SpriteKit

final class MenuScene: SKScene {
    private var difficultyEasy = UserDefaults.standard.bool(forKey: "difficultyEasy")
    private var overlay: SKNode?

    override func didMove(to view: SKView) {
        backgroundColor = .white
        addPaperBackground()
        AudioManager.shared.playMusic("music-title")

        let logoTex = Tex("menu-logo", frames: 2)
        let logo = logoTex.node()
        logo.position = CGPoint(x: 240, y: ppY(60 + 73))
        logo.zPosition = 200
        addChild(logo)
        logoTex.animate(logo, fps: 4)

        let diverOpenTex = Tex("menu-skydiver-open", frames: 2)
        let diverOpen = diverOpenTex.node()
        diverOpen.position = CGPoint(x: 70, y: ppY(400))
        addChild(diverOpen)
        diverOpenTex.animate(diverOpen, fps: 4)

        let diverClosedTex = Tex("menu-skydiver-closed", frames: 2)
        let diverClosed = diverClosedTex.node()
        diverClosed.position = CGPoint(x: 410, y: ppY(300))
        addChild(diverClosed)
        diverClosedTex.animate(diverClosed, fps: 4)

        let sharkTex = Tex("menu-shark", frames: 2)
        let shark = sharkTex.node()
        shark.position = CGPoint(x: 80, y: ppY(710))
        shark.name = "menuShark"
        addChild(shark)
        sharkTex.animate(shark, fps: 4)

        let waterTex = Tex("water", frames: 2)
        let water = waterTex.node()
        water.anchorPoint = CGPoint(x: 0, y: 1)
        water.position = CGPoint(x: -120, y: ppY(726))
        water.zPosition = 20
        addChild(water)
        waterTex.animate(water, fps: 12)
        water.run(.repeatForever(.sequence([
            .moveBy(x: 120, y: 0, duration: 3),
            .moveBy(x: -120, y: 0, duration: 3)
        ])))

        let best = max(UserDefaults.standard.integer(forKey: "bestScoreEasy"),
                       UserDefaults.standard.integer(forKey: "bestScoreNormal"))
        if best > 0 {
            let label = SKLabelNode(fontNamed: "ChalkboardSE-Bold")
            label.text = "BEST \(best)"
            label.fontSize = 24
            label.fontColor = .darkGray
            label.position = CGPoint(x: 240, y: ppY(245))
            addChild(label)
        }

        addButton("NEW GAME", name: "newGame", y: 330)
        addButton(difficultyEasy ? "DIFFICULTY: EASY" : "DIFFICULTY: NORMAL",
                  name: "difficulty", y: 420)
        addButton("HOW TO PLAY", name: "help", y: 510)
        addButton("OPTIONS", name: "options", y: 600)
    }

    private func addButton(_ title: String, name: String, y: CGFloat) {
        let tex = Tex("button-356", frames: 2)
        let button = tex.node()
        button.name = name
        button.position = CGPoint(x: 240, y: ppY(y))
        button.zPosition = 100
        addChild(button)
        tex.animate(button, fps: 4)
        let label = SKLabelNode(fontNamed: "ChalkboardSE-Bold")
        label.text = title
        label.fontSize = 30
        label.fontColor = .black
        label.verticalAlignmentMode = .center
        label.name = name
        label.position = button.position
        label.zPosition = 101
        addChild(label)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let location = touch.location(in: self)
        if overlay != nil {
            for node in nodes(at: location) {
                if node.name == "toggleMusic" {
                    AudioManager.shared.musicOn.toggle()
                    if AudioManager.shared.musicOn { AudioManager.shared.playMusic("music-title") }
                    overlay?.removeFromParent(); overlay = nil; showOptions(); return
                }
                if node.name == "toggleSound" {
                    AudioManager.shared.soundOn.toggle()
                    overlay?.removeFromParent(); overlay = nil; showOptions(); return
                }
            }
            overlay?.removeFromParent()
            overlay = nil
            return
        }
        for node in nodes(at: location) {
            guard let name = node.name else { continue }
            switch name {
            case "newGame":
                AudioManager.shared.playSfx("sfx-scribble")
                let scene = GameScene(size: size, easy: difficultyEasy)
                scene.scaleMode = .aspectFit
                view?.presentScene(scene, transition: .fade(withDuration: 0.3))
                return
            case "difficulty":
                AudioManager.shared.playSfx("sfx-scribble")
                difficultyEasy.toggle()
                UserDefaults.standard.set(difficultyEasy, forKey: "difficultyEasy")
                removeAllChildren()
                didMove(to: view!)
                return
            case "help":
                AudioManager.shared.playSfx("sfx-scribble")
                showOverlay(title: "HOW TO PLAY", lines: [
                    "Tap a parachutist to open the parachute.",
                    "Swipe anywhere to draw the wind and",
                    "steer open parachutes into the boat.",
                    "",
                    "Tap helicopter / UFO 5x (easy 3x)",
                    "to destroy them. Beware the cloud!",
                    "",
                    "Catch the stork for an extra life,",
                    "the flying fish for bonus points,",
                    "and tap the Doodler as often as you can.",
                    "",
                    "Late opening (low) + safe landing = RISK bonus.",
                    "Tap anywhere to close."
                ])
                return
            case "options":
                AudioManager.shared.playSfx("sfx-scribble")
                showOptions()
                return
            case "menuShark":
                AudioManager.shared.playSfx("sfx-hit1")
                return
            default:
                continue
            }
        }
    }

    private func showOverlay(title: String, lines: [String]) {
        let node = SKNode()
        node.zPosition = 400
        let dim = SKSpriteNode(color: UIColor(white: 1, alpha: 0.92),
                               size: CGSize(width: 480, height: 800))
        dim.position = CGPoint(x: 240, y: 400)
        node.addChild(dim)
        let titleLabel = SKLabelNode(fontNamed: "ChalkboardSE-Bold")
        titleLabel.text = title
        titleLabel.fontSize = 40
        titleLabel.fontColor = .black
        titleLabel.position = CGPoint(x: 240, y: ppY(150))
        node.addChild(titleLabel)
        for (i, line) in lines.enumerated() {
            let label = SKLabelNode(fontNamed: "ChalkboardSE-Regular")
            label.text = line
            label.fontSize = 21
            label.fontColor = .darkGray
            label.position = CGPoint(x: 240, y: ppY(220 + CGFloat(i) * 34))
            node.addChild(label)
        }
        addChild(node)
        overlay = node
    }

    private func showOptions() {
        let music = AudioManager.shared.musicOn ? "ON" : "OFF"
        let sound = AudioManager.shared.soundOn ? "ON" : "OFF"
        showOverlay(title: "OPTIONS", lines: [
            "Music: \(music)   Sound FX: \(sound)",
            "",
            "Tap the lines below to toggle:",
            "",
            "[ MUSIC \(music) ]",
            "",
            "[ SOUND \(sound) ]",
            "",
            "Tap anywhere else to close."
        ])
        // 覆盖层点击处理在 touchesEnded 里统一关闭；开关用独立热区节点
        guard let node = overlay else { return }
        for (name, y) in [("toggleMusic", CGFloat(220 + 4 * 34)),
                          ("toggleSound", CGFloat(220 + 6 * 34))] {
            let hot = SKSpriteNode(color: .clear, size: CGSize(width: 300, height: 44))
            hot.name = name
            hot.position = CGPoint(x: 240, y: ppY(y) + 8)
            hot.zPosition = 401
            node.addChild(hot)
        }
    }
}
