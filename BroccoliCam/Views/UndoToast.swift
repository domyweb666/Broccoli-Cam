import SwiftUI
import UIKit

// MARK: - 全 app 共用的復原條
//
// 研究 21 改善 4、40-decisions #2 #7：會整批拿掉東西的動作不再先跳確認框，按了直接做，
// 做完在畫面上出一條「做了什麼・復原」，幾秒後自己收起。全 app 只用這一種樣子，人學會一次就認得。
//
// 用法：
// 1. 在畫面上放 `@State private var undo: UndoNote?`（或放在 ViewModel 的 `@Published var undo: UndoNote?`）。
// 2. 動作直接做，舊的樣子記在 closure 裡：
//        let old = text
//        text = pasted
//        undo = UndoNote("已取代內文") { text = old }
// 3. 在要出現的那一層加 `.undoToast($undo)`：貼在底部，約 6 秒後自己收起，VoiceOver 開著時留 15 秒。
//    要排進版面裡（例如主畫面控制列上方、不蓋住別的鍵）就直接放 `UndoToastHost(note: $undo)`。
// 4. 同一個地方又做了一次，直接把新的 UndoNote 指定進去，舊的那條就換掉、計時重算。
// 5. 不自己收起、要人處理的提示（例如主畫面「上次沒存 1 支・0:42　處理」）用 `UndoNote(..., actionTitle: "處理", stays: true)`，
//    或直接放 `UndoToast` 這個外觀，點了做什麼、關掉做什麼自己接。
//
// 字的寫法（40-decisions #12）：
// - 左字「已＋做了什麼」，例：「已丟掉上一條 0:42」「已取代內文」「已歸零 10 項」。語氣平實，不加可愛語氣、不誇獎。
// - 回上一步叫「復原」（預設按鈕字），回 0 叫「歸零」；不要再用「還原」。
//   只有範本頁的「還原成原本的」例外（多米 12-29 同意）：那是把改過的內建範本換回原本的字，不是回上一步。
//
// 外觀照 30-prototype-spec `.bc-notice`：不透明 #1C1C1E 底、圓角 14、高 52；左字 15/20 白；
// 右邊奶油白文字鍵（15/600，點擊 44 高）＋關掉鍵（44×44，xmark，accessibilityLabel「關掉提示」）。

/// 一條復原提示：要顯示的字、按鈕字、按了做什麼。
struct UndoNote: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let actionTitle: String
    /// true：不自己收起，等人按按鈕或關掉。
    let stays: Bool
    let action: () -> Void

    init(_ text: String, actionTitle: String = L("復原"), stays: Bool = false, action: @escaping () -> Void) {
        self.text = text
        self.actionTitle = actionTitle
        self.stays = stays
        self.action = action
    }

    static func == (lhs: UndoNote, rhs: UndoNote) -> Bool {
        lhs.id == rhs.id
    }
}

/// 復原條的樣子。不管自己什麼時候收起，那是 UndoToastHost 的事。
struct UndoToast: View {
    let text: String
    var actionTitle: String = L("復原")
    let onAction: () -> Void
    let onClose: () -> Void

    /// 不透明的 sheet 底色 #1C1C1E。
    static let background = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)

    var body: some View {
        HStack(spacing: 2) {
            Text(text)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(AppLanguage.isChinese ? 2 : 3)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onAction) {
                Text(actionTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .hug(most: 120)
                    .padding(.horizontal, 8)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("關掉提示")
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(minHeight: 52)
        .background(Self.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
        .accessibilityElement(children: .contain)
    }
}

/// 放一條 UndoNote：有就顯示，時間到自己收起；按了按鈕或關掉就清掉。
struct UndoToastHost: View {
    @Binding var note: UndoNote?
    /// 一般幾秒後收起。
    var seconds: Double = 6

    var body: some View {
        ZStack {
            if let current = note {
                UndoToast(text: current.text, actionTitle: current.actionTitle,
                          onAction: {
                              note = nil
                              current.action()
                          },
                          onClose: { note = nil })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: note?.id)
        .task(id: note?.id) {
            guard let current = note else { return }
            // 換了一條新的，讀螢幕的人也要知道。
            UIAccessibility.post(notification: .announcement, argument: L("\(current.text)，\(current.actionTitle)"))
            guard !current.stays else { return }
            // VoiceOver 開著時要先唸完、再找到按鈕，留久一點。
            let wait: Double = UIAccessibility.isVoiceOverRunning ? max(seconds, 15) : seconds
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, note?.id == current.id else { return }
            note = nil
        }
    }
}

extension View {
    /// 在這一層底部疊一條復原條。用法見 UndoToast.swift 開頭。
    func undoToast(_ note: Binding<UndoNote?>, bottom: CGFloat = 12) -> some View {
        overlay(alignment: .bottom) {
            UndoToastHost(note: note)
                .padding(.horizontal, 10)
                .padding(.bottom, bottom)
        }
    }
}
