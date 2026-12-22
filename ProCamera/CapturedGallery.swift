import SwiftUI
import AVKit
import ImageIO
import UIKit

/// 一项刚拍下的内容（照片数据或录像的沙盒副本），供 App 内画廊回看。
struct CapturedItem: Identifiable {
    enum Kind {
        case photo(Data)
        case video(URL)
    }

    let id = UUID()
    let kind: Kind
    let thumbnail: UIImage

    var isVideo: Bool {
        if case .video = kind { return true }
        return false
    }

    var photoData: Data? {
        if case .photo(let data) = kind { return data }
        return nil
    }

    var videoURL: URL? {
        if case .video(let url) = kind { return url }
        return nil
    }
}

/// 最近拍摄画廊：点左下角缩略图打开，网格列出最近 12 项。
struct GalleryView: View {
    let items: [CapturedItem]
    var availableLUTs: [CustomLUT] = []
    @State private var selected: CapturedItem?
    @Environment(\.dismiss) private var dismiss

    private let columns = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2)
    ]

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text("暂无最近拍摄")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 2) {
                            ForEach(items) { item in
                                Button {
                                    selected = item
                                } label: {
                                    ZStack(alignment: .bottomTrailing) {
                                        Image(uiImage: item.thumbnail)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(height: 112)
                                            .clipped()
                                        if item.isVideo {
                                            Image(systemName: "video.fill")
                                                .font(.caption)
                                                .foregroundColor(.white)
                                                .shadow(radius: 2)
                                                .padding(5)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(2)
                    }
                }
            }
            .navigationTitle("最近拍摄")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .fullScreenCover(item: $selected) { item in
                CapturedDetailView(item: item, availableLUTs: availableLUTs)
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// 单项查看：照片支持双指缩放+拖动浏览、分享、元数据查看、内置滤镜/自定义 LUT + 强度另存；
/// 录像支持系统播放器播放与分享。
struct CapturedDetailView: View {
    let item: CapturedItem
    var availableLUTs: [CustomLUT] = []

    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var decodedImage: UIImage?
    @State private var shareURL: URL?
    @State private var infoLine: String?
    @State private var showFilterSheet = false
    @State private var selectedFilter: PhotoFilter = .none
    @State private var selectedLUT: CustomLUT?
    @State private var filterIntensity: Double = 1.0
    @State private var filterMessage: String?
    @State private var isApplyingFilter = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch item.kind {
            case .photo:
                if let image = decodedImage {
                    ZoomableImage(image: image)
                }
            case .video:
                if let player {
                    VideoPlayer(player: player)
                        .ignoresSafeArea()
                }
            }
            VStack {
                HStack(spacing: 12) {
                    if let shareURL {
                        ShareLink(item: shareURL) {
                            Image(systemName: "square.and.arrow.up.circle.fill")
                                .font(.title2)
                                .foregroundColor(.white.opacity(0.9))
                        }
                    }
                    if let infoLine {
                        Text(infoLine)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white.opacity(0.85))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.45))
                            .clipShape(Capsule())
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundColor(.white.opacity(0.9))
                    }
                }
                .padding()
                Spacer()
                if item.photoData != nil {
                    filterBar
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if player == nil, case .video(let url) = item.kind {
                player = AVPlayer(url: url)
                shareURL = url
                infoLine = videoInfo(for: url)
            }
            if decodedImage == nil, let data = item.photoData {
                decodedImage = UIImage(data: data)
                infoLine = photoInfo(for: data)
                shareURL = writeTempShareFile(for: data)
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
            if item.photoData != nil, let url = shareURL {
                try? FileManager.default.removeItem(at: url)
            }
            shareURL = nil
        }
        .sheet(isPresented: $showFilterSheet) {
            filterSheet
        }
    }

    // MARK: - 照片滤镜另存

    private var filterBar: some View {
        VStack(spacing: 8) {
            if let filterMessage {
                Text(filterMessage)
                    .font(.caption.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.6))
                    .clipShape(Capsule())
            }
            Button {
                showFilterSheet = true
            } label: {
                Label("滤镜 / LUT 另存", systemImage: "wand.and.stars")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.2))
                    .clipShape(Capsule())
            }
            .disabled(isApplyingFilter)
        }
        .padding(.bottom, 24)
    }

    private var filterSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("选择滤镜或 LUT（另存为新照片）")
                .font(.headline)
                .foregroundColor(.white)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PhotoFilter.allCases.filter { $0 != .none }) { filter in
                        let isSelected = selectedLUT == nil && selectedFilter == filter
                        Button {
                            selectedFilter = filter
                            selectedLUT = nil
                            CameraHaptics.selection()
                        } label: {
                            Text(filter.label)
                                .font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(isSelected ? Color.yellow : Color.white.opacity(0.16))
                                .foregroundColor(isSelected ? .black : .white)
                                .clipShape(Capsule())
                        }
                        .disabled(isApplyingFilter)
                    }
                    ForEach(availableLUTs) { lut in
                        let isSelected = selectedLUT?.id == lut.id
                        Button {
                            selectedFilter = .none
                            selectedLUT = lut
                            CameraHaptics.selection()
                        } label: {
                            Text(lut.name)
                                .font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(isSelected ? Color.yellow : Color.white.opacity(0.16))
                                .foregroundColor(isSelected ? .black : .white)
                                .clipShape(Capsule())
                        }
                        .disabled(isApplyingFilter)
                    }
                }
            }

            HStack(spacing: 10) {
                Text("强度")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                ThinSlider(value: $filterIntensity, range: 0...1, step: 0.05)
                Text("\(Int((filterIntensity * 100).rounded()))%")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(.white)
                    .frame(width: 40, alignment: .trailing)
            }

            if isApplyingFilter {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在处理并保留 EXIF…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            HStack(spacing: 12) {
                Button("取消") { showFilterSheet = false }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.14))
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                    .disabled(isApplyingFilter)

                Button("保存副本") {
                    applySelectedFilter()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background((selectedFilter != .none || selectedLUT != nil)
                            ? Color.yellow : Color.white.opacity(0.2))
                .foregroundColor((selectedFilter != .none || selectedLUT != nil)
                                 ? .black : .white.opacity(0.5))
                .fontWeight(.semibold)
                .clipShape(Capsule())
                .disabled(isApplyingFilter || (selectedFilter == .none && selectedLUT == nil))
            }
        }
        .padding(20)
        .background(Color(UIColor.systemBackground))
        .presentationDetents([.height(290)])
        .preferredColorScheme(.dark)
    }

    private func applySelectedFilter() {
        guard let data = item.photoData, (selectedFilter != .none || selectedLUT != nil) else { return }
        let chosenFilter = selectedFilter
        let chosenLUT = selectedLUT
        let chosenIntensity = Float(filterIntensity)

        isApplyingFilter = true
        filterMessage = nil
        // 全尺寸滤镜重编码是重活，放全局队列，别堵主线程（ProgressView 也才转得起来）
        DispatchQueue.global(qos: .userInitiated).async {
            guard let filtered = FilterEngine.filteredPhotoData(
                data, filter: chosenFilter, lut: chosenLUT, intensity: chosenIntensity
            ) else {
                DispatchQueue.main.async {
                    isApplyingFilter = false
                    filterMessage = "滤镜处理失败"
                    showFilterSheet = false
                }
                return
            }
            PhotoSaver.savePhoto(data: filtered) { success, errorMessage in
                DispatchQueue.main.async {
                    isApplyingFilter = false
                    showFilterSheet = false
                    if success {
                        CameraHaptics.success()
                        filterMessage = "已保存滤镜照片到相册"
                    } else {
                        CameraHaptics.warning()
                        filterMessage = errorMessage ?? "保存失败，请检查相册权限"
                    }
                }
            }
        }
    }

    // MARK: - 元数据与分享临时文件

    private func photoInfo(for data: Data) -> String {
        let mb = Double(data.count) / (1024.0 * 1024.0)
        let sizeText = String(format: "%.1f MB", mb)
        if let src = CGImageSourceCreateWithData(data as CFData, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any],
           let w = props[kCGImagePropertyPixelWidth as String] as? Int,
           let h = props[kCGImagePropertyPixelHeight as String] as? Int {
            return "\(w)×\(h) · \(sizeText)"
        }
        return sizeText
    }

    private func videoInfo(for url: URL) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let bytes = (attrs[.size] as? NSNumber)?.doubleValue else { return nil }
        return String(format: "视频 · %.1f MB", bytes / (1024.0 * 1024.0))
    }

    private func writeTempShareFile(for data: Data) -> URL? {
        let ext = isJPEG(data) ? "jpg" : "heic"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("share-\(UUID().uuidString)")
            .appendingPathExtension(ext)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private func isJPEG(_ data: Data) -> Bool {
        data.count >= 2 && data[data.startIndex] == 0xFF && data[data.index(after: data.startIndex)] == 0xD8
    }
}

/// 支持双指缩放、双击 1×/2.5× 切换，以及放大后受边界约束的拖动手势。
struct ZoomableImage: View {
    let image: UIImage
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: geo.size.width, height: geo.size.height)
                .scaleEffect(scale)
                .offset(offset)
                .contentShape(Rectangle())
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            scale = min(max(1, lastScale * value), 6)
                            offset = clampedOffset(offset, scale: scale, in: geo.size)
                        }
                        .onEnded { _ in
                            lastScale = scale
                            if scale <= 1.01 {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    scale = 1
                                    lastScale = 1
                                    offset = .zero
                                    lastOffset = .zero
                                }
                            } else {
                                lastOffset = offset
                            }
                        }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 5)
                        .onChanged { value in
                            guard scale > 1.01 else { return }
                            let proposed = CGSize(
                                width: lastOffset.width + value.translation.width,
                                height: lastOffset.height + value.translation.height
                            )
                            offset = clampedOffset(proposed, scale: scale, in: geo.size)
                        }
                        .onEnded { _ in
                            lastOffset = offset
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                        if scale > 1.01 {
                            scale = 1
                            lastScale = 1
                            offset = .zero
                            lastOffset = .zero
                        } else {
                            scale = 2.5
                            lastScale = 2.5
                            offset = .zero
                            lastOffset = .zero
                        }
                    }
                }
        }
    }

    private func clampedOffset(_ raw: CGSize, scale: CGFloat, in container: CGSize) -> CGSize {
        let maxX = max(0, (container.width * (scale - 1)) / 2)
        let maxY = max(0, (container.height * (scale - 1)) / 2)
        return CGSize(
            width: min(max(raw.width, -maxX), maxX),
            height: min(max(raw.height, -maxY), maxY)
        )
    }
}
