import AVFoundation
import CoreImage
import SwiftUI

/// 設定裡的「我的風格」：新影片自動套的樣子。上面一張示意預覽，下面是字幕樣式、自動推近、開場大標題、人名條。
/// 字幕樣式存在 SettingsStore.captionStyle，其他的存在 SettingsStore.lookPreset。已經建好的專案各自記各自的，不會變。
struct MyStyleView: View {
    @EnvironmentObject private var settings: SettingsStore
    // 改的時候先改手上這一份，停一下才存：設定一變，底下整個相機主畫面都會重算，不要每打一個字就算一次。
    @State private var style = CaptionStyle()
    @State private var preset = LookPreset()
    @State private var isLoaded = false

    var body: some View {
        MyStylePage(style: style.suited(settings.spokenLanguage), preset: preset) {
            Text("新錄的影片會自動套用。已經在編輯的影片不會變。")
                .font(.footnote)
                .foregroundStyle(CutLook.text72)
            captionRow
            pushCard
            openerCard
            tagCard
        }
        .navigationTitle("我的風格")
        .onAppear(perform: load)
        .onDisappear(perform: keep)
        .task(id: preset) {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            keep()
        }
    }

    /// 別的頁會直接用 LookPreset.save 寫 UserDefaults，所以打開時重讀一次。
    /// 只讀一次：從字幕樣式那頁回來時手上的比較新，不能被蓋掉。
    private func load() {
        guard !isLoaded else { return }
        let saved = LookPreset.load()
        if settings.lookPreset != saved { settings.lookPreset = saved }
        preset = saved
        style = settings.captionStyle
        isLoaded = true
    }

    private func keep() {
        guard isLoaded, settings.lookPreset != preset else { return }
        settings.lookPreset = preset
    }

    // MARK: - 每一項

    private var captionRow: some View {
        NavigationLink {
            MyCaptionStyleView(style: $style, preset: preset)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("字幕樣式")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("款式、顏色、字型、位置和大小")
                        .font(.footnote)
                        .foregroundStyle(CutLook.text72)
                }
                Spacer()
                Text(style.look.label)
                    .font(.subheadline)
                    .foregroundStyle(CutLook.text72)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CutLook.text60)
            }
            .modifier(MyStyleCard())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("字幕樣式")
        .accessibilityValue(style.look.label)
    }

    private var pushCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            toggle(L("一鍵整理時自動推近"), isOn: $preset.pushIn)
            // 日文、韓文還不會挑重點字，只有剪接的地方會推近。
            note(settings.spokenLanguage.picksEmphasis
                 ? L("按「一鍵整理」時，剪接的地方和講到重點的句子，畫面會放大一點。")
                 : L("按「一鍵整理」時，剪接的地方畫面會放大一點。"))
        }
        .modifier(MyStyleCard())
    }

    private var openerCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            toggle(L("開場大標題"), isOn: $preset.opener)
            note(L("影片一開始，大字顯示 3 秒。字用稿子第一句，每支影片都可以自己改。沒有稿子就不放。"))
        }
        .modifier(MyStyleCard())
    }

    private var tagCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            toggle(L("人名條"), isOn: $preset.nameTag.isOn)
            if preset.nameTag.isOn {
                field(L("名字"), prompt: L("名字"), text: $preset.nameTag.name)
                field(L("身分"), prompt: L("身分，例如：健身教練"), text: $preset.nameTag.role)
            }
            if preset.nameTag.isOn, preset.nameTag.trimmedName.isEmpty {
                Text("打上名字才會出現。")
                    .font(.footnote)
                    .foregroundStyle(.yellow)
            } else {
                note(L("顯示 5 秒。有開場大標題的話，等它收掉才出現。"))
            }
        }
        .modifier(MyStyleCard())
    }

    private func toggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
        }
        .toggleStyle(.switch)
        .tint(Theme.switchOn)
        .frame(minHeight: 44)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(CutLook.text72)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func field(_ label: String, prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .font(.body)
            .foregroundStyle(.white)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .padding(.horizontal, 12)
            .frame(minHeight: 46)
            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel(label)
    }
}

/// 新影片用的字幕樣式。預覽釘在上面，往下捲選顏色、字型時一直看得到。
private struct MyCaptionStyleView: View {
    @EnvironmentObject private var settings: SettingsStore
    @Binding var style: CaptionStyle
    let preset: LookPreset

    var body: some View {
        // 新影片多半照現在這篇稿子講，字型列那種語言的。
        let language: SpokenLanguage = settings.spokenLanguage
        MyStylePage(style: style.suited(language), preset: preset) {
            CaptionStylePicker(style: $style, language: language)
        }
        .navigationTitle("字幕樣式")
        .onDisappear(perform: keep)
        .task(id: style) {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            keep()
        }
    }

    private func keep() {
        if settings.captionStyle != style { settings.captionStyle = style }
    }
}

/// 兩頁共用的版面：預覽釘在上面，下面捲。鍵盤出來時可用的高度變矮，預覽跟著縮小。
private struct MyStylePage<Content: View>: View {
    let style: CaptionStyle
    let preset: LookPreset
    let content: Content

    init(style: CaptionStyle, preset: LookPreset, @ViewBuilder content: () -> Content) {
        self.style = style
        self.preset = preset
        self.content = content()
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                MyStylePreview(style: style, preset: preset)
                    .frame(height: max(0, min(340, geo.size.height * 0.42)))
                    .padding(.vertical, 10)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        content
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MyStyleCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - 示意預覽

/// 一張直式的深灰畫面，上面的大標題、字幕、人名條都是匯出時用的那幾支程式畫的，位置、大小和成品一樣。
/// 成品裡大標題收掉才換人名條，這裡一起放出來給人看。
private struct MyStylePreview: View {
    let style: CaptionStyle
    let preset: LookPreset
    @State private var layers: [MyStyleLayer] = []

    private var wanted: MyStyleWanted { MyStyleWanted(style: style, preset: preset) }

    var body: some View {
        GeometryReader { geo in
            let canvas: CGSize = MyStyleSketch.canvas
            let fit: CGRect = AVMakeRect(aspectRatio: canvas, insideRect: CGRect(origin: .zero, size: geo.size))
            let ratio: CGFloat = fit.width / canvas.width
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(white: 0.27))
                    .frame(width: fit.width, height: fit.height)
                    .position(x: fit.midX, y: fit.midY)
                ForEach(layers) { layer in
                    Image(decorative: layer.image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: layer.frame.width * ratio, height: layer.frame.height * ratio)
                        .position(x: fit.minX + layer.frame.midX * ratio, y: fit.minY + layer.frame.midY * ratio)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .task(id: wanted) { await draw(wanted) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("示意圖")
        .accessibilityValue(spoken)
    }

    private func draw(_ wanted: MyStyleWanted) async {
        let made = await MyStyleSketch.layers(wanted)
        guard !Task.isCancelled else { return }
        layers = made
        // 選過的字型每次重開 App 都要再跟系統要一次，先用黑體畫，要到了再畫一次。
        guard !CaptionFontStore.shared.isReady(wanted.style.font) else { return }
        guard await CaptionFontStore.shared.load(wanted.style.font) else { return }
        let again = await MyStyleSketch.layers(wanted)
        guard !Task.isCancelled else { return }
        layers = again
    }

    private var spoken: String {
        var parts: [String] = [L("字幕是\(style.look.label)，\(style.font.label)")]
        if preset.opener { parts.append(L("有開場大標題")) }
        if preset.nameTag.isShown { parts.append(L("人名條寫\(preset.nameTag.trimmedName)")) }
        return JoinedText.sentences(parts)
    }
}

private struct MyStyleWanted: Equatable {
    let style: CaptionStyle
    let preset: LookPreset
}

/// 畫好的一塊和它在畫布上的位置（原點左上）。
private struct MyStyleLayer: Identifiable, @unchecked Sendable {
    let id: Int
    let image: CGImage
    let frame: CGRect
}

/// 在背景畫示意圖。
private enum MyStyleSketch {
    /// 位置和大小都是照畫布的比例算的，用 720 畫比較快，樣子和 1080 一樣。
    static let canvas = CGSize(width: 720, height: 1280)

    static func layers(_ wanted: MyStyleWanted) async -> [MyStyleLayer] {
        await Task.detached(priority: .userInitiated) { () -> [MyStyleLayer] in
            paint(wanted)
        }.value
    }

    private static func paint(_ wanted: MyStyleWanted) -> [MyStyleLayer] {
        var made: [MyStyleLayer] = []
        // 樣式的字型已經換成口播那種語言的。那種語言還不會挑重點字，就不放大。
        let marked: String? = wanted.style.font.language.picksEmphasis ? L("1 件事") : nil
        if let caption = CaptionRenderer.preview(text: L("每天先做 1 件事"), emphasis: marked, style: wanted.style,
                                                 canvas: canvas) {
            made.append(MyStyleLayer(id: 0, image: caption.image, frame: caption.frame))
        }
        if wanted.preset.opener,
           let title = CaptionRenderer.cover(text: L("這裡放開場大標題"), style: wanted.style, canvas: canvas) {
            made.append(MyStyleLayer(id: 1, image: title.image, frame: title.frame))
        }
        if let tag = LookRenderer.nameTag(wanted.preset.nameTag, style: wanted.style, canvas: canvas),
           let image = picture(tag) {
            made.append(MyStyleLayer(id: 2, image: image, frame: tag.frame))
        }
        return made
    }

    /// 疊到影格上用的圖換成畫面能放的。數值照原樣搬，再標成和其他兩張一樣的色彩空間，三張的顏色才會一致。
    private static func picture(_ bitmap: CaptionBitmap) -> CGImage? {
        guard let made = CameraGPU.context?.createCGImage(bitmap.image, from: bitmap.image.extent, format: .RGBA8,
                                                          colorSpace: CameraGPU.colorSpace) else { return nil }
        return made.copy(colorSpace: CGColorSpaceCreateDeviceRGB()) ?? made
    }
}
