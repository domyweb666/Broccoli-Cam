import SwiftUI

/// 一次補錄那張卡片：每一處一列，前面是圓圈編號。分好之後聽到的打綠勾、寫幾秒，沒聽到的標黃。
struct PatchTakeList: View {
    struct Row: Equatable {
        enum Mark: Equatable {
            case waiting
            /// 正在唸這一處。
            case current
            /// 唸過了，現在唸到別處。
            case read
            case heard(Double)
            case lost
        }

        let text: String
        var mark: Mark
    }

    let rows: [Row]
    /// 有在跟著唸到哪：不是正在唸的那幾列調暗。
    let isFollowing: Bool

    private var isSplit: Bool {
        rows.contains { row in
            switch row.mark {
            case .heard, .lost: return true
            case .waiting, .current, .read: return false
            }
        }
    }

    /// 處數多、字多就縮一點，不用捲就看得到多一點。
    private var isTight: Bool {
        rows.count > 4 || rows.reduce(0) { $0 + $1.text.count } > 60
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows.indices, id: \.self) { index in
                line(index)
                    .id(index)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func line(_ index: Int) -> some View {
        let row: Row = rows[index]
        let dims: Bool = isFollowing && row.mark != .current
        return HStack(spacing: 10) {
            badge(index + 1, row.mark)
            Text(row.text)
                .font((isSplit || isTight ? Font.body : Font.title3).weight(.bold))
                .foregroundStyle(dims ? CutLook.text60 : Color.white)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            note(row.mark)
        }
        .frame(minHeight: isTight ? 36 : 46)
        .accessibilityElement(children: .combine)
    }

    private func badge(_ number: Int, _ mark: Row.Mark) -> some View {
        let fill: Color
        let ink: Color
        var symbol: String?
        switch mark {
        case .waiting:
            fill = .white.opacity(0.22)
            ink = .white
        case .current:
            fill = .white
            ink = .black
        case .read, .heard:
            fill = Theme.good
            ink = .black
            symbol = "checkmark"
        case .lost:
            fill = .yellow
            ink = .black
            symbol = "exclamationmark"
        }
        return ZStack {
            Circle().fill(fill)
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .bold))
            } else {
                Text("\(number)")
                    .font(.system(size: 13, weight: .bold))
            }
        }
        .foregroundStyle(ink)
        .frame(width: 24, height: 24)
        .accessibilityHidden(symbol != nil)
    }

    @ViewBuilder
    private func note(_ mark: Row.Mark) -> some View {
        switch mark {
        case .heard(let seconds):
            Text(L("\(String(format: "%.1f", seconds)) 秒"))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(CutLook.text72)
        case .lost:
            Text("沒聽到")
                .font(.footnote)
                .foregroundStyle(.yellow)
        case .waiting, .current, .read:
            EmptyView()
        }
    }
}
