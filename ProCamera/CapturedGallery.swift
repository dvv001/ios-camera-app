import SwiftUI
import AVKit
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
}

/// 最近拍摄画廊：点左下角缩略图打开，网格列出最近 12 项。
struct GalleryView: View {
    let items: [CapturedItem]
    @State private var selected: CapturedItem?
    @Environment(\.dismiss) private var dismiss

    private let columns = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2)
    ]

    var body: some View {
        NavigationView {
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
                                    .frame(height: 110)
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
            .navigationTitle("最近拍摄")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(item: $selected) { item in
                CapturedDetailView(item: item)
            }
        }
    }
}

/// 单项查看：照片可双指放大/双击放大并可套滤镜另存，录像用系统播放器播放。
struct CapturedDetailView: View {
    let item: CapturedItem
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var decodedImage: UIImage?
    @State private var showFilterSheet = false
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
                HStack {
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title)
                            .foregroundColor(.white)
                    }
                }
                .padding()
                Spacer()
                if item.photoData != nil {
                    filterBar
                }
            }
        }
        .onAppear {
            // body 重算不重建播放器/不重复解码全图
            if player == nil, case .video(let url) = item.kind {
                player = AVPlayer(url: url)
            }
            if decodedImage == nil, let data = item.photoData {
                decodedImage = UIImage(data: data)
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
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
                    .background(Color.black.opacity(0.55))
                    .clipShape(Capsule())
            }
            Button {
                showFilterSheet = true
            } label: {
                Label("滤镜", systemImage: "wand.and.stars")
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
            Text("选择滤镜（另存为新照片）")
                .font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PhotoFilter.allCases) { filter in
                        Button {
                            applyFilter(filter)
                        } label: {
                            Text(filter.label)
                                .font(.caption.bold())
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color.white.opacity(0.15))
                                .clipShape(Capsule())
                        }
                        .disabled(isApplyingFilter)
                    }
                }
            }
            if isApplyingFilter {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在处理…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            Spacer()
            Button("取消") { showFilterSheet = false }
                .frame(maxWidth: .infinity)
                .disabled(isApplyingFilter)
        }
        .padding(20)
        .presentationDetents([.medium])
    }

    private func applyFilter(_ filter: PhotoFilter) {
        guard let data = item.photoData else { return }
        isApplyingFilter = true
        filterMessage = nil
        // 全尺寸滤镜重编码是重活，放全局队列，别堵主线程（ProgressView 也才转得起来）
        DispatchQueue.global(qos: .userInitiated).async {
            guard let filtered = FilterEngine.filteredPhotoData(data, filter: filter, lut: nil) else {
                DispatchQueue.main.async {
                    isApplyingFilter = false
                    filterMessage = "滤镜处理失败"
                    showFilterSheet = false
                }
                return
            }
            PhotoSaver.savePhoto(data: filtered) { success in
                DispatchQueue.main.async {
                    isApplyingFilter = false
                    showFilterSheet = false
                    filterMessage = success ? "已保存滤镜照片到相册" : "保存失败，请检查相册权限"
                }
            }
        }
    }
}

struct ZoomableImage: View {
    let image: UIImage
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .scaleEffect(scale)
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        scale = max(1, lastScale * value)
                    }
                    .onEnded { _ in
                        lastScale = scale
                    }
            )
            .onTapGesture(count: 2) {
                scale = scale > 1 ? 1 : 2.5
                lastScale = scale
            }
    }
}
