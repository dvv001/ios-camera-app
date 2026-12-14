import SpriteKit

// Parachute Panic 移植：逻辑参数取自反编译 C#（GameScene.cs / G.cs），
// 坐标沿用原游戏左上原点 480x800，渲染时翻转 y。
struct StageDef {
    var duoShip: Bool
    var bigShip: Bool
    var movingShip: Bool
    var jumperCount: Int
    var closedMin: Int
    var closedMax: Int
    var scoreNext: Int
    var ufo: Bool
    var cloud: Bool
    var helicopter: Bool
    var shortDelay: Bool
    var doodler: Bool
}

enum JumperState { case launching, closed, opening, open, landing, dying, done }

final class Jumper {
    let node = SKSpriteNode()
    var x: CGFloat
    var y: CGFloat
    var state: JumperState = .launching
    var timer: TimeInterval = 0
    var risk = false
    var frantic = false
    var windDir = CGPoint.zero
    var windCoeff: CGFloat = 0
    var windTime: TimeInterval = 0
    var windBoostTime: TimeInterval = 0
    var sharkSummoned = false
    init(x: CGFloat, y: CGFloat) { self.x = x; self.y = y }
}

enum EnemyKind { case helicopter, cloud, ufo, stork, fish, doodler }

final class Enemy {
    let kind: EnemyKind
    let node = SKSpriteNode()
    var x: CGFloat = 0
    var y: CGFloat = 0
    var vx: CGFloat = 0
    var hp: Int = 5
    var timer: TimeInterval = 0
    var phase: Int = 0
    var target: Jumper?
    var loaded = true
    var extraNode: SKSpriteNode?
    init(kind: EnemyKind) { self.kind = kind }
}

final class GameScene: SKScene {
    private let easy: Bool
    private var stages: [StageDef] = []
    private var stageIndex = 0
    private var score = 0
    private var lives = 5
    private var maxLives = 5
    private var bestScore = 0
    private var lastTime: TimeInterval = 0
    private var gameOver = false
    private var pausedGame = false

    private var jumpers: [Jumper] = []
    private var enemies: [Enemy] = []
    private var shipNodes: [(node: SKSpriteNode, smoke: SKSpriteNode)] = []
    private var shipCenters: [CGFloat] = []

    private var planeNode: SKSpriteNode?
    private var planeX: CGFloat = 0
    private var jumpPoints: [CGFloat] = []
    private var closedFlags: [Bool] = []
    private var waveActive = false
    private var waveDelay: TimeInterval = 1.0

    private var enemyTimers: [EnemyKind: TimeInterval] = [:]
    private var warnings: [(kind: EnemyKind, node: SKSpriteNode, time: TimeInterval, fromLeft: Bool)] = []

    private var scoreLabel: SKLabelNode!
    private var livesLabel: SKLabelNode!
    private var stageLabel: SKLabelNode!
    private var overlayNode: SKNode?
    private var touchStart: CGPoint?
    private var touchStartTime: TimeInterval = 0

    // 素材（帧数见原 GameScene.cs:716-773）
    private lazy var texClosed = Tex("skydiver-closed", frames: 2)
    private lazy var texClosedFrantic = Tex("skydiver-closed-frantic", frames: 3)
    private lazy var texOpening = Tex("skydiver-opening", frames: 9)
    private lazy var texOpen = Tex("skydiver-open", frames: 18)
    private lazy var texOpenFrantic = Tex("skydiver-open-frantic", frames: 4)
    private lazy var texLaunch = Tex("skydiver-launch", frames: 3)
    private lazy var texLanding = Tex("skydiver-open-landing", frames: 11)
    private lazy var texShark = Tex("shark", frames: 27, perRow: 7)
    private lazy var texSplash = Tex("splash", frames: 7)
    private lazy var texBlood = Tex("blood", frames: 7)
    private lazy var texWind = Tex("wind", frames: 16, perRow: 8)

    init(size: CGSize, easy: Bool) {
        self.easy = easy
        super.init(size: size)
        stages = easy ? GameScene.easyStages : GameScene.normalStages
        let key = easy ? "maxLivesEasy" : "maxLivesNormal"
        maxLives = max(5, UserDefaults.standard.integer(forKey: key))
        lives = maxLives
        bestScore = UserDefaults.standard.integer(forKey: easy ? "bestScoreEasy" : "bestScoreNormal")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static let normalStages: [StageDef] = [
        .init(duoShip: false, bigShip: true,  movingShip: false, jumperCount: 1, closedMin: 1, closedMax: 1, scoreNext: 1,   ufo: false, cloud: false, helicopter: false, shortDelay: true,  doodler: false),
        .init(duoShip: false, bigShip: true,  movingShip: false, jumperCount: 3, closedMin: 2, closedMax: 2, scoreNext: 4,   ufo: false, cloud: false, helicopter: true,  shortDelay: true,  doodler: false),
        .init(duoShip: true,  bigShip: false, movingShip: false, jumperCount: 3, closedMin: 2, closedMax: 3, scoreNext: 10,  ufo: true,  cloud: false, helicopter: true,  shortDelay: true,  doodler: true),
        .init(duoShip: false, bigShip: true,  movingShip: true,  jumperCount: 3, closedMin: 2, closedMax: 3, scoreNext: 19,  ufo: true,  cloud: true,  helicopter: false, shortDelay: true,  doodler: false),
        .init(duoShip: false, bigShip: true,  movingShip: true,  jumperCount: 3, closedMin: 1, closedMax: 3, scoreNext: 30,  ufo: false, cloud: true,  helicopter: true,  shortDelay: false, doodler: false),
        .init(duoShip: false, bigShip: true,  movingShip: true,  jumperCount: 4, closedMin: 1, closedMax: 3, scoreNext: 45,  ufo: true,  cloud: true,  helicopter: true,  shortDelay: false, doodler: false),
        .init(duoShip: false, bigShip: true,  movingShip: true,  jumperCount: 4, closedMin: 1, closedMax: 3, scoreNext: 65,  ufo: true,  cloud: true,  helicopter: true,  shortDelay: false, doodler: false),
        .init(duoShip: true,  bigShip: false, movingShip: true,  jumperCount: 4, closedMin: 2, closedMax: 3, scoreNext: 90,  ufo: true,  cloud: true,  helicopter: true,  shortDelay: false, doodler: false),
        .init(duoShip: true,  bigShip: false, movingShip: true,  jumperCount: 5, closedMin: 2, closedMax: 4, scoreNext: 120, ufo: true,  cloud: true,  helicopter: true,  shortDelay: false, doodler: false),
        .init(duoShip: false, bigShip: false, movingShip: false, jumperCount: 5, closedMin: 2, closedMax: 5, scoreNext: 150, ufo: true,  cloud: true,  helicopter: true,  shortDelay: false, doodler: true),
        .init(duoShip: false, bigShip: false, movingShip: true,  jumperCount: 5, closedMin: 2, closedMax: 5, scoreNext: -1,  ufo: true,  cloud: true,  helicopter: true,  shortDelay: false, doodler: false)
    ]

    static let easyStages: [StageDef] = [
        .init(duoShip: false, bigShip: true,  movingShip: false, jumperCount: 1, closedMin: 1, closedMax: 1, scoreNext: 1,   ufo: false, cloud: false, helicopter: false, shortDelay: true,  doodler: false),
        .init(duoShip: false, bigShip: true,  movingShip: false, jumperCount: 2, closedMin: 1, closedMax: 1, scoreNext: 4,   ufo: false, cloud: false, helicopter: false, shortDelay: true,  doodler: false),
        .init(duoShip: true,  bigShip: false, movingShip: false, jumperCount: 3, closedMin: 2, closedMax: 2, scoreNext: 10,  ufo: false, cloud: true,  helicopter: false, shortDelay: true,  doodler: true),
        .init(duoShip: false, bigShip: true,  movingShip: true,  jumperCount: 3, closedMin: 2, closedMax: 3, scoreNext: 19,  ufo: false, cloud: false, helicopter: true,  shortDelay: true,  doodler: false),
        .init(duoShip: false, bigShip: true,  movingShip: true,  jumperCount: 3, closedMin: 1, closedMax: 3, scoreNext: 30,  ufo: true,  cloud: false, helicopter: false, shortDelay: true,  doodler: false),
        .init(duoShip: false, bigShip: true,  movingShip: true,  jumperCount: 3, closedMin: 2, closedMax: 2, scoreNext: 45,  ufo: false, cloud: true,  helicopter: true,  shortDelay: false, doodler: false),
        .init(duoShip: false, bigShip: true,  movingShip: true,  jumperCount: 4, closedMin: 2, closedMax: 3, scoreNext: 65,  ufo: true,  cloud: false, helicopter: true,  shortDelay: false, doodler: false),
        .init(duoShip: false, bigShip: true,  movingShip: true,  jumperCount: 4, closedMin: 2, closedMax: 3, scoreNext: 90,  ufo: true,  cloud: true,  helicopter: false, shortDelay: false, doodler: false),
        .init(duoShip: true,  bigShip: false, movingShip: false, jumperCount: 4, closedMin: 2, closedMax: 4, scoreNext: 120, ufo: true,  cloud: true,  helicopter: true,  shortDelay: false, doodler: false),
        .init(duoShip: false, bigShip: false, movingShip: false, jumperCount: 5, closedMin: 2, closedMax: 5, scoreNext: 150, ufo: true,  cloud: true,  helicopter: true,  shortDelay: false, doodler: true),
        .init(duoShip: false, bigShip: false, movingShip: true,  jumperCount: 5, closedMin: 2, closedMax: 5, scoreNext: -1,  ufo: true,  cloud: true,  helicopter: true,  shortDelay: false, doodler: false)
    ]

    private var stage: StageDef { stages[stageIndex] }

    override func didMove(to view: SKView) {
        backgroundColor = .white
        addPaperBackground()
        AudioManager.shared.playMusic("music-ingame")
        buildWater()
        buildShips()
        buildHUD()
        resetEnemyTimers()
    }

    private func buildWater() {
        let tex = Tex("water", frames: 2)
        let water = tex.node()
        water.anchorPoint = CGPoint(x: 0, y: 1)
        water.position = CGPoint(x: -236, y: ppY(726))
        water.zPosition = 20
        addChild(water)
        tex.animate(water, fps: 12)
        water.run(.repeatForever(.sequence([
            .moveBy(x: 236, y: 0, duration: 3),
            .moveBy(x: -236, y: 0, duration: 3)
        ])))
    }

    private func buildShips() {
        for pair in shipNodes { pair.node.removeFromParent(); pair.smoke.removeFromParent() }
        shipNodes = []
        let tex = Tex(stage.bigShip ? "ship-big" : "ship-small", frames: 2)
        let smokeTex = Tex("ship-smoke", frames: 12)
        let w = tex.frameSize.width
        var centers: [CGFloat]
        if stage.duoShip {
            let gap = (480 - 2 * w) / 2
            centers = [gap / 2 + w / 2, 480 - gap / 2 - w / 2]
        } else {
            centers = [240]
        }
        if stage.movingShip {
            centers += centers.map { $0 + 480 }
        }
        shipCenters = centers
        for center in centers {
            let ship = tex.node()
            ship.anchorPoint = CGPoint(x: 0.5, y: 0)
            ship.position = CGPoint(x: center, y: ppY(750))
            ship.zPosition = 0
            addChild(ship)
            tex.animate(ship, fps: 12)
            let smoke = smokeTex.node()
            smoke.position = CGPoint(x: center + (stage.bigShip ? 110 : 67) - w / 2, y: ppY(750 - 84))
            smoke.zPosition = 1
            addChild(smoke)
            smokeTex.animate(smoke, fps: 12)
            shipNodes.append((ship, smoke))
        }
    }

    private func shipLandingZone(center: CGFloat) -> ClosedRange<CGFloat> {
        let w: CGFloat = stage.bigShip ? 253 : 171
        let start = center - w / 2 + (stage.bigShip ? 8 : 6)
        let width: CGFloat = stage.bigShip ? 239 : 158
        return start...(start + width)
    }

    private func buildHUD() {
        scoreLabel = makeLabel(size: 30, x: 16, y: 44, align: .left)
        livesLabel = makeLabel(size: 26, x: 16, y: 84, align: .left)
        stageLabel = makeLabel(size: 24, x: 464, y: 44, align: .right)
        let pause = SKLabelNode(fontNamed: "ChalkboardSE-Bold")
        pause.text = "❚❚"
        pause.fontSize = 30
        pause.fontColor = .black
        pause.name = "pause"
        pause.position = CGPoint(x: 448, y: ppY(92))
        pause.zPosition = 100
        addChild(pause)
        updateHUD()
    }

    private func makeLabel(size: CGFloat, x: CGFloat, y: CGFloat,
                           align: SKLabelHorizontalAlignmentMode) -> SKLabelNode {
        let label = SKLabelNode(fontNamed: "ChalkboardSE-Bold")
        label.fontSize = size
        label.fontColor = .black
        label.horizontalAlignmentMode = align
        label.position = CGPoint(x: x, y: ppY(y))
        label.zPosition = 100
        addChild(label)
        return label
    }

    private func updateHUD() {
        scoreLabel?.text = "SCORE \(score)  BEST \(max(bestScore, score))"
        livesLabel?.text = String(repeating: "☺ ", count: max(0, lives))
        stageLabel?.text = "STAGE \(stageIndex + 1)"
    }
}

// MARK: - 主循环与波次
extension GameScene {
    override func update(_ currentTime: TimeInterval) {
        if lastTime == 0 { lastTime = currentTime; return }
        let dt = min(currentTime - lastTime, 1.0 / 20.0)
        lastTime = currentTime
        guard !gameOver, !pausedGame else { return }
        updateShips(dt)
        updateWave(dt)
        updateJumpers(dt)
        updateEnemies(dt)
        updateWarnings(dt)
    }

    private func updateShips(_ dt: TimeInterval) {
        guard stage.movingShip else { return }
        for i in shipCenters.indices {
            shipCenters[i] -= 24 * CGFloat(dt)
            if shipCenters[i] < -260 { shipCenters[i] += 960 }
            shipNodes[i].node.position.x = shipCenters[i]
            let w: CGFloat = stage.bigShip ? 253 : 171
            shipNodes[i].smoke.position.x = shipCenters[i] + (stage.bigShip ? 110 : 67) - w / 2
        }
    }

    private func updateWave(_ dt: TimeInterval) {
        if !waveActive {
            if jumpers.isEmpty {
                waveDelay -= dt
                if waveDelay <= 0 { startWave() }
            }
            return
        }
        // 飞机右→左 6.5 秒横穿
        planeX -= (480 + 320) / 6.5 * CGFloat(dt)
        planeNode?.position.x = planeX
        while let point = jumpPoints.first, planeX <= point {
            jumpPoints.removeFirst()
            let closed = closedFlags.isEmpty ? false : closedFlags.removeFirst()
            spawnJumper(x: planeX + 16, closed: closed)
        }
        if planeX < -200 {
            planeNode?.removeFromParent()
            planeNode = nil
            waveActive = false
            waveDelay = easy ? 1.5 : 0.2
            checkStageAdvance()
        }
    }

    private func startWave() {
        waveActive = true
        planeX = 480 + 160
        let tex = Tex("plane", frames: 2)
        let plane = tex.node()
        plane.anchorPoint = CGPoint(x: 0.5, y: 0)
        plane.position = CGPoint(x: planeX, y: ppY(230))
        plane.zPosition = 0
        addChild(plane)
        tex.animate(plane, fps: 12)
        planeNode = plane

        let count = stage.jumperCount
        let spacing = (480 - 114) / CGFloat(count + 1)
        jumpPoints = (0..<count).map { i in
            423 - spacing * CGFloat(i + 1) + CGFloat.random(in: -spacing / 2...spacing / 2)
        }.sorted(by: >)
        // 闭伞人数 min~max 保证，其余 50%
        var flags = [Bool](repeating: false, count: count)
        let closedCount = Int.random(in: stage.closedMin...stage.closedMax)
        var indices = Array(0..<count).shuffled()
        for _ in 0..<closedCount where !indices.isEmpty {
            flags[indices.removeFirst()] = true
        }
        for i in indices where Bool.random() && flags.filter({ $0 }).count < stage.closedMax {
            flags[i] = true
        }
        closedFlags = flags
    }

    private func checkStageAdvance() {
        guard stage.scoreNext > 0, score >= stage.scoreNext,
              stageIndex < stages.count - 1 else { return }
        stageIndex += 1
        AudioManager.shared.playSfx("sfx-stage-end")
        buildShips()
        resetEnemyTimers()
        updateHUD()
        let banner = SKLabelNode(fontNamed: "ChalkboardSE-Bold")
        banner.text = "STAGE \(stageIndex + 1)"
        banner.fontSize = 54
        banner.fontColor = .black
        banner.position = CGPoint(x: 240, y: ppY(380))
        banner.zPosition = 300
        addChild(banner)
        banner.run(.sequence([.wait(forDuration: 1.4), .fadeOut(withDuration: 0.4),
                              .removeFromParent()]))
    }

    private func spawnJumper(x: CGFloat, closed: Bool) {
        let jumper = Jumper(x: x, y: 252)
        jumper.node.size = texLaunch.frameSize
        jumper.node.texture = texLaunch.frames[0]
        jumper.node.position = CGPoint(x: x, y: ppY(252))
        jumper.node.zPosition = 15
        addChild(jumper.node)
        jumpers.append(jumper)
        AudioManager.shared.playSfx("sfx-skydiver-jump")
        jumper.node.run(.animate(with: texLaunch.frames, timePerFrame: 1.0 / 12,
                                 resize: false, restore: false)) { [weak self, weak jumper] in
            guard let self, let jumper, jumper.state == .launching else { return }
            if closed {
                jumper.state = .closed
                self.setJumperTexture(jumper, self.texClosed, fps: 24)
            } else {
                self.beginOpening(jumper, manual: false)
            }
        }
    }

    private func setJumperTexture(_ jumper: Jumper, _ tex: Tex, fps: Double) {
        jumper.node.removeAllActions()
        jumper.node.size = tex.frameSize
        jumper.node.texture = tex.frames[0]
        tex.animate(jumper.node, fps: fps)
    }

    private func beginOpening(_ jumper: Jumper, manual: Bool) {
        guard jumper.state == .closed || jumper.state == .launching else { return }
        if manual && jumper.y >= 620 { jumper.risk = true }
        jumper.state = .opening
        AudioManager.shared.playSfx("sfx-skydiver-open")
        jumper.node.removeAllActions()
        jumper.node.size = texOpening.frameSize
        jumper.node.run(.animate(with: texOpening.frames, timePerFrame: 1.0 / 24,
                                 resize: false, restore: false)) { [weak self, weak jumper] in
            guard let self, let jumper, jumper.state == .opening else { return }
            jumper.state = .open
            self.setJumperTexture(jumper, self.texOpen, fps: 24)
        }
    }
}

// MARK: - 小人下落、落船、死亡、计分
extension GameScene {
    private func updateJumpers(_ dt: TimeInterval) {
        for jumper in jumpers {
            switch jumper.state {
            case .launching, .landing, .dying, .done:
                continue
            case .closed, .opening:
                jumper.y += 143 * CGFloat(dt)
            case .open:
                var vy: CGFloat = 40.5
                if jumper.windTime > 0 {
                    jumper.windTime -= dt
                    if jumper.windBoostTime > 0 {
                        jumper.windBoostTime -= dt
                        if jumper.windBoostTime <= 0 { jumper.windCoeff = 1.0 }
                    }
                    jumper.x += jumper.windDir.x * 39 * jumper.windCoeff * CGFloat(dt)
                    vy += jumper.windDir.y * 25.5 * jumper.windCoeff
                    if jumper.windTime <= 0 { jumper.windCoeff = 0; jumper.windDir = .zero }
                }
                jumper.y += vy * CGFloat(dt)
            }
            if jumper.x < -30 { jumper.x += 540 }
            if jumper.x > 510 { jumper.x -= 540 }
            jumper.node.position = CGPoint(x: jumper.x, y: ppY(jumper.y))

            // 恐慌线 y>=660
            let overShip = shipCenters.contains { shipLandingZone(center: $0).contains(jumper.x) }
            if jumper.y >= 660, !jumper.frantic,
               jumper.state == .closed || (jumper.state == .open && !overShip) {
                jumper.frantic = true
                setJumperTexture(jumper, jumper.state == .closed ? texClosedFrantic : texOpenFrantic, fps: 24)
            }
            checkJumperLanding(jumper, overShip: overShip)
            checkEnemyHits(jumper)
        }
        jumpers.removeAll { $0.state == .done }
    }

    private func checkJumperLanding(_ jumper: Jumper, overShip: Bool) {
        guard jumper.state == .closed || jumper.state == .opening || jumper.state == .open else { return }
        if jumper.state == .open, overShip, jumper.y >= 700, jumper.y <= 716 {
            jumper.state = .landing
            AudioManager.shared.playSfx("sfx-skydiver-land")
            jumper.node.removeAllActions()
            jumper.node.size = texLanding.frameSize
            jumper.node.run(.animate(with: texLanding.frames, timePerFrame: 1.0 / 24,
                                     resize: false, restore: false)) { [weak self, weak jumper] in
                guard let self, let jumper else { return }
                self.addScore(1)
                if jumper.risk {
                    self.addScore(1)
                    self.showBonus("bonus-risk", x: jumper.x, y: jumper.y - 60)
                }
                jumper.node.removeFromParent()
                jumper.state = .done
            }
            return
        }
        if overShip, jumper.y > 715 {
            // 砸船弹跳入水
            jumper.state = .dying
            AudioManager.shared.playSfx("sfx-skydiver-bounce")
            jumper.node.run(.sequence([
                .moveBy(x: 40, y: 30, duration: 0.35),
                .moveBy(x: 30, y: -60, duration: 0.35)
            ])) { [weak self, weak jumper] in
                guard let self, let jumper else { return }
                self.splash(x: jumper.x + 70, blood: false)
                jumper.node.removeFromParent()
                jumper.state = .done
                self.loseLife()
            }
            return
        }
        if !overShip {
            let sharkLine: CGFloat = jumper.state == .open ? 745 : 720
            if jumper.y >= sharkLine, !jumper.sharkSummoned {
                jumper.sharkSummoned = true
                summonShark(x: jumper.x)
            }
            if jumper.y >= 760 {
                jumper.state = .dying
                jumper.node.removeFromParent()
                jumper.state = .done
                loseLife()
            }
        }
    }

    private func summonShark(x: CGFloat) {
        AudioManager.shared.playSfx("sfx-shark")
        let shark = texShark.node()
        shark.position = CGPoint(x: x - 7, y: ppY(762))
        shark.zPosition = 10
        addChild(shark)
        shark.run(.sequence([
            .animate(with: texShark.frames, timePerFrame: 1.0 / 24, resize: false, restore: false),
            .removeFromParent()
        ]))
    }

    private func splash(x: CGFloat, blood: Bool) {
        AudioManager.shared.playSfx("sfx-splash")
        let tex = blood ? texBlood : texSplash
        let node = tex.node()
        node.position = CGPoint(x: x, y: ppY(750))
        node.zPosition = 25
        addChild(node)
        node.run(.sequence([
            .animate(with: tex.frames, timePerFrame: 1.0 / 24, resize: false, restore: false),
            .removeFromParent()
        ]))
    }

    func addScore(_ points: Int) {
        score += points
        if score > bestScore {
            bestScore = score
            UserDefaults.standard.set(bestScore, forKey: easy ? "bestScoreEasy" : "bestScoreNormal")
        }
        // 永久加命门槛 30/150/300/500/1000 -> 上限 6..10
        let thresholds = [30, 150, 300, 500, 1000]
        let targetMax = 5 + thresholds.filter { score >= $0 }.count
        if targetMax > maxLives {
            lives += targetMax - maxLives
            maxLives = targetMax
            UserDefaults.standard.set(maxLives, forKey: easy ? "maxLivesEasy" : "maxLivesNormal")
            AudioManager.shared.playSfx("sfx-extralife")
            showBonus("bonus-extra-life", x: 240, y: 400)
        }
        updateHUD()
    }

    private func loseLife() {
        lives -= 1
        updateHUD()
        if lives <= 0 { endGame() }
    }

    func showBonus(_ name: String, x: CGFloat, y: CGFloat) {
        let node = Tex(name).node()
        node.position = CGPoint(x: x, y: ppY(y))
        node.zPosition = 35
        addChild(node)
        node.run(.sequence([
            .group([.moveBy(x: 0, y: 33, duration: 1), .fadeOut(withDuration: 1)]),
            .removeFromParent()
        ]))
    }

    private func endGame() {
        gameOver = true
        AudioManager.shared.stopMusic()
        AudioManager.shared.playMusic("music-gameover")
        showEndOverlay()
    }
}

// MARK: - 敌人与特殊单位
extension GameScene {
    private func resetEnemyTimers() {
        let base: () -> TimeInterval = { self.stage.shortDelay
            ? TimeInterval.random(in: 0...8) : TimeInterval.random(in: 8...16) }
        enemyTimers = [.helicopter: base(), .cloud: base(), .ufo: base(),
                       .stork: TimeInterval.random(in: 30...45),
                       .fish: TimeInterval.random(in: 10...17),
                       .doodler: TimeInterval.random(in: 3...8)]
    }

    private func updateWarnings(_ dt: TimeInterval) {
        for i in warnings.indices { warnings[i].time -= dt }
        let ready = warnings.filter { $0.time <= 0 }
        warnings.removeAll { $0.time <= 0 }
        for warning in ready {
            warning.node.removeFromParent()
            spawnEnemy(warning.kind, fromLeft: warning.fromLeft)
        }
    }

    private func warn(_ kind: EnemyKind) {
        let fromLeft = Bool.random()
        let tex = Tex("warning-mark", frames: 4)
        let node = tex.node()
        node.position = CGPoint(x: fromLeft ? 30 : 450, y: ppY(300))
        node.zPosition = 30
        addChild(node)
        tex.animate(node, fps: 24)
        AudioManager.shared.playSfx("sfx-warning")
        warnings.append((kind, node, 4, fromLeft))
    }

    private func updateEnemies(_ dt: TimeInterval) {
        // 调度
        let activeKinds = Set(enemies.map { $0.kind })
        for kind in [EnemyKind.helicopter, .cloud, .ufo] {
            let allowed = kind == .helicopter ? stage.helicopter
                        : kind == .cloud ? stage.cloud : stage.ufo
            guard allowed, !activeKinds.contains(kind),
                  !warnings.contains(where: { $0.kind == kind }) else { continue }
            enemyTimers[kind, default: 8] -= dt
            if enemyTimers[kind, default: 8] <= 0 {
                if kind == .ufo, ufoTarget() == nil {
                    enemyTimers[kind] = 0.1
                } else {
                    warn(kind)
                    enemyTimers[kind] = stage.shortDelay
                        ? TimeInterval.random(in: 0...8) : TimeInterval.random(in: 8...16)
                }
            }
        }
        if lives < maxLives, !activeKinds.contains(.stork) {
            enemyTimers[.stork, default: 30] -= dt
            if enemyTimers[.stork, default: 30] <= 0 {
                spawnEnemy(.stork, fromLeft: Bool.random())
                let base = TimeInterval.random(in: 30...45)
                enemyTimers[.stork] = stageIndex >= 7 ? base / 2 : base
            }
        }
        if !activeKinds.contains(.fish) {
            enemyTimers[.fish, default: 10] -= dt
            if enemyTimers[.fish, default: 10] <= 0 {
                spawnEnemy(.fish, fromLeft: true)
                enemyTimers[.fish] = TimeInterval.random(in: 10...17)
            }
        }
        if stage.doodler, !activeKinds.contains(.doodler) {
            enemyTimers[.doodler, default: 5] -= dt
            if enemyTimers[.doodler, default: 5] <= 0 {
                spawnEnemy(.doodler, fromLeft: true)
                enemyTimers[.doodler] = 9999
            }
        }
        for enemy in enemies { moveEnemy(enemy, dt) }
        enemies.removeAll { $0.phase == 99 }
    }

    private func ufoTarget() -> Jumper? {
        jumpers.filter { $0.state == .open && $0.y <= 500 }
            .min(by: { $0.y < $1.y })
    }

    private func spawnEnemy(_ kind: EnemyKind, fromLeft: Bool) {
        let enemy = Enemy(kind: kind)
        enemy.hp = easy ? 3 : 5
        switch kind {
        case .helicopter:
            let tex = Tex("helicopter", frames: 4)
            enemy.node.texture = tex.frames[0]
            enemy.node.size = tex.frameSize
            tex.animate(enemy.node, fps: 24)
            enemy.y = CGFloat.random(in: 350..<530)
            enemy.x = fromLeft ? -120 : 600
            enemy.vx = (fromLeft ? 1 : -1) * 720 / 7.7
            enemy.node.xScale = fromLeft ? 1 : -1
        case .cloud:
            let tex = Tex("cloud-white", frames: 2)
            enemy.node.texture = tex.frames[0]
            enemy.node.size = tex.frameSize
            tex.animate(enemy.node, fps: 24)
            enemy.y = CGFloat.random(in: 295..<425)
            enemy.x = fromLeft ? -120 : 600
            enemy.vx = (fromLeft ? 1 : -1) * 720 / 20
            let rainTex = Tex("cloud-rain", frames: 2)
            let rain = rainTex.node()
            rain.anchorPoint = CGPoint(x: 0.5, y: 1)
            rain.zPosition = 11
            addChild(rain)
            rainTex.animate(rain, fps: 12)
            enemy.extraNode = rain
        case .ufo:
            guard let target = ufoTarget() else { return }
            enemy.target = target
            let tex = Tex("ufo", frames: 8)
            enemy.node.texture = tex.frames[0]
            enemy.node.size = tex.frameSize
            tex.animate(enemy.node, fps: 12)
            enemy.x = fromLeft ? -80 : 560
            enemy.y = max(180, target.y - 140)
        case .stork:
            let tex = Tex("stork", frames: 8)
            enemy.node.texture = tex.frames[0]
            enemy.node.size = tex.frameSize
            tex.animate(enemy.node, fps: 24)
            enemy.y = CGFloat.random(in: 350..<470)
            enemy.x = fromLeft ? -80 : 560
            enemy.vx = (fromLeft ? 1 : -1) * 640 / (easy ? 12 : 6)
            enemy.node.xScale = fromLeft ? 1 : -1
            AudioManager.shared.playSfx("sfx-stork-emerge")
        case .fish:
            let tex = Tex("fish", frames: 4)
            enemy.node.texture = tex.frames[0]
            enemy.node.size = tex.frameSize
            tex.animate(enemy.node, fps: 12)
            enemy.x = CGFloat.random(in: 75..<405)
            enemy.y = 750
            AudioManager.shared.playSfx("sfx-fish-emerge")
            splash(x: enemy.x, blood: false)
        case .doodler:
            enemy.node.texture = Tex("doodler").frames[0]
            enemy.node.size = Tex("doodler").frameSize
            enemy.x = CGFloat.random(in: 50..<430)
            enemy.y = 140
            AudioManager.shared.playSfx("sfx-doodler")
        }
        enemy.node.position = CGPoint(x: enemy.x, y: ppY(enemy.y))
        enemy.node.zPosition = kind == .doodler ? 11 : 12
        addChild(enemy.node)
        enemies.append(enemy)
    }

    private func moveEnemy(_ enemy: Enemy, _ dt: TimeInterval) {
        enemy.timer += dt
        switch enemy.kind {
        case .helicopter, .cloud, .stork:
            enemy.x += enemy.vx * CGFloat(dt)
            if enemy.x < -180 || enemy.x > 660 { removeEnemy(enemy) }
        case .fish:
            // 上升 1.5s -> 停 1.5s -> 落回 1.5s（近似原 EaseExponentialOut）
            let t = enemy.timer
            let peak: CGFloat = 380
            if t < 1.5 {
                let p = 1 - pow(1 - CGFloat(t / 1.5), 3)
                enemy.y = 750 - (750 - peak) * p
            } else if t < 3.0 {
                enemy.y = peak
                if enemy.phase == 0 {
                    enemy.phase = 1
                    let tex = Tex("fish-puffed", frames: 2)
                    enemy.node.removeAllActions()
                    enemy.node.size = tex.frameSize
                    enemy.node.texture = tex.frames[0]
                    tex.animate(enemy.node, fps: 12)
                }
            } else if t < 4.5 {
                let p = CGFloat((t - 3.0) / 1.5)
                enemy.y = peak + (750 - peak) * p * p
            } else {
                splash(x: enemy.x, blood: false)
                AudioManager.shared.playSfx("sfx-fish-splash")
                removeEnemy(enemy)
            }
        case .doodler:
            enemy.y += (750 - 140) / 3.5 * CGFloat(dt)
            if enemy.y >= 750 { removeEnemy(enemy) }
        case .ufo:
            moveUfo(enemy, dt)
        }
        enemy.node.position = CGPoint(x: enemy.x, y: ppY(enemy.y))
        if let rain = enemy.extraNode {
            rain.position = CGPoint(x: enemy.x, y: ppY(enemy.y + 26))
        }
    }

    private func moveUfo(_ enemy: Enemy, _ dt: TimeInterval) {
        guard let target = enemy.target, target.state == .open else {
            if enemy.phase < 3 {
                enemy.phase = 3
                enemy.timer = 0
                enemy.extraNode?.removeFromParent()
                enemy.extraNode = nil
            }
            enemy.y -= 200 * CGFloat(dt)
            if enemy.timer > 1.5 { removeEnemy(enemy) }
            return
        }
        switch enemy.phase {
        case 0: // 飞到目标上方
            let tx = target.x
            let ty = max(170, target.y - 130)
            enemy.x += (tx - enemy.x) * min(1, CGFloat(dt) * 2.2)
            enemy.y += (ty - enemy.y) * min(1, CGFloat(dt) * 2.2)
            if abs(enemy.x - tx) < 14, abs(enemy.y - ty) < 14 {
                enemy.phase = 1
                enemy.timer = 0
                let beamTex = Tex("ufo-beam", frames: 12)
                let beam = beamTex.node()
                beam.anchorPoint = CGPoint(x: 0.5, y: 1)
                beam.position = CGPoint(x: enemy.x, y: ppY(enemy.y + 30))
                beam.zPosition = 11
                addChild(beam)
                beamTex.animate(beam, fps: 24)
                enemy.extraNode = beam
                AudioManager.shared.playSfx("sfx-ufo-beam")
            }
        case 1: // 光束定住 0.5s 后吸入
            enemy.x = target.x
            enemy.extraNode?.position = CGPoint(x: enemy.x, y: ppY(enemy.y + 30))
            if enemy.timer > 0.5 {
                enemy.phase = 2
                enemy.timer = 0
                target.state = .dying
                let suckTex = Tex("skydiver-suck", frames: 9)
                target.node.removeAllActions()
                target.node.size = suckTex.frameSize
                target.node.run(.sequence([
                    .group([
                        .animate(with: suckTex.frames, timePerFrame: 1.0 / 24, resize: false, restore: false),
                        .move(to: CGPoint(x: enemy.x, y: ppY(enemy.y + 20)), duration: 0.375)
                    ]),
                    .removeFromParent()
                ])) { [weak self, weak target] in
                    target?.state = .done
                    self?.loseLife()
                }
            }
        case 2:
            if enemy.timer > 0.6 {
                enemy.phase = 3
                enemy.timer = 0
                enemy.extraNode?.removeFromParent()
                enemy.extraNode = nil
            }
        default:
            enemy.y -= 220 * CGFloat(dt)
            if enemy.timer > 1.5 { removeEnemy(enemy) }
        }
    }

    private func removeEnemy(_ enemy: Enemy) {
        enemy.node.removeFromParent()
        enemy.extraNode?.removeFromParent()
        enemy.phase = 99
    }

    private func checkEnemyHits(_ jumper: Jumper) {
        guard jumper.state == .open else { return }
        for enemy in enemies {
            switch enemy.kind {
            case .helicopter:
                if abs(jumper.x - enemy.x) < 70, abs(jumper.y - enemy.y) < 45 {
                    killJumper(jumper, texture: Tex("skydiver-shredded", frames: 15),
                               fps: 24, sfx: "sfx-skydiver-shred", blood: true)
                    return
                }
            case .cloud:
                if enemy.loaded, abs(jumper.x - enemy.x) < 55,
                   jumper.y > enemy.y, jumper.y < enemy.y + 130 {
                    enemy.loaded = false
                    let blackTex = Tex("cloud-black", frames: 2)
                    enemy.node.removeAllActions()
                    enemy.node.texture = blackTex.frames[0]
                    blackTex.animate(enemy.node, fps: 24)
                    let boltTex = Tex("cloud-lightning", frames: 2)
                    enemy.extraNode?.removeAllActions()
                    enemy.extraNode?.texture = boltTex.frames[0]
                    boltTex.animate(enemy.extraNode!, fps: 12)
                    killJumper(jumper, texture: Tex("skydiver-electrocuted", frames: 15),
                               fps: 12, sfx: "sfx-skydiver-electrocute", blood: false)
                    return
                }
            case .stork:
                if abs(jumper.x - enemy.x) < 55, abs(jumper.y - enemy.y) < 55 {
                    addScore(1)
                    lives = min(maxLives, lives + 1)
                    updateHUD()
                    showBonus("bonus-life", x: enemy.x, y: enemy.y - 50)
                    AudioManager.shared.playSfx("sfx-stork-pickup")
                    removeEnemy(enemy)
                    return
                }
            case .fish:
                if enemy.timer > 1.125, abs(jumper.x - enemy.x) < 50,
                   abs(jumper.y - enemy.y) < 55 {
                    addScore(1)
                    showBonus("bonus-extra", x: enemy.x, y: enemy.y - 50)
                    AudioManager.shared.playSfx("sfx-fish-pickup")
                    let popTex = Tex("pop", frames: 15)
                    enemy.node.removeAllActions()
                    enemy.node.size = popTex.frameSize
                    enemy.node.run(.sequence([
                        .animate(with: popTex.frames, timePerFrame: 1.0 / 24, resize: false, restore: false),
                        .removeFromParent()
                    ]))
                    enemy.phase = 99
                    enemy.extraNode?.removeFromParent()
                    return
                }
            default:
                break
            }
        }
    }

    private func killJumper(_ jumper: Jumper, texture tex: Tex, fps: Double,
                            sfx: String, blood: Bool) {
        jumper.state = .dying
        AudioManager.shared.playSfx(sfx)
        if blood { splash(x: jumper.x, blood: true) }
        jumper.node.removeAllActions()
        jumper.node.size = tex.frameSize
        jumper.node.run(.sequence([
            .animate(with: tex.frames, timePerFrame: 1.0 / fps, resize: false, restore: false),
            .removeFromParent()
        ])) { [weak self, weak jumper] in
            jumper?.state = .done
            self?.loseLife()
        }
    }
}

// MARK: - 触摸：点小人开伞 / 点敌人 / 滑动造风
extension GameScene {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        touchStart = touch.location(in: self)
        touchStartTime = touch.timestamp
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let start = touchStart else { return }
        let end = touch.location(in: self)
        touchStart = nil
        // 覆盖层按钮
        for node in nodes(at: end) {
            switch node.name {
            case "pause" where !gameOver:
                if !pausedGame { showPauseOverlay() }
                return
            case "resume":
                hideOverlay(); pausedGame = false; return
            case "toMenu":
                let scene = MenuScene(size: size)
                scene.scaleMode = .aspectFit
                view?.presentScene(scene, transition: .fade(withDuration: 0.3))
                return
            case "tryAgain":
                let scene = GameScene(size: size, easy: easy)
                scene.scaleMode = .aspectFit
                view?.presentScene(scene, transition: .fade(withDuration: 0.3))
                return
            case "toggleMusic":
                AudioManager.shared.musicOn.toggle()
                if AudioManager.shared.musicOn { AudioManager.shared.playMusic("music-ingame") }
                refreshPauseOverlay(); return
            case "toggleSound":
                AudioManager.shared.soundOn.toggle()
                refreshPauseOverlay(); return
            default:
                continue
            }
        }
        guard !gameOver, !pausedGame else { return }
        let dx = end.x - start.x
        let dy = end.y - start.y
        if max(abs(dx), abs(dy)) >= 30 {
            applyWind(dx: dx, dy: dy, at: end)
            return
        }
        handleTap(at: end)
    }

    private func handleTap(at point: CGPoint) {
        let tapY = 800 - point.y
        // Doodler 连点刷分
        for enemy in enemies where enemy.kind == .doodler {
            if abs(point.x - enemy.x) < 50, abs(tapY - enemy.y) < 50 {
                addScore(1)
                showBonus("bonus-action", x: enemy.x, y: enemy.y - 50)
                AudioManager.shared.playSfx("sfx-hit\(Int.random(in: 1...4))")
                return
            }
        }
        // 直升机 / UFO 点 5 下（Easy 3 下）击毁
        for enemy in enemies where enemy.kind == .helicopter || enemy.kind == .ufo {
            let radius: CGFloat = enemy.kind == .helicopter ? 85 : 65
            if abs(point.x - enemy.x) < radius, abs(tapY - enemy.y) < 60 {
                enemy.hp -= 1
                if enemy.hp <= 0 {
                    destroyEnemy(enemy)
                } else {
                    AudioManager.shared.playSfx("sfx-hit\(Int.random(in: 1...4))")
                    let crack = Tex("crack").node()
                    crack.position = enemy.node.position
                    crack.zPosition = 13
                    addChild(crack)
                    crack.run(.sequence([.wait(forDuration: 0.25), .removeFromParent()]))
                }
                return
            }
        }
        // 点闭伞小人开伞（恐慌后不可）
        for jumper in jumpers where jumper.state == .closed && !jumper.frantic {
            if abs(point.x - jumper.x) < 42, tapY > jumper.y - 70, tapY < jumper.y + 50 {
                beginOpening(jumper, manual: true)
                return
            }
        }
    }

    private func destroyEnemy(_ enemy: Enemy) {
        addScore(1)
        showBonus("bonus-action", x: enemy.x, y: enemy.y - 50)
        if enemy.kind == .helicopter {
            AudioManager.shared.playSfx("sfx-helicopter-explode")
            let tex = Tex("helicopter-explode", frames: 19, perRow: 10)
            enemy.node.removeAllActions()
            enemy.node.size = tex.frameSize
            enemy.node.run(.sequence([
                .group([
                    .animate(with: tex.frames, timePerFrame: 1.0 / 24, resize: false, restore: false),
                    .moveBy(x: 0, y: -150, duration: 1)
                ]),
                .removeFromParent()
            ]))
        } else {
            AudioManager.shared.playSfx("sfx-ufo-blackhole")
            if let target = enemy.target, target.state == .dying {
                // 释放被抓小人
                target.state = .open
                setJumperTexture(target, texOpen, fps: 24)
            }
            let tex = Tex("ufo-blackhole", frames: 31, perRow: 8)
            enemy.node.removeAllActions()
            enemy.node.size = tex.frameSize
            enemy.node.run(.sequence([
                .animate(with: tex.frames, timePerFrame: 1.0 / 24, resize: false, restore: false),
                .removeFromParent()
            ]))
        }
        enemy.extraNode?.removeFromParent()
        enemy.phase = 99
    }

    private func applyWind(dx: CGFloat, dy: CGFloat, at point: CGPoint) {
        // 量化到 8 方向；SpriteKit y 向上，原逻辑 y 向下需翻转
        let angle = atan2(-dy, dx)
        let sector = (angle / (.pi / 4)).rounded()
        let dir = CGPoint(x: cos(sector * .pi / 4), y: sin(sector * .pi / 4))
        let windNode = texWind.node()
        windNode.anchorPoint = CGPoint(x: 0, y: 0.5)
        windNode.position = point
        windNode.zRotation = sector * .pi / 4
        windNode.zPosition = 18
        addChild(windNode)
        texWind.animate(windNode, fps: 24)
        windNode.run(.sequence([.wait(forDuration: 0.7), .fadeOut(withDuration: 0.3),
                                .removeFromParent()]))
        for jumper in jumpers where jumper.state == .open {
            if jumper.windDir == dir, jumper.windTime > 0 {
                jumper.windCoeff = 1.7
                jumper.windBoostTime = 1
                jumper.windTime = 4
            } else {
                jumper.windDir = dir
                jumper.windCoeff = 1.0
                jumper.windBoostTime = 0
                jumper.windTime = 3
            }
        }
    }

    // MARK: 覆盖层
    private func hideOverlay() {
        overlayNode?.removeFromParent()
        overlayNode = nil
    }

    private func overlayBase() -> SKNode {
        hideOverlay()
        let node = SKNode()
        node.zPosition = 400
        let dim = SKSpriteNode(color: UIColor(white: 1, alpha: 0.88),
                               size: CGSize(width: 480, height: 800))
        dim.position = CGPoint(x: 240, y: 400)
        node.addChild(dim)
        addChild(node)
        overlayNode = node
        return node
    }

    private func overlayButton(_ title: String, name: String, y: CGFloat, in parent: SKNode) {
        let tex = Tex("button-356", frames: 2)
        let button = tex.node()
        button.name = name
        button.position = CGPoint(x: 240, y: ppY(y))
        parent.addChild(button)
        tex.animate(button, fps: 4)
        let label = SKLabelNode(fontNamed: "ChalkboardSE-Bold")
        label.text = title
        label.fontSize = 30
        label.fontColor = .black
        label.verticalAlignmentMode = .center
        label.name = name
        label.position = button.position
        parent.addChild(label)
    }

    private func showPauseOverlay() {
        pausedGame = true
        AudioManager.shared.playSfx("sfx-scribble")
        let node = overlayBase()
        let title = SKLabelNode(fontNamed: "ChalkboardSE-Bold")
        title.text = "PAUSED"
        title.fontSize = 48
        title.fontColor = .black
        title.position = CGPoint(x: 240, y: ppY(220))
        node.addChild(title)
        overlayButton("RESUME", name: "resume", y: 330, in: node)
        overlayButton("MUSIC \(AudioManager.shared.musicOn ? "ON" : "OFF")",
                      name: "toggleMusic", y: 430, in: node)
        overlayButton("SOUND \(AudioManager.shared.soundOn ? "ON" : "OFF")",
                      name: "toggleSound", y: 530, in: node)
        overlayButton("MAIN MENU", name: "toMenu", y: 630, in: node)
    }

    private func refreshPauseOverlay() {
        if pausedGame { showPauseOverlay() }
    }

    private func showEndOverlay() {
        let node = overlayBase()
        let titleTex = Tex("title-gameover", frames: 2)
        let title = titleTex.node()
        title.position = CGPoint(x: 240, y: ppY(200))
        node.addChild(title)
        titleTex.animate(title, fps: 4)
        let sharkTex = Tex("gameover-lost-shark", frames: 2)
        let shark = sharkTex.node()
        shark.position = CGPoint(x: 240, y: ppY(360))
        node.addChild(shark)
        sharkTex.animate(shark, fps: 4)
        let scoreLabel = SKLabelNode(fontNamed: "ChalkboardSE-Bold")
        scoreLabel.text = "SCORE \(score)   BEST \(bestScore)"
        scoreLabel.fontSize = 34
        scoreLabel.fontColor = .black
        scoreLabel.position = CGPoint(x: 240, y: ppY(500))
        node.addChild(scoreLabel)
        overlayButton("TRY AGAIN", name: "tryAgain", y: 600, in: node)
        overlayButton("MAIN MENU", name: "toMenu", y: 700, in: node)
    }
}
