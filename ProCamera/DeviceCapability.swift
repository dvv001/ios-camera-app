import Foundation
import UIKit

/// 素材以 base64 嵌入源码（push 通道只支持文本），运行时解码。
enum EmbeddedAssets {
    static var store: [String: String] = [:]
    private static var loaded = false
    private static var imageCache: [String: UIImage] = [:]
    private static var audioCache: [String: URL] = [:]

    static func ensureLoaded() {
        if loaded { return }
        loaded = true
        registerAll()
    }

    static func data(_ name: String) -> Data? {
        ensureLoaded()
        guard let b64 = store[name] else { return nil }
        return Data(base64Encoded: b64)
    }

    static func image(_ name: String) -> UIImage? {
        if let cached = imageCache[name] { return cached }
        guard let d = data(name), let img = UIImage(data: d) else { return nil }
        imageCache[name] = img
        return img
    }

    static func audioURL(_ name: String, ext: String) -> URL? {
        if let cached = audioCache[name] { return cached }
        guard let d = data(name) else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(name + "." + ext)
        do { try d.write(to: url) } catch { return nil }
        audioCache[name] = url
        return url
    }
}

extension EmbeddedAssets {
    static func registerAll() {
        register1()
        register2()
        register3()
        register4()
        register5()
        register6()
        register7()
        register8()
        register9()
        register10()
    }
}
