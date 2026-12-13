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
    private static let zebraThreshold: Float = 0.95
    private static let peakingThreshold: Float = 0.12

    private static let context: CIContext = {
        let options: [CIContextOption: Any] = [.cacheIntermediates: false]
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }()

    static func analyze(pixelBuffer: CVPixelBuffer, zebra: Bool, peaking: Bool) -> FrameAnalysis {
        let empty = FrameAnalysis(histogram: [Float](repeating: 0, count: binCount),
                                  zebra: nil,
                                  peaking: nil)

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
                                                  colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else {
            return empty
        }

        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            return empty
        }

        // Read pixels into a plain RGBA byte buffer once; everything below
        // is a linear scan over arrays, no per-pixel object work.
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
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

        // Luminance (Rec. 709) for every pixel.
        let pixelCount = width * height
        var luminance = [Float](repeating: 0, count: pixelCount)
        var bins = [Float](repeating: 0, count: binCount)
        pixels.withUnsafeBufferPointer { buffer in
            for index in 0..<pixelCount {
                let offset = index * 4
                let r = Float(buffer[offset])
                let g = Float(buffer[offset + 1])
                let b = Float(buffer[offset + 2])
                let value = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0
                luminance[index] = value
                let bin = min(binCount - 1, max(0, Int(value * Float(binCount))))
                bins[bin] += 1
            }
        }
        if let peak = bins.max(), peak > 0 {
            for index in bins.indices {
                bins[index] /= peak
            }
        }

        var zebraImage: UIImage? = nil
        if zebra {
            // Diagonal red stripes over clipped highlights, transparent
            // elsewhere. Premultiplied RGBA: channel value == alpha.
            var overlay = [UInt8](repeating: 0, count: pixelCount * 4)
            for y in 0..<height {
                let row = y * width
                for x in 0..<width {
                    let index = row + x
                    if luminance[index] > zebraThreshold && (x + y) % 8 < 4 {
                        let offset = index * 4
                        overlay[offset] = 190
                        overlay[offset + 3] = 190
                    }
                }
            }
            zebraImage = makeImage(rgba: overlay, width: width, height: height)
        }

        var peakingImage: UIImage? = nil
        if peaking && width > 1 && height > 1 {
            // Simple forward gradient: max of right/down luminance steps.
            var overlay = [UInt8](repeating: 0, count: pixelCount * 4)
            for y in 0..<(height - 1) {
                let row = y * width
                for x in 0..<(width - 1) {
                    let index = row + x
                    let dx = abs(luminance[index + 1] - luminance[index])
                    let dy = abs(luminance[index + width] - luminance[index])
                    if max(dx, dy) > peakingThreshold {
                        let offset = index * 4
                        overlay[offset + 1] = 220
                        overlay[offset + 3] = 220
                    }
                }
            }
            peakingImage = makeImage(rgba: overlay, width: width, height: height)
        }

        return FrameAnalysis(histogram: bins, zebra: zebraImage, peaking: peakingImage)
    }

    private static func makeImage(rgba: [UInt8], width: Int, height: Int) -> UIImage? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(rgba) as CFData),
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
