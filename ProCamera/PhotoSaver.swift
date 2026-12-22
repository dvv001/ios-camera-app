import Photos
import UIKit
import UniformTypeIdentifiers

/// 照片归档 —— 对应 Android 版 domain 层的 PhotoSaver：
/// 拍完的照片/录像统一存入系统相册，并归档到名为 "ProCamera" 的相簿
/// （Android 版对应 Pictures/ProCamera 目录）。
enum PhotoSaver {
    static let albumName = "ProCamera"

    /// 串行化相簿查找/创建，避免连拍并发保存时建出多个同名 "ProCamera" 相簿。
    private static let albumQueue = DispatchQueue(label: "com.example.procamera.photosaver.album")
    private static var cachedAlbumLocalIdentifier: String?

    static func savePhoto(data: Data, completion: ((Bool, String?) -> Void)? = nil) {
        performSave(completion: completion) { request in
            request.addResource(with: .photo, data: data, options: nil)
        }
    }

    static func saveVideo(fileURL: URL, completion: ((Bool, String?) -> Void)? = nil) {
        performSave(completion: completion) { request in
            let options = PHAssetResourceCreationOptions()
            // 不能设 shouldMoveFile = true：若入相簿失败需要降级走 saveAssetOnly 重试，
            // 原文件必须保留到整个保存回调结束由调用方统一删除。
            options.shouldMoveFile = false
            request.addResource(with: .video, fileURL: fileURL, options: options)
        }
    }

    /// Live Photo：静态图 data + 配对视频文件。
    /// 注意：两份资源必须带相同的 content identifier 元数据
    /// （照片的 MakerApple 17 / 视频的 com.apple.quicktime.content.identifier），
    /// 否则系统只会存成普通照片+视频——标识的写入由拍摄侧（CameraManager）负责，
    /// 这里只做归档。
    static func saveLivePhoto(
        photoData: Data,
        movieURL: URL,
        completion: ((Bool, String?) -> Void)? = nil
    ) {
        performSave(completion: completion) { request in
            request.addResource(with: .photo, data: photoData, options: nil)
            let videoOptions = PHAssetResourceCreationOptions()
            videoOptions.shouldMoveFile = false
            request.addResource(with: .pairedVideo, fileURL: movieURL, options: videoOptions)
        }
    }

    /// Bayer RAW（DNG）保存：
    /// 真实设备上把 DNG 和 HEIF 同时用 `data:` 传给 PHAssetCreationRequest 会触发 Error 3300；
    /// 按 Apple 文档把 DNG 写到临时 `.dng` 文件后用 `fileURL:` 传入，并在整个归档
    /// （含入相簿失败降级重试）结束后再清理临时文件。
    /// 有 HEIF 时 HEIF 作 `.photo` 主资源（相册缩略图方向与 HDR 兼容最好），
    /// DNG 作 `.alternatePhoto`；纯 RAW 时 DNG 作 `.photo` 主资源。
    static func saveRawPair(
        heifData: Data?,
        dngData: Data,
        completion: ((Bool, String?) -> Void)? = nil
    ) {
        let tempDNGURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("procamera-\(UUID().uuidString)")
            .appendingPathExtension("dng")
        do {
            try dngData.write(to: tempDNGURL, options: .atomic)
        } catch {
            completion?(false, "RAW 临时文件写入失败：\(error.localizedDescription)")
            return
        }

        performSave(
            completion: { ok, message in
                try? FileManager.default.removeItem(at: tempDNGURL)
                completion?(ok, message)
            },
            configure: { request in
                let dngOptions = PHAssetResourceCreationOptions()
                dngOptions.shouldMoveFile = false
                dngOptions.uniformTypeIdentifier = UTType.rawImage.identifier
                if let heifData = heifData {
                    request.addResource(with: .photo, data: heifData, options: nil)
                    request.addResource(with: .alternatePhoto, fileURL: tempDNGURL, options: dngOptions)
                } else {
                    request.addResource(with: .photo, fileURL: tempDNGURL, options: dngOptions)
                }
            }
        )
    }

    // MARK: - 公共归档逻辑

    /// 授权 → 取/建相簿 → 创建资产并加入相簿。四种保存共用这一条路，
    /// 各自只提供往 PHAssetCreationRequest 里塞资源的闭包。
    private static func performSave(
        completion: ((Bool, String?) -> Void)?,
        configure: @escaping (PHAssetCreationRequest) -> Void
    ) {
        let currentReadWrite = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if currentReadWrite == .authorized || currentReadWrite == .limited {
            saveIntoAlbum(configure: configure, completion: completion)
            return
        }

        if currentReadWrite == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                if status == .authorized || status == .limited {
                    saveIntoAlbum(configure: configure, completion: completion)
                } else {
                    fallbackAddOnly(configure: configure, completion: completion)
                }
            }
            return
        }

        // readWrite 被拒/受限时退 addOnly 只存资产（不入相簿），不整张丢
        fallbackAddOnly(configure: configure, completion: completion)
    }

    private static func fallbackAddOnly(
        configure: @escaping (PHAssetCreationRequest) -> Void,
        completion: ((Bool, String?) -> Void)?
    ) {
        let addStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if addStatus == .authorized || addStatus == .limited {
            saveAssetOnly(configure: configure, completion: completion)
            return
        }
        guard addStatus == .notDetermined else {
            completion?(false, "相册权限未开启，请到系统设置里允许 ProCamera 访问相册。")
            return
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                completion?(false, "相册权限未开启，请到系统设置里允许 ProCamera 访问相册。")
                return
            }
            saveAssetOnly(configure: configure, completion: completion)
        }
    }

    private static func saveIntoAlbum(
        configure: @escaping (PHAssetCreationRequest) -> Void,
        completion: ((Bool, String?) -> Void)?
    ) {
        fetchOrCreateAlbum { album in
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                configure(request)
                if let album = album,
                   let placeholder = request.placeholderForCreatedAsset,
                   let albumChange = PHAssetCollectionChangeRequest(for: album) {
                    albumChange.addAssets([placeholder] as NSArray)
                }
            }, completionHandler: { ok, error in
                if ok {
                    completion?(true, nil)
                } else {
                    // 若缓存的相簿已被用户在系统相册删除，清掉缓存并降级只存资产
                    if album != nil {
                        albumQueue.async { cachedAlbumLocalIdentifier = nil }
                    }
                    saveAssetOnly(configure: configure) { retryOK, retryMessage in
                        if retryOK {
                            completion?(true, nil)
                        } else {
                            completion?(false, retryMessage ?? error?.localizedDescription)
                        }
                    }
                }
            })
        }
    }

    private static func saveAssetOnly(
        configure: @escaping (PHAssetCreationRequest) -> Void,
        completion: ((Bool, String?) -> Void)?
    ) {
        PHPhotoLibrary.shared().performChanges({
            let request = PHAssetCreationRequest.forAsset()
            configure(request)
        }, completionHandler: { ok, error in
            completion?(ok, error?.localizedDescription)
        })
    }

    private static func fetchOrCreateAlbum(completion: @escaping (PHAssetCollection?) -> Void) {
        albumQueue.async {
            if let cachedID = cachedAlbumLocalIdentifier,
               let cached = PHAssetCollection.fetchAssetCollections(
                   withLocalIdentifiers: [cachedID], options: nil
               ).firstObject {
                completion(cached)
                return
            }

            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "title = %@", albumName)
            if let existing = PHAssetCollection.fetchAssetCollections(
                with: .album, subtype: .any, options: options
            ).firstObject {
                cachedAlbumLocalIdentifier = existing.localIdentifier
                completion(existing)
                return
            }

            var placeholderID: String?
            do {
                try PHPhotoLibrary.shared().performChangesAndWait {
                    let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(
                        withTitle: albumName
                    )
                    placeholderID = request.placeholderForCreatedAssetCollection.localIdentifier
                }
            } catch {
                completion(nil)
                return
            }

            let created: PHAssetCollection?
            if let id = placeholderID {
                created = PHAssetCollection.fetchAssetCollections(
                    withLocalIdentifiers: [id], options: nil
                ).firstObject
            } else {
                created = PHAssetCollection.fetchAssetCollections(
                    with: .album, subtype: .any, options: options
                ).firstObject
            }
            cachedAlbumLocalIdentifier = created?.localIdentifier
            completion(created)
        }
    }
}
