import SwiftUI

// MARK: - 錄完之後輸出到哪了
//
// 研究 21 改善 3、5，30-prototype-spec C1～C3、E2：完成頁、校對頁、燒好畫面講同一件事。
// 完成頁開校對頁時把同一份 OutputStatus 交進去，任一邊存了原片，另一邊就顯示已存、那一項停用。
// 從字幕清單直接開的校對頁沒有完成頁，就不帶（nil）。

/// 存到照片走到哪一步。
enum PhotoStep: Equatable {
    case idle
    case saving
    case saved
    case failed(String)
    /// 沒有照片權限，要到設定打開。
    case denied

    init(_ result: Result<Void, Error>) {
        switch result {
        case .success:
            self = .saved
        case .failure(let error):
            if let known = error as? PhotoSaveError, case .denied = known {
                self = .denied
            } else {
                self = .failed(error.localizedDescription)
            }
        }
    }
}

/// 一支錄好的影片：原片、字幕版各存到哪了。只活在完成頁開著的這段時間。
@MainActor
final class OutputStatus: ObservableObject {
    /// 原片存到照片。
    @Published var original: PhotoStep = .idle
    /// 字幕版存到照片。idle 是還沒做（或這次沒經手、不知道）。
    @Published var captioned: PhotoStep = .idle
}

/// 輸出狀態列的一列：「原片　還沒存」「字幕版　已存到照片 ✓」，右邊可以帶一顆文字鍵。
struct OutputStatusRow: View {
    let label: String
    let value: String
    var done = false
    var busy = false
    /// 值的顏色。失敗、沒權限時用黃。
    var tone: Color = .white.opacity(0.85)
    var actionTitle: String?
    var actionLabel: String?
    var action: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .fixedSize()
            Spacer(minLength: 8)
            if busy {
                ProgressView()
                    .tint(.white)
                    .controlSize(.small)
            }
            Text(value)
                .font(.subheadline)
                .foregroundStyle(tone)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if done {
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.good)
                    .accessibilityHidden(true)
            }
            if let actionTitle {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.leading, 6)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(actionLabel ?? actionTitle)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: actionTitle == nil ? .combine : .contain)
    }
}

/// 兩列輸出狀態包成一塊，淡底圓角。
struct OutputStatusBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .padding(.horizontal, 14)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
