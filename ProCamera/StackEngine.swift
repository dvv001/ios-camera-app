import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Metal
import UIKit
import Vision

// MARK: - StackEngine (algorithm layer)
//
// Shared by night mode, long exposure and bracketing: frames are aligned
// to the first frame (translation only) and averaged in Core Image's
// linear working space.

enum StackEngine {

    /// Frames are reduced to this longest side before stacking so a burst
    /// of full-resolution photos cannot exhaust memory.
    private static let maxStackDimension: CGFloat = 2048
    /// Alignment is estimated on frames reduced to this width.
    private static let alignmentWidth: CGFloat = 512

    private static let context: CIContext = {
        let options: [CIContextOption: Any] = [.cacheIntermediates: false]
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }()

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)

    // MARK: Stacking

    /// Averages `datas` (JPEG/HEIC photo data) into one JPEG. A single
    /// frame is returned untouched; undecodable frames are skipped.
    /// Frames that cannot be aligned are stacked unaligned.
    static func stackImages(_ datas: [Data]) -> Data? {
        guard let first = datas.first else { return nil }
        if datas.count == 1 { return first }

        // 只保留首帧原始 Data（单帧/失败兜底），其余帧只留 CIImage 省内存
        var frames: [CIImage] = []
        frames.reserveCapacity(datas.count)
        for data in datas {
            if let image = decode(data, maxDimension: maxStackDimension) {
                frames.append(image)
            }
        }
        guard let referenceImage = frames.first else { return nil }
        if frames.count == 1 { return datas.first }

        let referenceExtent = referenceImage.extent
        let referenceSmall = smallCGImage(referenceImage)
        let smallScale: CGFloat = referenceSmall.map {
            referenceExtent.width / CGFloat($0.width)
        } ?? 1

        var accumulated = referenceImage
        // 公共交集：对齐移出的边缘不参与平均，避免边缘变暗带
        var common = referenceExtent
        for frame in frames.dropFirst() {
            autoreleasepool {
                var aligned = frame
                if let referenceSmall = referenceSmall,
                   let targetSmall = smallCGImage(frame),
                   let transform = alignmentTransform(reference: referenceSmall,
                                                      target: targetSmall,
                                                      scale: smallScale) {
                    aligned = frame.transformed(by: transform)
                }
                common = common.intersection(aligned.extent)
                aligned = aligned.cropped(to: referenceExtent)
                if let sum = addition(accumulated, aligned) {
                    accumulated = sum.cropped(to: referenceExtent)
                }
            }
        }
        // 交集太小（大位移）时退回全幅，避免裁掉大半画面
        let cropRect = (common.width > referenceExtent.width * 0.5
                        && common.height > referenceExtent.height * 0.5)
            ? common.integral : referenceExtent
        let averaged = scale(accumulated, by: CGFloat(1) / CGFloat(frames.count))
            .cropped(to: cropRect)
        guard let colorSpace = sRGB else { return nil }
        return context.jpegRepresentation(of: averaged, colorSpace: colorSpace, options: [:])
    }

    /// 曝光包围融合：三档 -2/0/+2 先按曝光量归一化到中间档
    /// （线性域乘 2^-bias），对齐平均后用色调曲线软压高光，
    /// 不是简单平均（简单平均约 1.75 倍亮度、高光更溢出）。
    static func stackBracketImages(_ datas: [Data], biases actualBiases: [Float] = []) -> Data? {
        guard datas.count >= 2 else { return stackImages(datas) }
        // 按实际档位归一化（clamp 后可能不是 -2/0/+2，失败档也不能错位）
        let biases: [Double] = actualBiases.isEmpty ? [-2, 0, 2] : actualBiases.map(Double.init)
        var frames: [CIImage] = []
        for (index, data) in datas.enumerated() {
            guard let image = decode(data, maxDimension: maxStackDimension) else { continue }
            let bias = index < biases.count ? biases[index] : 0
            frames.append(scale(image, by: CGFloat(pow(2.0, -bias))))
        }
        guard frames.count >= 2, let reference = frames.first else {
            return stackImages(datas)
        }
        let referenceExtent = reference.extent
        let referenceSmall = smallCGImage(reference)
        let smallScale: CGFloat = referenceSmall.map {
            referenceExtent.width / CGFloat($0.width)
        } ?? 1
        var accumulated = reference
        var common = referenceExtent
        for frame in frames.dropFirst() {
            autoreleasepool {
                var aligned = frame
                if let referenceSmall = referenceSmall,
                   let targetSmall = smallCGImage(frame),
                   let transform = alignmentTransform(reference: referenceSmall,
                                                      target: targetSmall,
                                                      scale: smallScale) {
                    aligned = frame.transformed(by: transform)
                }
                common = common.intersection(aligned.extent)
                aligned = aligned.cropped(to: referenceExtent)
                if let sum = addition(accumulated, aligned) {
                    accumulated = sum.cropped(to: referenceExtent)
                }
            }
        }
        let cropRect = (common.width > referenceExtent.width * 0.5
                        && common.height > referenceExtent.height * 0.5)
            ? common.integral : referenceExtent
        var averaged = scale(accumulated, by: CGFloat(1) / CGFloat(frames.count))
            .cropped(to: cropRect)
        // 软压高光：色调曲线把 >1 的线性高光平滑收回，避免硬裁白
        if let curve = CIFilter(name: "CIToneCurve") {
            curve.setValue(averaged, forKey: kCIInputImageKey)
            curve.setValue(CIVector(x: 0, y: 0), forKey: "inputPoint0")
            curve.setValue(CIVector(x: 0.25, y: 0.28), forKey: "inputPoint1")
            curve.setValue(CIVector(x: 0.5, y: 0.52), forKey: "inputPoint2")
            curve.setValue(CIVector(x: 0.75, y: 0.72), forKey: "inputPoint3")
            curve.setValue(CIVector(x: 1, y: 0.92), forKey: "inputPoint4")
            averaged = curve.outputImage?.cropped(to: cropRect) ?? averaged
        }
        guard let colorSpace = sRGB else { return nil }
        return context.jpegRepresentation(of: averaged, colorSpace: colorSpace, options: [:])
    }

    // MARK: RAW development

    /// Develops RAW/DNG data with CIRAWFilter defaults into a JPEG.
    static func developRAW(_ data: Data) -> Data? {
        guard let filter = CIRAWFilter(imageData: data),
              let output = filter.outputImage,
              !output.extent.isInfinite, !output.extent.isEmpty,
              let colorSpace = sRGB else {
            return nil
        }
        return context.jpegRepresentation(of: output, colorSpace: colorSpace, options: [:])
    }

    // MARK: Timelapse

    /// Writes JPEG `frames` to an H.264 MP4 in the temporary directory at
    /// `fps`. Frame size comes from the first frame (rounded down to even
    /// dimensions, as H.264 requires). `completion` is called exactly once
    /// with the file URL, or nil on failure; it may be called on a
    /// background queue.
    static func makeTimelapseVideo(frames: [Data],
                                   fps: Int32,
                                   completion: @escaping (URL?) -> Void) {
        guard fps > 0, let firstData = frames.first,
              let firstImage = decode(firstData, maxDimension: .greatestFiniteMagnitude) else {
            completion(nil)
            return
        }
        let width = max(2, Int(firstImage.extent.width) / 2 * 2)
        let height = max(2, Int(firstImage.extent.height) / 2 * 2)

        let outputURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("timelapse-\(UUID().uuidString).mp4")

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            completion(nil)
            return
        }

        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false

        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: attributes)

        guard writer.canAdd(input) else {
            completion(nil)
            return
        }
        writer.add(input)
        guard writer.startWriting() else {
            try? FileManager.default.removeItem(at: outputURL)
            completion(nil)
            return
        }
        writer.startSession(atSourceTime: .zero)

        DispatchQueue.global(qos: .userInitiated).async {
            var appended = 0
            var failed = false

            for data in frames {
                if failed { break }
                autoreleasepool {
                    guard let image = decode(data, maxDimension: .greatestFiniteMagnitude),
                          let pool = adaptor.pixelBufferPool else {
                        return // skip undecodable frame
                    }
                    var pixelBuffer: CVPixelBuffer?
                    let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
                    guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
                        failed = true
                        return
                    }

                    // Scale (stretching by at most the even-rounding) to
                    // the video size and render straight into the buffer.
                    let extent = image.extent
                    let scaled = image.transformed(by: CGAffineTransform(
                        scaleX: CGFloat(width) / extent.width,
                        y: CGFloat(height) / extent.height))
                    context.render(scaled,
                                   to: buffer,
                                   bounds: CGRect(x: 0, y: 0, width: width, height: height),
                                   colorSpace: sRGB)

                    // 等待必须有上限：writer 卡住又不报错时 completion 永不回调，
                    // 调用方的 isStacking 会永久卡死
                    let waitDeadline = Date().addingTimeInterval(10)
                    while !input.isReadyForMoreMediaData {
                        if writer.status == .failed || writer.status == .cancelled
                            || Date() > waitDeadline {
                            failed = true
                            return
                        }
                        Thread.sleep(forTimeInterval: 0.01)
                    }
                    let time = CMTime(value: Int64(appended), timescale: fps)
                    if adaptor.append(buffer, withPresentationTime: time) {
                        appended += 1
                    } else {
                        failed = true
                    }
                }
            }

            if failed || appended == 0 {
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: outputURL)
                completion(nil)
                return
            }
            input.markAsFinished()
            writer.finishWriting {
                if writer.status == .completed {
                    completion(outputURL)
                } else {
                    try? FileManager.default.removeItem(at: outputURL)
                    completion(nil)
                }
            }
        }
    }

    // MARK: Helpers

    /// Decodes photo data honouring EXIF orientation, downscales to
    /// `maxDimension` on the longest side and normalises the extent
    /// origin to (0, 0).
    private static func decode(_ data: Data, maxDimension: CGFloat) -> CIImage? {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]),
              !image.extent.isInfinite, !image.extent.isEmpty else {
            return nil
        }
        var result = image
        let longest = max(image.extent.width, image.extent.height)
        if longest > maxDimension {
            let scale = maxDimension / longest
            result = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let origin = result.extent.origin
        if origin.x != 0 || origin.y != 0 {
            result = result.transformed(by: CGAffineTransform(translationX: -origin.x,
                                                              y: -origin.y))
        }
        return result.cropped(to: CGRect(origin: .zero, size: result.extent.size))
    }

    private static func smallCGImage(_ image: CIImage) -> CGImage? {
        var scaled = image
        if image.extent.width > alignmentWidth {
            let scale = alignmentWidth / image.extent.width
            scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let rect = scaled.extent.integral
        guard !rect.isEmpty else { return nil }
        return context.createCGImage(scaled, from: rect)
    }

    /// Translation that aligns `target` onto `reference`, with the
    /// translation components scaled from alignment-image pixels back to
    /// stacking-image pixels. Returns nil when Vision fails or reports an
    /// implausibly large shift (over a quarter of the frame), in which
    /// case the caller stacks the frame unaligned.
    private static func alignmentTransform(reference: CGImage,
                                           target: CGImage,
                                           scale: CGFloat) -> CGAffineTransform? {
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: target,
                                                              options: [:])
        let handler = VNImageRequestHandler(cgImage: reference, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first else { return nil }
        let transform = observation.alignmentTransform
        guard transform.tx.isFinite, transform.ty.isFinite,
              abs(transform.tx) <= CGFloat(reference.width) / 4,
              abs(transform.ty) <= CGFloat(reference.height) / 4 else {
            return nil
        }
        return CGAffineTransform(a: transform.a, b: transform.b,
                                 c: transform.c, d: transform.d,
                                 tx: transform.tx * scale,
                                 ty: transform.ty * scale)
    }

    private static func addition(_ background: CIImage, _ foreground: CIImage) -> CIImage? {
        guard let filter = CIFilter(name: "CIAdditionCompositing") else { return nil }
        filter.setValue(foreground, forKey: kCIInputImageKey)
        filter.setValue(background, forKey: kCIInputBackgroundImageKey)
        return filter.outputImage
    }

    private static func scale(_ image: CIImage, by factor: CGFloat) -> CIImage {
        guard let filter = CIFilter(name: "CIColorMatrix") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(CIVector(x: factor, y: 0, z: 0, w: 0), forKey: "inputRVector")
        filter.setValue(CIVector(x: 0, y: factor, z: 0, w: 0), forKey: "inputGVector")
        filter.setValue(CIVector(x: 0, y: 0, z: factor, w: 0), forKey: "inputBVector")
        filter.setValue(CIVector(x: 0, y: 0, z: 0, w: factor), forKey: "inputAVector")
        filter.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBiasVector")
        return filter.outputImage ?? image
    }
}
