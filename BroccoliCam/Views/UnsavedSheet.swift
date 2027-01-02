import SwiftUI
import AVFoundation
import UIKit

/// 「上次沒存的影片」半頁清單（30-prototype-spec A6，研究 21 改善 2、40-decisions #2 #3 #4）。
/// 素材頁最上面那條按「處理」、或設定頁「上次沒存的影片」打開。
/// - 每支沒存的影片一列：「接著編輯」或點縮圖打開完成頁；「儲存到照片」「丟掉」。丟掉不再問，那一列變成「已丟掉・復原」。
/// - 收著的段落一張卡，寫出「接著錄」會改什麼。
/// - 最後一列「最近丟掉」：丟掉的影片和段落留 30 天，點進去可以放回來。
/// 要打開完成頁、接著錄的，先把這一頁收起來，由主畫面在收起後接手（onOpen、onResume 只記下要做什麼）。
struct UnsavedSheet: View {
    @ObservedObject var viewModel: RecordingViewModel
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    /// 收起來之後打開這支到完成頁。
    let onOpen: (String) -> Void
    /// 收起來之後接著錄收著的段落。
    let onResume: () -> Void

    /// 這一頁打開期間列過的影片，照順序；丟掉、存好的那一列留在原地改樣子，不跳走。
    @State private var rows: [SavedVideo] = []
    /// 這一頁裡丟掉的：檔名 → 最近丟掉那一筆的 id。
    @State private var dropped: [String: String] = [:]
    @State private var saving: Set<String> = []
    @State private var saved: Set<String> = []
    @State private var failures: [String: String] = [:]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if rows.isEmpty && viewModel.shelf == nil {
                        Text("沒有沒存的影片")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    }
                    ForEach(rows, id: \.file) { video in
                        videoCard(video)
                    }
                    if let parked = viewModel.shelf {
                        parkedCard(parked)
                    }
                    NavigationLink {
                        TrashList(viewModel: viewModel)
                    } label: {
                        trashRow
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(UndoToast.background.ignoresSafeArea())
            .navigationTitle("上次沒存的影片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .onAppear { syncRows() }
        .onChange(of: viewModel.videos) { _, _ in syncRows() }
    }

    /// 新出現的（例如從最近丟掉放回來的）接在後面；已經列過的不動。
    private func syncRows() {
        for video in viewModel.unsavedVideos where !rows.contains(where: { $0.file == video.file }) {
            rows.append(video)
        }
        // 從最近丟掉放回來了：那一列回到一般的樣子。
        for (file, _) in dropped where viewModel.videos.contains(where: { $0.file == file }) {
            dropped[file] = nil
        }
    }

    // MARK: - 影片

    private func videoCard(_ video: SavedVideo) -> some View {
        let file = video.file
        let isDropped: Bool = dropped[file] != nil
        let isSaved: Bool = saved.contains(file)
        let canOpen: Bool = !isDropped && !isSaved && viewModel.videos.contains { $0.file == file }
        return HStack(alignment: .top, spacing: 12) {
            Button {
                onOpen(file)
                dismiss()
            } label: {
                VideoThumb(url: TakeStore.shared.url(file))
                    .overlay {
                        if canOpen {
                            Image(systemName: "play.fill")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.9))
                                .shadow(radius: 2)
                        }
                    }
                    .opacity(isDropped ? 0.4 : 1)
            }
            .buttonStyle(.plain)
            .disabled(!canOpen)
            .accessibilityLabel("打開這支，\(UnsavedText.title(of: video, length: viewModel.lengths[file]))")

            VStack(alignment: .leading, spacing: 8) {
                if isDropped {
                    Text("已丟掉")
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.6))
                    SmallButton(title: L("復原"), tint: Theme.accent) {
                        if let id = dropped[file] { viewModel.restore([id]) }
                    }
                } else if isSaved {
                    Text(UnsavedText.title(of: video, length: viewModel.lengths[file]))
                        .font(.body)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Label("已儲存到照片", systemImage: "checkmark")
                        .font(.subheadline)
                        .foregroundStyle(Theme.good)
                } else {
                    Text(UnsavedText.title(of: video, length: viewModel.lengths[file]))
                        .font(.body)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    if video.isInPhotos == true {
                        Text("已存過照片，還能接著編輯")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    SmallButton(title: L("接著編輯"), tint: Theme.accent) {
                        onOpen(file)
                        dismiss()
                    }
                    .disabled(!canOpen || saving.contains(file))
                    // 一排放不下就上下排。
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { saveKeys(file) }
                        VStack(alignment: .leading, spacing: 0) { saveKeys(file) }
                    }
                    if let message = failures[file] {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.yellow)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(UnsavedText.cell, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func saveKeys(_ file: String) -> some View {
        SmallButton(title: saving.contains(file) ? L("儲存中…") : L("儲存到照片"), tint: .white) {
            save(file)
        }
        .disabled(saving.contains(file))
        SmallButton(title: L("丟掉"), tint: UnsavedText.danger) {
            if let id = viewModel.discardUnsaved(file) { dropped[file] = id }
        }
        .disabled(saving.contains(file))
    }

    private func save(_ file: String) {
        guard !saving.contains(file) else { return }
        saving.insert(file)
        failures[file] = nil
        viewModel.saveUnsaved(file) { error in
            saving.remove(file)
            if let error {
                // 第一句先講東西還在（研究 21 改善 5）。
                failures[file] = L("影片還在。\(error.localizedDescription)")
            } else {
                saved.insert(file)
            }
        }
    }

    // MARK: - 收著的段落

    private func parkedCard(_ parked: SavedSession) -> some View {
        let outlined: Bool = parked.pieces.contains { $0.isPoint }
        let change: String? = changeText(outlined: outlined)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "square.stack")
                .font(.title3)
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 54, height: 54)
                .background(UnsavedText.cell2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(outlined ? "收著的段落：\(parked.count) 段（提綱錄的）" : "收著的段落：\(parked.count) 段（全稿錄的）")
                    .font(.subheadline)
                    .foregroundStyle(.white)
                if let change {
                    Text(change)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                }
                SmallButton(title: L("接著錄"), tint: Theme.accent) {
                    onResume()
                    dismiss()
                }
                .disabled(viewModel.isBusy || viewModel.pending != nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(UnsavedText.cell, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// 「接著錄」會改什麼，例：「會切回全稿、打開分段錄影」。什麼都不改就不寫。
    private func changeText(outlined: Bool) -> String? {
        let target: PromptAmount = outlined ? .outline : .full
        let back: String? = settings.promptAmount != target ? target.label : nil
        let opens: Bool = !settings.segmentedRecording
        let live: Int = viewModel.liveCount
        switch (back, opens, live > 0) {
        case (nil, false, false):
            return nil
        case (nil, true, false):
            return L("會打開分段錄影")
        case (nil, false, true):
            return L("會現在錄的 \(live) 段先收起來")
        case (nil, true, true):
            return L("會打開分段錄影、現在錄的 \(live) 段先收起來")
        case (let back?, false, false):
            return L("會切回\(back)")
        case (let back?, true, false):
            return L("會切回\(back)、打開分段錄影")
        case (let back?, false, true):
            return L("會切回\(back)、現在錄的 \(live) 段先收起來")
        case (let back?, true, true):
            return L("會切回\(back)、打開分段錄影、現在錄的 \(live) 段先收起來")
        }
    }

    // MARK: - 最近丟掉

    private var trashRow: some View {
        HStack(spacing: 8) {
            Text(UnsavedText.trashSummary(viewModel.trash))
                .font(.subheadline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white.opacity(0.6))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .background(UnsavedText.cell, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// 最近丟掉：丟掉的影片和段落，30 天內可以放回來。
private struct TrashList: View {
    @ObservedObject var viewModel: RecordingViewModel

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text("丟掉的影片和段落留 \(TakeStore.keepDays) 天，之後自動刪掉。")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if viewModel.trash.isEmpty {
                    Text("沒有丟掉的東西")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                }
                ForEach(viewModel.trash) { item in
                    row(item)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(UndoToast.background.ignoresSafeArea())
        .navigationTitle("最近丟掉")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ item: TrashedItem) -> some View {
        HStack(alignment: .center, spacing: 12) {
            if let video = item.video {
                VideoThumb(url: TakeStore.shared.url(video.file))
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "square.stack")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 54, height: 54)
                    .background(UnsavedText.cell2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title(item))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.white)
                Text(UnsavedText.trashDetail(item))
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SmallButton(title: L("復原"), tint: Theme.accent) {
                viewModel.restore([item.id])
            }
            .disabled(viewModel.isBusy)
        }
        .padding(12)
        .background(UnsavedText.cell, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func title(_ item: TrashedItem) -> String {
        if let video = item.video {
            return UnsavedText.title(of: video, length: viewModel.lengths[video.file])
        }
        guard let session = item.session else { return "" }
        let outlined: Bool = session.pieces.contains { $0.isPoint }
        return outlined ? L("\(session.count) 段（提綱錄的）") : L("\(session.count) 段（全稿錄的）")
    }
}

/// 清單裡的小按鈕：看得到 36 高，點擊 44 高。
private struct SmallButton: View {
    let title: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 影片縮圖 54×72。在背景取一張，取不到就是灰底。
struct VideoThumb: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            UnsavedText.cell2
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: 54, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: url) {
            image = await Self.load(url)
        }
    }

    private static func load(_ url: URL) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 162, height: 216)
        guard let result = try? await generator.image(at: CMTime(seconds: 0.3, preferredTimescale: 600)) else {
            return nil
        }
        return UIImage(cgImage: result.image)
    }
}

/// 清單用的字和顏色。
enum UnsavedText {
    /// 卡片底 #2C2C2E。
    static let cell = Color(red: 44 / 255, green: 44 / 255, blue: 46 / 255)
    /// 第二層 #3A3A3C。
    static let cell2 = Color(red: 58 / 255, green: 58 / 255, blue: 60 / 255)
    /// 卡片上的危險字 #FF6961（在 #2C2C2E 上約 5:1）。
    static let danger = Color(red: 1, green: 105 / 255, blue: 97 / 255)

    /// 「昨天 22:14・0:42」。長度還沒量好就只寫時間。
    static func title(of video: SavedVideo, length: Double?) -> String {
        let time: String = dayTime(recordedDate(video.file))
        guard let length else { return time }
        return L("\(time)・\(ScriptSegments.formatDuration(length))")
    }

    /// 檔名裡記著開錄的時間（毫秒），讀不出來就看檔案的修改時間。
    static func recordedDate(_ file: String) -> Date {
        let name = file.replacingOccurrences(of: "broccoli-merged-", with: "")
            .replacingOccurrences(of: "broccoli-", with: "")
        if let stamp = name.split(separator: "-").first.flatMap({ Double($0) }) {
            return Date(timeIntervalSince1970: stamp / 1000)
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: TakeStore.shared.url(file).path)
        return (attributes?[.modificationDate] as? Date) ?? Date()
    }

    /// 「今天 09:05」「昨天 22:14」「12/3 22:14」。
    static func dayTime(_ date: Date) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = AppLanguage.code.hasPrefix("zh")
            ? Locale(identifier: "zh_Hant_TW") : Locale(identifier: AppLanguage.code)
        formatter.dateFormat = "HH:mm"
        let time: String = formatter.string(from: date)
        if calendar.isDateInToday(date) { return L("今天 \(time)") }
        if calendar.isDateInYesterday(date) { return L("昨天 \(time)") }
        formatter.dateFormat = "M/d"
        return "\(formatter.string(from: date)) \(time)"
    }

    /// 清單最下面那一列：「最近丟掉 2 支・留 30 天」；有段落就加「、5 段」。
    static func trashSummary(_ trash: [TrashedItem]) -> String {
        let videos: Int = trash.filter { $0.video != nil }.count
        let pieces: Int = trash.compactMap { $0.session?.count }.reduce(0, +)
        let days: Int = TakeStore.keepDays
        if pieces == 0 { return L("最近丟掉 \(videos) 支・留 \(days) 天") }
        if videos == 0 { return L("最近丟掉 \(pieces) 段・留 \(days) 天") }
        return L("最近丟掉 \(videos) 支、\(pieces) 段・留 \(days) 天")
    }

    /// 「今天 09:05 丟掉・還留 29 天」。
    static func trashDetail(_ item: TrashedItem) -> String {
        let left: Int = max(0, TakeStore.keepDays - (Calendar.current.dateComponents([.day], from: item.date, to: Date()).day ?? 0))
        return L("\(dayTime(item.date)) 丟掉・還留 \(left) 天")
    }
}
