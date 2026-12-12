import Photos
import UIKit

/// 照片归档 —— 对应 Android 版 domain 层的 PhotoSaver：
/// 拍完的照片/录像统一存入系统相册，并归档到名为 "ProCamera" 的相簿
/// （Android 版对应 Pictures/ProCamera 目录）。
enum PhotoSaver {
    static let albumName = "ProCamera"

    static func savePhoto(data: Data, completion: ((Bool) -> Void)? = nil) {
        performSave(completion: completion) { request in
            request.addResource(with: .photo, data: data, options: nil)
        }
    }

    static func saveVideo(fileURL: URL, completion: ((Bool) -> Void)? = nil) {
        performSave(completion: completion) { request in
            request.addResource(with: .video, fileURL: fileURL, options: nil)
        }
    }

    /// Live Photo：静态图 data + 配对视频文件。
    /// 注意：两份资源必须带相同的 content identifier 元数据
    /// （照片的 MakerApple 17 / 视频的 com.apple.quicktime.content.identifier），
    /// 否则系统只会存成普通照片+视频——标识的写入由拍摄侧（CameraManager）负责，
    /// 这里只做归档。
    static func saveLivePhoto(photoData: Data, movieURL: URL, completion: ((Bool) -> Void)? = nil) {
        performSave(completion: completion) { request in
            request.addResource(with: .photo, data: photoData, options: nil)
            request.addResource(with: .pairedVideo, fileURL: movieURL, options: nil)
        }
    }

    /// Bayer RAW（DNG）保存：按 Apple 文档 DNG 作 .photo 主资源、
    /// HEIF 作 .alternatePhoto（相册才认作 RAW 并给 RAW 编辑入口）。
    static func saveRawPair(heifData: Data?, dngData: Data, completion: ((Bool) -> Void)? = nil) {
        performSave(completion: completion) { request in
            request.addResource(with: .photo, data: dngData, options: nil)
            if let heifData = heifData {
                request.addResource(with: .alternatePhoto, data: heifData, options: nil)
            }
        }
    }

    // MARK: - 公共归档逻辑

    /// 授权 → 取/建相簿 → 创建资产并加入相簿。四种保存共用这一条路，
    /// 各自只提供往 PHAssetCreationRequest 里塞资源的闭包。
    private static func performSave(
        completion: ((Bool) -> Void)?,
        configure: @escaping (PHAssetCreationRequest) -> Void
    ) {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
            guard status == .authorized || status == .limited else {
                // readWrite 被拒时退 addOnly 只存资产（不入相簿），不整张丢
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { addStatus in
                    guard addStatus == .authorized || addStatus == .limited else {
                        completion?(false)
                        return
                    }
                    saveAssetOnly(configure: configure, completion: completion)
                }
                return
            }
            fetchOrCreateAlbum { album in
                PHPhotoLibrary.shared().performChanges({
                    let request = PHAssetCreationRequest.forAsset()
                    configure(request)
                    if let album = album,
                       let placeholder = request.placeholderForCreatedAsset,
                       let albumChange = PHAssetCollectionChangeRequest(for: album) {
                        albumChange.addAssets([placeholder] as NSArray)
                    }
                }, completionHandler: { ok, _ in
                    if ok {
                        completion?(true)
                    } else {
                        // 入相簿失败（如 limited 下相簿不可写）不能拖垮整张：
                        // 降级只存资产重试一次
                        saveAssetOnly(configure: configure, completion: completion)
                    }
                })
            }
        }
    }

    private static func saveAssetOnly(
        configure: @escaping (PHAssetCreationRequest) -> Void,
        completion: ((Bool) -> Void)?
    ) {
        PHPhotoLibrary.shared().performChanges({
            let request = PHAssetCreationRequest.forAsset()
            configure(request)
        }, completionHandler: { ok, _ in
            completion?(ok)
        })
    }

    private static func fetchOrCreateAlbum(completion: @escaping (PHAssetCollection?) -> Void) {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", albumName)
        if let existing = PHAssetCollection.fetchAssetCollections(
            with: .album, subtype: .any, options: options
        ).firstObject {
            completion(existing)
            return
        }
        PHPhotoLibrary.shared().performChanges({
            PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumName)
        }, completionHandler: { _, _ in
            let created = PHAssetCollection.fetchAssetCollections(
                with: .album, subtype: .any, options: options
            ).firstObject
            completion(created)
        })
    }
}
