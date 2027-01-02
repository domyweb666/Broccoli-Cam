import SwiftUI
import UIKit

/// 口頭禪一個字一組：「嗯」4 處、「那個」2 處。連著的「嗯嗯」算「嗯」。
struct FillerGroup: Identifiable {
    let word: String
    let kind: FillerWords.Kind
    var items: [FillerWords.Candidate]

    var id: String { word }

    /// 語助詞排前面，再照第一次出現的先後。
    static func make(_ found: [FillerWords.Candidate]) -> [FillerGroup] {
        var groups: [FillerGroup] = []
        for item in found {
            let word: String = item.kind == .sound ? sound(item.text) : item.text
            if let index = groups.firstIndex(where: { $0.word == word }) {
                groups[index].items.append(item)
            } else {
                groups.append(FillerGroup(word: word, kind: item.kind, items: [item]))
            }
        }
        return groups.filter { $0.kind == .sound } + groups.filter { $0.kind == .phrase }
    }

    /// 「嗯嗯」算「嗯」；英文是整個單字，「um, uh」算「um」，不能只拿一個字母。
    private static func sound(_ text: String) -> String {
        guard let first = text.first, first.isASCII, first.isLetter else { return String(text.prefix(1)) }
        return text.prefix { $0.isASCII && $0.isLetter }.lowercased()
    }
}

/// 口頭禪（剪一剪頁上面那顆「嗯、那個」打開的半頁）。上面選字，一次選起來；下面一處一列，先聽再按剪刀選。
/// 一開始都不選。按「剪掉 N 個」才真的剪，算一步復原；已經剪掉的在這裡也能救回。
struct FillerListView: View {
    @ObservedObject var model: CutEditorModel
    let onDone: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 選起來要剪的（Candidate.id）。
    @State private var picks: Set<String> = []

    var body: some View {
        let found: [FillerWords.Candidate] = model.fillers
        if found.isEmpty {
            empty
        } else {
            chooser(found)
        }
    }

    /// 沒找到。辨識不一定會把「嗯」寫出來，所以不說「沒有口頭禪」。
    /// 日文、韓文根本還不會找，要講清楚，不能讓人以為找過了。
    private var empty: some View {
        let language: SpokenLanguage = model.project.spokenLanguage
        return VStack(spacing: 8) {
            Text(language.findsFillers ? L("這支沒找到口頭禪") : L("\(language.name)還不會找口頭禪"))
                .font(.headline)
                .foregroundStyle(.white.opacity(0.8))
            Text(emptyNote(language))
                .font(.footnote)
                .foregroundStyle(CutLook.text60)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }

    private func emptyNote(_ language: SpokenLanguage) -> String {
        guard language.findsFillers else { return L("要剪掉的話，先聽一遍，再自己剪。") }
        return language.usesWords
            ? L("辨識不一定會把「um」寫出來，沒找到不代表沒講。")
            : L("辨識不一定會把「嗯」寫出來，沒找到不代表沒講。")
    }

    private func chooser(_ found: [FillerWords.Candidate]) -> some View {
        let kept: [FillerWords.Candidate] = model.keptFillers(found)
        let picked: [FillerWords.Candidate] = kept.filter { picks.contains($0.id) }
        return VStack(spacing: 16) {
            if !kept.isEmpty {
                chips(FillerGroup.make(kept))
            }
            if let phrase = picked.first(where: { $0.kind == .phrase }) {
                Text("「\(phrase.text)」常常是正常講話，先聽過再剪。")
                    .font(.footnote)
                    .foregroundStyle(CutLook.text72)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            list(found)
            WideKey(picked.isEmpty ? L("先選要剪的") : L("剪掉 \(picked.count) 個"), icon: "scissors") {
                model.cutFillers(picked)
                onDone()
            }
            .disabled(picked.isEmpty)
        }
    }

    // MARK: - 選字

    private func chips(_ groups: [FillerGroup]) -> some View {
        let least: CGFloat = dynamicTypeSize.isAccessibilitySize ? 150 : 100
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: least), spacing: 10)], spacing: 10) {
            ForEach(groups) { group in
                chip(group)
            }
        }
    }

    private func chip(_ group: FillerGroup) -> some View {
        let ids: Set<String> = Set(group.items.map(\.id))
        let isOn: Bool = ids.isSubset(of: picks)
        return Button {
            if isOn {
                picks.subtract(ids)
            } else {
                picks.formUnion(ids)
            }
        } label: {
            HStack(spacing: 8) {
                Text(group.word)
                    .fontWeight(.medium)
                Text("\(ids.count)")
                    .fontWeight(.bold)
                    .monospacedDigit()
            }
            .font(.body)
            .lineLimit(1)
            .foregroundStyle(isOn ? CutLook.ink : Color.white)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(isOn ? Theme.accent : CutLook.sheetKey, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("全選「\(group.word)」，\(ids.count) 處")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: - 每一處

    /// 自己捲，底下那顆「剪掉」才一直看得到。
    private func list(_ found: [FillerWords.Candidate]) -> some View {
        let cuts: [CaptionCut] = model.project.cuts
        let timeline: EditTimeline = model.timeline
        return HugOrScroll(most: UIScreen.main.bounds.height * 0.42) {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(found) { item in
                        FillerRow(item: item, state: FillerWords.state(of: item, cuts: cuts, timeline: timeline),
                                  isPicked: picks.contains(item.id),
                                  onPlay: { model.audition(start: item.start, end: item.end) },
                                  onPick: { pick(item) },
                                  onRestore: { model.restoreFiller(item) })
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func pick(_ item: FillerWords.Candidate) {
        if picks.contains(item.id) {
            picks.remove(item.id)
        } else {
            picks.insert(item.id)
        }
    }
}

/// 一處口頭禪：試聽｜前後文（口頭禪那幾個字比較亮）｜剪刀。已經剪掉的，右邊是救回。
private struct FillerRow: View {
    let item: FillerWords.Candidate
    let state: FillerWords.State
    let isPicked: Bool
    let onPlay: () -> Void
    let onPick: () -> Void
    let onRestore: () -> Void

    private var context: String { item.before + item.text + item.after }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: onPlay) {
                IconKeyFace(icon: "play.fill", fill: CutLook.sheetKey)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("試聽")
            .accessibilityValue("\(CutTime.code(item.start))，\(context)")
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
            if state == .cut {
                Button(action: onRestore) {
                    square("arrow.uturn.backward", isOn: false)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("救回「\(item.text)」")
                .accessibilityHint(context)
            } else {
                Button(action: onPick) {
                    square("scissors", isOn: isPicked)
                }
                .buttonStyle(.plain)
                .disabled(state == .gone)
                .opacity(state == .gone ? 0.3 : 1)
                .accessibilityLabel("剪掉「\(item.text)」")
                .accessibilityValue(isPicked ? "勾了" : "沒勾")
                .accessibilityHint(context)
            }
        }
        .frame(minHeight: 56)
    }

    private func square(_ symbol: String, isOn: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(isOn ? CutLook.ink : Color.white)
            .frame(width: 48, height: 48)
            .background(isOn ? Theme.accent : CutLook.sheetKey, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
    }

    /// 口頭禪那幾個字奶油白加粗；選起來、剪掉的變灰加刪除線。
    private var words: Text {
        let isGone: Bool = isPicked || state != .kept
        let filler: Text = Text(item.text)
            .foregroundStyle(isGone ? CutLook.todoRing : Theme.accent)
            .fontWeight(.bold)
            .strikethrough(isGone)
        return Text("\(Text(item.before))\(filler)\(Text(item.after))")
            .foregroundStyle(Color.white)
    }

    /// 字下面那行小字。沒有要說的是 nil。
    private var hint: String? {
        if state == .gone { return L("這段已經剪掉了") }
        if item.lineID == nil { return L("句子之間單獨的一聲") }
        return nil
    }
}
