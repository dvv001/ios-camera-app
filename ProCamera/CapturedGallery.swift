import AVFoundation

/// 音乐（WMA 转 m4a）+ 音效（XNB 内嵌 PCM 抽出的 wav），全部来自原 XAP 包。
final class AudioManager {
    static let shared = AudioManager()
    private var musicPlayer: AVAudioPlayer?
    private var sfxPlayers: [AVAudioPlayer] = []
    private var currentMusic: String?

    var musicOn: Bool {
        get { UserDefaults.standard.object(forKey: "musicOn") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "musicOn")
            if !newValue { musicPlayer?.stop(); currentMusic = nil }
        }
    }
    var soundOn: Bool {
        get { UserDefaults.standard.object(forKey: "soundOn") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "soundOn") }
    }

    private init() {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    func playMusic(_ name: String) {
        guard musicOn, currentMusic != name,
              let url = EmbeddedAssets.audioURL(name, ext: "m4a") else { return }
        musicPlayer?.stop()
        musicPlayer = try? AVAudioPlayer(contentsOf: url)
        musicPlayer?.numberOfLoops = -1
        musicPlayer?.volume = 0.7
        musicPlayer?.play()
        currentMusic = name
    }

    func stopMusic() {
        musicPlayer?.stop()
        currentMusic = nil
    }

    func playSfx(_ name: String) {
        guard soundOn,
              let url = EmbeddedAssets.audioURL(name, ext: "wav"),
              let player = try? AVAudioPlayer(contentsOf: url) else { return }
        sfxPlayers.removeAll { !$0.isPlaying }
        sfxPlayers.append(player)
        player.play()
    }
}
