import ImageIO
import PhotosUI
import SwiftUI
import UIKit

/// 送出前選好的圖：壓好的 JPEG＋預覽
struct SupportChatAttachment {
    let jpeg: Data
    let preview: UIImage
}

/// 附圖送出前的處理：轉成 JPEG、長邊不超過 2048、壓到 5MB 以內（HEIC 也在這裡轉掉）。
/// 從像素重新編碼，照片裡的拍攝地點等資訊不會跟著送出去
enum SupportChatImagePrep {
    static let maxSide: CGFloat = 2048
    /// 官網上限 5MB（5×1024×1024），留一點給文字欄位
    static let maxBytes = 5_000_000
    private static let qualities: [CGFloat] = [0.8, 0.6, 0.4]
    /// 壓到最低品質還太大時，長邊每次縮成 3/4，縮到這裡還不行就放棄
    private static let minSide: CGFloat = 512

    /// 相簿選的那一張讀進來、在背景壓好；讀不進來回 nil
    static func attachment(from item: PhotosPickerItem) async -> SupportChatAttachment? {
        guard let raw = try? await item.loadTransferable(type: Data.self) else {
            return nil
        }
        let compressed = await Task.detached(priority: .userInitiated) {
            Self.jpeg(from: raw)
        }.value
        guard let compressed, let preview = UIImage(data: compressed) else {
            return nil
        }
        return SupportChatAttachment(jpeg: compressed, preview: preview)
    }

    static func jpeg(from data: Data) -> Data? {
        var side = maxSide
        while side >= minSide {
            guard let image = downsample(data, maxSide: side) else {
                return nil
            }
            for quality in qualities {
                if let encoded = image.jpegData(compressionQuality: quality), encoded.count <= maxBytes {
                    return encoded
                }
            }
            side *= 0.75
        }
        return nil
    }

    /// ImageIO 直接縮到長邊 maxSide（比原圖小就不放大），順便照 EXIF 轉正
    private static func downsample(_ data: Data, maxSide: CGFloat) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}

/// 訊息裡的一張縮圖（自己的、多米的都一樣）
struct SupportChatThumbnail: View {
    let image: UIImage
    let style: SupportChatStyle

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: SupportChatMetric.thumbWidth, maxHeight: SupportChatMetric.thumbHeight)
            .clipShape(RoundedRectangle(cornerRadius: SupportChatMetric.radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: SupportChatMetric.radius, style: .continuous)
                    .stroke(style.separator, lineWidth: 1)
            }
    }
}

/// 官網上的附圖：要帶代碼自己抓（AsyncImage 帶不了 Authorization 標頭）。點了全螢幕看
@MainActor
struct SupportChatRemoteImage: View {
    let path: String
    let client: SupportChatClient
    let style: SupportChatStyle
    let onOpen: (UIImage) -> Void

    @State private var image: UIImage?
    @State private var failed = false
    /// 點「再試」時加一，讓 task 重跑
    @State private var attempt = 0

    var body: some View {
        content
            .task(id: attempt) {
                await load()
            }
    }

    @ViewBuilder private var content: some View {
        if let image {
            Button {
                onOpen(image)
            } label: {
                SupportChatThumbnail(image: image, style: style)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(SupportChatText.image)
            .accessibilityHint(SupportChatText.openImageHint)
        } else if failed {
            Button {
                failed = false
                attempt += 1
            } label: {
                placeholder {
                    Label(SupportChatText.imageFailed, systemImage: "photo")
                        .font(style.footnoteFont)
                        .foregroundStyle(style.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(SupportChatMetric.gapM)
                }
            }
            .buttonStyle(.plain)
        } else {
            placeholder {
                ProgressView()
            }
        }
    }

    private func placeholder(@ViewBuilder _ inner: () -> some View) -> some View {
        let side = SupportChatMetric.thumbWidth * 0.6
        return inner()
            .frame(width: side, height: side)
            .background(
                style.surfaceMuted,
                in: RoundedRectangle(cornerRadius: SupportChatMetric.radius, style: .continuous)
            )
    }

    private func load() async {
        if let cached = SupportChatImageCache.image(for: path) {
            image = cached
            return
        }
        do {
            let data = try await client.image(at: path)
            guard let decoded = UIImage(data: data) else {
                failed = true
                return
            }
            SupportChatImageCache.store(decoded, for: path)
            image = decoded
        } catch {
            // 離開畫面時取消的不算失敗
            failed = SupportChatError.wrap(error) != .cancelled
        }
    }
}

/// 點縮圖打開的那張圖（全螢幕的資料全放在這裡，不另外放 @State）
struct SupportChatViewedImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// 全螢幕看圖：黑底、圖照比例放滿，右上角關閉
struct SupportChatImageViewer: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black
                .ignoresSafeArea()
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(SupportChatText.image)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .dynamicTypeSize(...SupportChatMetric.iconTypeCap)
                    .foregroundStyle(.white)
                    .frame(width: SupportChatMetric.touch, height: SupportChatMetric.touch)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(SupportChatText.close)
            .padding(SupportChatMetric.gapL)
        }
    }
}
