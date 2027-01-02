import AVFoundation
import SwiftUI
import UIKit

/// 做封面：匯出好了之後從成品挑三格，選一張、改標題、存到照片。存的是一張和影片同尺寸的圖，影片不動。
struct CoverView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: CoverModel
    let log: (String) -> Void
    @FocusState private var typing: Bool

    init(request: CoverModel.Request, log: @escaping (String) -> Void) {
        _model = StateObject(wrappedValue: CoverModel(request: request))
        self.log = log
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                content
            }
            .navigationTitle("做封面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .onAppear {
            model.log = log
            model.start()
        }
        .tint(Theme.accent)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            VStack(spacing: 14) {
                ProgressView().tint(.white)
                Text("正在挑畫面")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("找臉清楚、眼睛張開的那幾格")
                    .font(.footnote)
                    .foregroundStyle(CutLook.text72)
            }
        case .failed(let message):
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.yellow)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
        case .ready:
            ScrollView {
                VStack(spacing: 16) {
                    preview
                    thumbnails
                    titleEditor
                    saveArea
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    // MARK: - 大圖

    private var preview: some View {
        let candidate: CoverCandidate? = model.candidates.indices.contains(model.selected)
            ? model.candidates[model.selected] : nil
        return CoverFrameView(image: candidate?.image, title: model.titleText, style: model.style,
                              canvas: model.canvas, face: candidate?.face, showsGrid: true)
            .frame(height: 400)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("封面預覽")
            .accessibilityValue(model.titleText ?? L("沒有標題"))
    }

    // MARK: - 三張候選

    private var thumbnails: some View {
        HStack(spacing: 10) {
            ForEach(Array(model.candidates.enumerated()), id: \.element.id) { index, candidate in
                let selected = index == model.selected
                Button {
                    model.selected = index
                } label: {
                    CoverFrameView(image: candidate.image, title: nil, style: model.style, canvas: model.canvas,
                                   face: nil, showsGrid: false)
                        .aspectRatio(model.canvas.width / max(1, model.canvas.height), contentMode: .fit)
                        .frame(height: 150)
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 3)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("第 \(index + 1) 張，\(CutTime.length(candidate.time))")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    // MARK: - 標題

    private var titleEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $model.showsTitle) {
                Text("加標題")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .toggleStyle(.switch)
            .tint(Theme.switchOn)
            .frame(minHeight: 44)
            if model.showsTitle {
                TextField("打一句標題", text: $model.title, axis: .vertical)
                    .lineLimit(1...2)
                    .focused($typing)
                    .font(.body)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("標題")
                Text("虛線框裡是 IG 個人頁會露出來的範圍，標題一定放在框裡。")
                    .font(.footnote)
                    .foregroundStyle(CutLook.text60)
            }
        }
    }

    // MARK: - 存

    private var saveArea: some View {
        VStack(spacing: 8) {
            CaptionWideButton(title: model.saving == .saved ? L("存好了") : L("存到照片"),
                              icon: model.saving == .saved ? "checkmark" : "photo",
                              prominent: true, busy: model.saving == .saving) {
                typing = false
                model.save()
            }
            .disabled(model.saving == .saving || model.saving == .saved)
            if let note = saveNote {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(model.saving == .saved ? CutLook.text72 : Color.yellow)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var saveNote: String? {
        switch model.saving {
        case .idle, .saving: return L("存一張跟影片一樣大的圖，影片不會改到。")
        case .saved: return L("封面在照片裡了。發片時選「從照片加入封面」就找得到。")
        case .denied: return L("沒有照片權限。到「設定」打開河馬相機的「加入照片」。")
        case .failed(let message): return L("沒存成功：\(message)")
        }
    }
}

/// 一張封面：畫面等比例放進框裡，標題用 CaptionRenderer.cover 畫（和存出來的同一批像素），
/// 照「框寬 ÷ 畫布寬」縮放。showsGrid 畫出 IG 個人頁 3:4 會露出來的範圍。
struct CoverFrameView: View {
    let image: UIImage?
    let title: String?
    let style: CaptionStyle
    let canvas: CGSize
    /// 這一格的臉，標題會避開。
    let face: CGRect?
    let showsGrid: Bool

    var body: some View {
        GeometryReader { geo in
            let fit: CGRect = AVMakeRect(aspectRatio: canvas, insideRect: CGRect(origin: .zero, size: geo.size))
            let ratio: CGFloat = fit.width / max(1, canvas.width)
            ZStack(alignment: .topLeading) {
                Color(white: 0.07)
                    .frame(width: fit.width, height: fit.height)
                    .position(x: fit.midX, y: fit.midY)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: fit.width, height: fit.height)
                        .clipped()
                        .position(x: fit.midX, y: fit.midY)
                }
                if showsGrid {
                    let safe: CGRect = CoverPick.gridSafeRect(canvas: canvas)
                    Rectangle()
                        .strokeBorder(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        .shadow(color: .black.opacity(0.7), radius: 0.5)
                        .frame(width: safe.width * ratio, height: safe.height * ratio)
                        .position(x: fit.minX + safe.midX * ratio, y: fit.minY + safe.midY * ratio)
                }
                if let title, let drawn = CaptionRenderer.cover(text: title, style: style, canvas: canvas,
                                                                avoiding: face) {
                    Image(decorative: drawn.image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: drawn.frame.width * ratio, height: drawn.frame.height * ratio)
                        .position(x: fit.minX + drawn.frame.midX * ratio, y: fit.minY + drawn.frame.midY * ratio)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}
