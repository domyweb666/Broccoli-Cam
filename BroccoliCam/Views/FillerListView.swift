import SwiftUI

/// 口頭禪清單（剪一剪頁的「找口頭禪」打開的半頁）。一處一列：時間、前後文、勾選。
/// 點字試聽那一處（播原片），勾了才剪；勾和不勾都是改剪一剪那一串剪法，所以復原、救回、匯出照舊。
/// 顏色、列的樣子照剪一剪頁（CutLook）。
struct FillerListView: View {
    @ObservedObject var model: CutEditorModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let found: [FillerWords.Candidate] = model.fillers
        VStack(spacing: 0) {
            header
            if found.isEmpty {
                empty
            } else {
                summary(found)
                list(found)
            }
        }
        .overlay(alignment: .bottom) {
            noteBubble
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(CutLook.sheet)
    }

    /// 標題置中，右邊「完成」。
    private var header: some View {
        ZStack {
            Text("口頭禪")
                .font(.headline)
                .foregroundStyle(Color.white)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 0) {
                Spacer(minLength: 4)
                CaptionTextButton(title: "完成") { dismiss() }
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 12)
        .frame(minHeight: 56)
    }

    /// 沒找到。辨識不一定會把「嗯」寫出來，所以不說「沒有口頭禪」。
    private var empty: some View {
        VStack(spacing: 8) {
            Text("這支沒找到口頭禪")
                .font(.headline)
                .foregroundStyle(.white.opacity(0.8))
            Text("辨識不一定會把「嗯」寫出來，沒找到不代表沒講。")
                .font(.footnote)
                .foregroundStyle(CutLook.text60)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 找到幾處，加一顆把還沒勾的「嗯」「呃」一次勾起來的鈕。「那個」「然後」不在裡面，要自己聽過再勾。
    private func summary(_ found: [FillerWords.Candidate]) -> some View {
        let cuts: [CaptionCut] = model.project.cuts
        let timeline: EditTimeline = model.timeline
        let sounds: [FillerWords.Candidate] = found.filter { item in
            item.kind == .sound && FillerWords.state(of: item, cuts: cuts, timeline: timeline) == .kept
        }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Text("找到 \(found.count) 處，要剪的再勾")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(CutLook.text85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !sounds.isEmpty {
                    CaptionTextButton(title: "嗯呃全選") { model.cutFillers(sounds) }
                        .padding(.trailing, -8)
                }
            }
            .frame(minHeight: 44)
            Text("點字可以試聽。「那個」「然後」常常是正常講話，聽過再勾。")
                .font(.caption)
                .foregroundStyle(CutLook.text60)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 8)
        }
        .padding(.horizontal, 16)
    }

    private func list(_ found: [FillerWords.Candidate]) -> some View {
        let cuts: [CaptionCut] = model.project.cuts
        let timeline: EditTimeline = model.timeline
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(found) { item in
                    row(item, FillerWords.state(of: item, cuts: cuts, timeline: timeline))
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// 一列加底下的分隔線。
    private func row(_ item: FillerWords.Candidate, _ state: FillerWords.State) -> some View {
        VStack(spacing: 0) {
            FillerRow(item: item, state: state,
                      onPlay: { model.audition(item) },
                      onToggle: { model.setFiller(item, cut: state != .cut) })
            Rectangle()
                .fill(CutLook.fill12)
                .frame(height: 0.5)
                .padding(.leading, 12)
        }
    }

    /// 剪一剪頁閃一下的字被這一頁蓋住了，在這裡也放一份。
    @ViewBuilder
    private var noteBubble: some View {
        if let note = model.note {
            Text(note)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(.black.opacity(0.8), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.2)))
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
                .allowsHitTesting(false)
        }
    }
}

/// 一處口頭禪：時間碼｜前後文（口頭禪那幾個字比較亮）｜勾選。點字試聽。
private struct FillerRow: View {
    let item: FillerWords.Candidate
    let state: FillerWords.State
    let onPlay: () -> Void
    let onToggle: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(CutTime.code(item.start))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CutLook.text60)
                VStack(alignment: .leading, spacing: 2) {
                    words
                        .font(.body)
                        .multilineTextAlignment(.leading)
                    if let hint {
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(CutLook.text60)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onPlay)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("試聽")
            Button(action: onToggle) {
                Image(systemName: state == .cut ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(state == .cut ? Theme.accent : CutLook.text60)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(state == .gone)
            .opacity(state == .gone ? 0.3 : 1)
            .accessibilityLabel("剪掉「\(item.text)」")
            .accessibilityValue(state == .cut ? "勾了" : "沒勾")
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
        .frame(minHeight: 56)
    }

    /// 前後文淡一點，口頭禪那幾個字白色加粗。
    private var words: Text {
        let before: Text = Text(item.before).foregroundStyle(CutLook.text60)
        let filler: Text = Text(item.text).foregroundStyle(Color.white).fontWeight(.semibold)
        let after: Text = Text(item.after).foregroundStyle(CutLook.text60)
        return Text("\(before)\(filler)\(after)")
    }

    /// 字下面那行小字。沒有要說的是 nil。
    private var hint: String? {
        if state == .gone { return "這段已經剪掉了" }
        if item.lineID == nil { return "句子之間單獨的一聲" }
        return nil
    }
}
