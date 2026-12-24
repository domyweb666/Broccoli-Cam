import SwiftUI

/// 字幕樣式：款式、字級、位置、字幕框寬度。設定的預設樣式和校對頁共用。
/// 校對頁的影片上還可以直接拖字幕、雙指縮放（CaptionPlacementView），這裡是按鈕和滑桿。
struct CaptionStylePicker: View {
    @Binding var style: CaptionStyle

    var body: some View {
        VStack(spacing: 12) {
            lookRow
            emphasisRow
            sizeRow
            CaptionSliderRow(title: "字級", value: scaleBinding, range: CaptionStyle.scaleRange,
                             display: Self.percent(style.scale))
            positionRow
            if style.spot != nil {
                Text("現在是拖過的位置。按上、中、下會回到固定的位置。")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            CaptionSliderRow(title: "字幕框寬度", value: widthBinding, range: CaptionStyle.widthRange,
                             display: Self.percent(style.width))
            Button {
                style.resetLayout()
            } label: {
                Label("位置大小回到預設", systemImage: "arrow.counterclockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(isDefaultLayout ? Color.white.opacity(0.35) : Theme.accent)
            .disabled(isDefaultLayout)
        }
    }

    private var isDefaultLayout: Bool {
        var plain = style
        plain.resetLayout()
        return plain == style
    }

    private static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    // 滑桿一格一格送進來，取到小數兩位，存檔和撤銷才不會留一堆 0.83333。
    private var scaleBinding: Binding<Double> {
        Binding(get: { style.scale },
                set: { style.scale = CaptionStyle.clampScale(($0 * 100).rounded() / 100) })
    }

    private var widthBinding: Binding<Double> {
        Binding(get: { style.width },
                set: { style.width = CaptionStyle.clampWidth(($0 * 100).rounded() / 100) })
    }

    private var lookRow: some View {
        HStack(spacing: 10) {
            ForEach(CaptionStyle.Look.allCases) { look in
                lookButton(look)
            }
        }
    }

    private func lookButton(_ look: CaptionStyle.Look) -> some View {
        let selected = style.look == look
        return Button {
            style.look = look
        } label: {
            VStack(spacing: 8) {
                CaptionLookSample(look: look)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color(white: 0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 3)
                    }
                Text(look.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selected ? Theme.accent : Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(look.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 重點字放大：每句挑一個數字或常講到的詞放大、換成綠色。關掉就跟以前一樣。
    private var emphasisRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $style.emphasize) {
                Text("重點字放大")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .toggleStyle(.switch)
            .tint(Theme.switchOn)
            .frame(minHeight: 44)
            Text(style.emphasize
                 ? "每句挑一個數字或常講到的詞，放大、換成綠色。點句子可以自己換。"
                 : "字幕每個字一樣大。")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// 小中大是字級的快速鍵，按了就把滑桿設到那一級。
    private var sizeRow: some View {
        HStack(spacing: 10) {
            ForEach(CaptionStyle.Size.allCases) { size in
                CaptionChip(title: size.label, selected: style.size == size) {
                    style.scale = size.scale
                }
                .accessibilityLabel("字級\(size.label)")
            }
        }
    }

    /// 上中下是位置的快速鍵，按了就回到那個固定位置（拖過的位置清掉）。
    private var positionRow: some View {
        HStack(spacing: 10) {
            ForEach(CaptionStyle.Position.allCases) { position in
                CaptionChip(title: position.label, selected: style.spot == nil && style.position == position) {
                    style.position = position
                    style.spot = nil
                }
                .accessibilityLabel("位置\(position.label)")
            }
        }
    }
}

/// 標題、目前的值、滑桿。白字，放在黑底的校對頁和設定頁都看得到。
private struct CaptionSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let display: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(display)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .monospacedDigit()
            }
            Slider(value: $value, in: range)
                .accessibilityLabel(title)
                .accessibilityValue(display)
        }
    }
}

/// 一顆可以選的小方塊。
struct CaptionChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(selected ? Color.black : Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(selected ? Theme.accent : Color.white.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 樣式的小樣本。只是示意，真正的樣子看校對頁的影片。
private struct CaptionLookSample: View {
    let look: CaptionStyle.Look

    var body: some View {
        switch look {
        case .outline:
            outlined(Color.white)
        case .box:
            word(Color.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        case .yellow:
            outlined(Color(red: 1, green: 0.87, blue: 0.2))
        }
    }

    private func word(_ color: Color) -> some View {
        Text("字幕")
            .font(.title3.weight(.bold))
            .foregroundStyle(color)
    }

    private func outlined(_ color: Color) -> some View {
        ZStack {
            ForEach(0..<8, id: \.self) { step in
                word(.black)
                    .offset(outlineOffset(step))
            }
            word(color)
        }
    }

    private func outlineOffset(_ step: Int) -> CGSize {
        let angle: Double = Double(step) * Double.pi / 4
        return CGSize(width: cos(angle) * 1.6, height: sin(angle) * 1.6)
    }
}
