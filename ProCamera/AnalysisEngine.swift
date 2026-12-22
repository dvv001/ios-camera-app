import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import Metal
import UIKit

// MARK: - Analysis result

struct FrameAnalysis {
    /// 64-bin luminance histogram, normalised so the tallest bin is 1.
    var histogram: [Float]
    /// Fraction of pixels near black (luma <= 4 / 255).
    var shadowClipRatio: Float = 0
    /// Fraction of pixels clipped in highlights (luma >= 243 / 255).
    var highlightClipRatio: Float = 0
    /// Red striped overlay marking clipped highlights (luminance > 0.95),
    /// sized to the downsampled analysis frame; nil when not requested.
    var zebra: UIImage?
    /// Green overlay marking high-gradient (in-focus) areas, sized to the
    /// downsampled analysis frame; nil when not requested.
    var peaking: UIImage?
}

// MARK: - AnalysisEngine (algorithm layer)

enum AnalysisEngine {

    /// Analysis runs on a frame downsampled to roughly this width; the
    /// overlays share that size and are expected to be stretched by the UI.
    private static let targetWidth: CGFloat = 320
    private static let binCount = 64
    private static let zebraLumaThreshold: Int = 242      // ~0.95 * 255
    private static let shadowClipThreshold: Int = 4       // ~0.016 * 255
    /// Sobel L1 magnitude threshold (|gx| + |gy| on 0...255 luma).
    /// Equivalent to ~0.12 single-step gradient after 3x3 smoothing.
    private static let peakingSobelThreshold: Int = 110

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)

    private static let context: CIContext = {
        let options: [CIContextOption: Any] = [
            .cacheIntermediates: false,
            .workingFormat: CIFormat.RGBA8
        ]
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }()

    static func analyze(pixelBuffer: CVPixelBuffer, zebra: Bool, peaking: Bool) -> FrameAnalysis {
        let empty = FrameAnalysis(histogram: [Float](repeating: 0, count: binCount),
                                  shadowClipRatio: 0,
                                  highlightClipRatio: 0,
                                  zebra: nil,
                                  peaking: nil)

        guard let colorSpace = sRGB else { return empty }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = image.extent
        guard !extent.isInfinite, !extent.isEmpty else { return empty }

        var scaled = image
        if extent.width > targetWidth {
            let scale = targetWidth / extent.width
            scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let rect = scaled.extent.integral
        guard !rect.isEmpty,
              let cgImage = context.createCGImage(scaled, from: rect, format: .RGBA8,
                                                  colorSpace: colorSpace) else {
            return empty
        }

        let width = cgImage.width
        let height = cgImage.height
        let pixelCount = width * height
        guard width > 0, height > 0 else { return empty }

        // Render straight into a tight RGBA8 buffer once; all metrics and
        // overlays below use fixed-point integer arithmetic.
        var pixels = [UInt8](repeating: 0, count: pixelCount * 4)
        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let base = buffer.baseAddress,
                  let ctx = CGContext(data: base,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: width * 4,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return false
            }
            ctx.interpolationQuality = .none
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drew else { return empty }

        // Fixed-point Rec. 709 luminance: (54*R + 183*G + 19*B) >> 8 (0...255).
        var luma = [UInt8](repeating: 0, count: pixelCount)
        var rawBins = [Int](repeating: 0, count: binCount)
        var shadowClipCount = 0
        var highlightClipCount = 0

        pixels.withUnsafeBufferPointer { src in
            luma.withUnsafeMutableBufferPointer { dst in
                for index in 0..<pixelCount {
                    let offset = index &* 4
                    let r = Int(src[offset])
                    let g = Int(src[offset &+ 1])
                    let b = Int(src[offset &+ 2])
                    let y = (54 &* r &+ 183 &* g &+ 19 &* b) >> 8
                    dst[index] = UInt8(y)
                    rawBins[y >> 2] &+= 1
                    if y <= shadowClipThreshold { shadowClipCount &+= 1 }
                    if y >= zebraLumaThreshold { highlightClipCount &+= 1 }
                }
            }
        }

        let peak = rawBins.max() ?? 0
        var bins = [Float](repeating: 0, count: binCount)
        if peak > 0 {
            let invPeak = 1.0 / Float(peak)
            for index in 0..<binCount {
                bins[index] = Float(rawBins[index]) * invPeak
            }
        }
        let invCount = 1.0 / Float(pixelCount)
        let shadowRatio = Float(shadowClipCount) * invCount
        let highlightRatio = Float(highlightClipCount) * invCount

        var zebraImage: UIImage?
        if zebra {
            // Allocate Data directly to avoid an extra [UInt8] -> Data copy.
            var overlayData = Data(count: pixelCount * 4)
            overlayData.withUnsafeMutableBytes { (rawBuf: UnsafeMutableRawBufferPointer) in
                luma.withUnsafeBufferPointer { src in
                    for y in 0..<height {
                        let row = y &* width
                        for x in 0..<width {
                            let index = row &+ x
                            if Int(src[index]) > zebraLumaThreshold && ((x &+ y) & 7) < 4 {
                                let offset = index &* 4
                                rawBuf[offset] = 210
                                rawBuf[offset &+ 3] = 190
                            }
                        }
                    }
                }
            }
            zebraImage = makeImage(rgbaData: overlayData, width: width, height: height, colorSpace: colorSpace)
        }

        var peakingImage: UIImage?
        if peaking && width > 2 && height > 2 {
            // Symmetric 3x3 Sobel edge detector (L1 norm |gx| + |gy|) for
            // cleaner focus peaking edges with reduced diagonal bias.
            var overlayData = Data(count: pixelCount * 4)
            overlayData.withUnsafeMutableBytes { (rawBuf: UnsafeMutableRawBufferPointer) in
                luma.withUnsafeBufferPointer { src in
                    for y in 1..<(height - 1) {
                        let rowUp = (y &- 1) &* width
                        let row = y &* width
                        let rowDown = (y &+ 1) &* width
                        for x in 1..<(width - 1) {
                            let tl = Int(src[rowUp &+ x &- 1])
                            let tc = Int(src[rowUp &+ x])
                            let tr = Int(src[rowUp &+ x &+ 1])
                            let ml = Int(src[row &+ x &- 1])
                            let mr = Int(src[row &+ x &+ 1])
                            let bl = Int(src[rowDown &+ x &- 1])
                            let bc = Int(src[rowDown &+ x])
                            let br = Int(src[rowDown &+ x &+ 1])

                            let gx = (tr &+ 2 &* mr &+ br) &- (tl &+ 2 &* ml &+ bl)
                            let gy = (bl &+ 2 &* bc &+ br) &- (tl &+ 2 &* tc &+ tr)
                            if abs(gx) &+ abs(gy) > peakingSobelThreshold {
                                let offset = (row &+ x) &* 4
                                rawBuf[offset &+ 1] = 230
                                rawBuf[offset &+ 3] = 220
                            }
                        }
                    }
                }
            }
            peakingImage = makeImage(rgbaData: overlayData, width: width, height: height, colorSpace: colorSpace)
        }

        return FrameAnalysis(
            histogram: bins,
            shadowClipRatio: shadowRatio,
            highlightClipRatio: highlightRatio,
            zebra: zebraImage,
            peaking: peakingImage
        )
    }

    private static func makeImage(rgbaData: Data,
                                  width: Int,
                                  height: Int,
                                  colorSpace: CGColorSpace) -> UIImage? {
        guard let provider = CGDataProvider(data: rgbaData as CFData),
              let cgImage = CGImage(width: width,
                                    height: height,
                                    bitsPerComponent: 8,
                                    bitsPerPixel: 32,
                                    bytesPerRow: width * 4,
                                    space: colorSpace,
                                    bitmapInfo: CGBitmapInfo(
                                        rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                    provider: provider,
                                    decode: nil,
                                    shouldInterpolate: false,
                                    intent: .defaultIntent) else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
    }
}
