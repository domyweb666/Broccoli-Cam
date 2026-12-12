import SwiftUI

/// 簡單設定。只列出此裝置實際支援的畫質與幀率。不放說明文字，選項要大、好按（QC-0005）。
struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @ObservedObject private var achievements = AchievementStore.shared
    @EnvironmentObject private var camera: CameraService
    @Environment(\.dismiss) private var dismiss
    /// 主畫面有錄好、還沒接起來的段落。
    var hasTakes = false
    /// 字幕校對頁打開／關掉。
    var onCaptionEditing: (Bool) -> Void = { _ in }
    /// 要打開「上次沒存的影片」清單（設定頁先收起來，主畫面再打開）。nil 就不列這一項。
    var onUnsaved: (() -> Void)?

    @State private var speechDenied = false
    /// 想關掉分段錄影，等使用者確認已錄的段落先收起來。
    @State private var wantedSegmented: Bool?

    private var fpsOptions: [Int] {
        camera.availableFPS[settings.resolution] ?? [30]
    }

    var body: some View {
        NavigationStack {
            styledForm
                .onChange(of: settings.voiceFollow) { _, on in
                    askSpeech(on)
                }
                // 研究 21 改善 6：不寫設定路徑，直接給一顆「前往設定」。
                .alert("沒有語音辨識的權限", isPresented: $speechDenied) {
                    Button("前往設定") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    Button("好", role: .cancel) {}
                }
                // 關掉分段不刪已錄的段落，只是先收起來（RecordingViewModel.applyMode），所以不用紅色按鈕。
                .alert("已錄的段落先收起來", isPresented: confirmSegmentedShown,
                       presenting: wantedSegmented) { wanted in
                    Button("改成一鏡到底") {
                        settings.segmentedRecording = wanted
                    }
                    Button("取消", role: .cancel) {}
                } message: { _ in
                    Text("錄好的段落不會刪掉。再打開分段錄影，就可以接著錄。")
                }
        }
    }

    private var styledForm: some View {
        form
            .font(.system(size: 20))
            .environment(\.defaultMinListRowHeight, 60)
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
    }

    // 每一區各自一個屬性，整張表寫在一起編譯器會算不完。
    private var form: some View {
        // 看多少字、有人聽、顯示我的畫面、即時反應只放在主畫面的「拍攝模式」選單，這裡不再重複（QC-0012，回報 #94）。
        Form {
            librarySection
            homeSection
            guideSection
            promptSection
            voiceSection
            videoSection
            recordingSection
            micSection
            subtitleSection
            advancedSection
        }
    }

    /// 素材、成就、iCloud：放在最上面，錄好的東西都從這裡找。
    private var librarySection: some View {
        Section {
            NavigationLink {
                MaterialsView(onCaptionEditing: onCaptionEditing)
            } label: {
                Label("素材", systemImage: "square.stack.3d.up")
            }
            NavigationLink {
                AchievementsView()
            } label: {
                Label("成就", systemImage: "trophy")
            }
            Toggle("數成就、拿貼紙", isOn: $achievements.isEnabled)
            Toggle("成品另存一份", isOn: $settings.iCloudMaterials)
        } header: {
            Text("素材與成就")
        } footer: {
            Text("匯出到照片的成品，會另外存一份到「檔案」App 的「花椰菜相機」資料夾；iCloud Drive 開通之後改存那裡。")
        }
    }

    /// 主畫面排法 A／B 兩種都做，多米在真機上切著比。提詞框的位置在主畫面的「調整字框」裡拖。
    private var homeSection: some View {
        Section {
            // 12 月改版的兩種直放版面，多米真機切著比，預設「畫面和按鈕分開」。橫放不受影響。
            Picker("相機版面", selection: $settings.cameraLayout) {
                ForEach(CameraLayout.allCases) { layout in
                    Text(layout.label).tag(layout)
                }
            }
            Picker("主畫面排法", selection: $settings.homeLayout) {
                ForEach(HomeLayout.allCases) { layout in
                    Text(layout.label).tag(layout)
                }
            }
            // 研究 21 改善 10 的 A／B：膠囊寫兩三個狀態，或只寫看稿方式加小圖示。兩版都留，真機切著比。
            Picker("模式膠囊", selection: $settings.modeChipStyle) {
                ForEach(ModeChipStyle.allCases) { style in
                    Text(style.label).tag(style)
                }
            }
            if settings.promptFrame != nil {
                Button("提詞框回到預設位置") {
                    settings.promptFrame = nil
                }
            }
        } header: {
            Text("主畫面")
        }
    }

    private var guideSection: some View {
        Section {
            GuidePicker()
                .padding(.vertical, 8)
            if settings.guideStyle != .off {
                LabeledSlider(title: "濃淡", value: $settings.guideOpacity, range: 0.2...1, step: 0.05,
                              display: Self.percent(settings.guideOpacity))
            }
            if settings.guideStyle == .head {
                LabeledSlider(title: "頭像框大小", value: $settings.guideScale, range: 0.7...1.4, step: 0.05,
                              display: Self.percent(settings.guideScale))
                // 品牌外觀二選一（40-decisions #13）：虛線橢圓或 App 圖示那種四角括號，多米真機切著比。
                Toggle("頭像框角括號", isOn: $settings.brandCorners)
                // 偵測到臉、但頭不在框裡：框和畫面四周變紅。沒偵測到臉照舊不警告。
                Toggle("頭不在框裡時變紅", isOn: $settings.redFrameAlert)
            }
            // 主畫面的模式選單也有同一個開關，兩邊綁同一個值。
            if settings.guideStyle != .off {
                Toggle("錄影中保留構圖線", isOn: $settings.guideWhileRolling)
            }
            // 主畫面預設只放語音跟隨和一鍵優化，要的人自己打開（回報 #87）。
            Toggle("主畫面也放構圖和防抖鍵", isOn: $settings.showAllQuickToggles)
        } header: {
            Text("構圖")
        }
    }

    private var promptSection: some View {
        Section {
            // 主畫面的提詞框調整面板、排法 A 的「大小」鍵也調這個值。
            LabeledSlider(title: "文字大小", value: $settings.fontSize, range: 16...48, step: 1,
                          display: "\(Int(settings.fontSize))")
            LabeledSlider(title: "速度", value: $settings.speed, range: 8...120, step: 2,
                          display: "\(Int(settings.speed))")
            LabeledSlider(title: "底色深淺", value: $settings.promptBackground, range: 0...0.9, step: 0.05,
                          display: Self.percent(settings.promptBackground))
            LabeledSlider(title: "語速（估算時長用）", value: $settings.speechRate, range: 150...320, step: 10,
                          display: "\(Int(settings.speechRate)) 字／分")
            Toggle("開始錄影時自動開始提詞", isOn: $settings.autoStartPrompter)
            Toggle("停頓時提詞等我", isOn: $settings.waitOnPause)
            // 照稿子裡的分段線一段一段錄；關著是一鏡到底（預設）。字太長會折成兩行，只寫四個字。
            Toggle("分段錄影", isOn: segmentedBinding)
            if settings.segmentedRecording {
                // 研究 21 改善 1 的 A／B：剛錄完的一段在決定區原地播，或拉起半頁播。兩版都留，真機切著比。
                Picker("看這段的樣子", selection: $settings.segmentPlayback) {
                    ForEach(SegmentPlayback.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
            }
            NavigationLink("藍牙控制") {
                RemoteSettingsView()
            }
        } header: {
            Text("提詞")
        }
    }

    private var voiceSection: some View {
        Section {
            Toggle("提詞跟著我的聲音走", isOn: $settings.voiceFollow)
        } header: {
            Text("語音跟隨")
        }
    }

    private var videoSection: some View {
        Section {
            Picker("畫質", selection: $settings.resolution) {
                ForEach(camera.availableResolutions) { resolution in
                    Text(resolution.label).tag(resolution)
                }
            }
            Picker("幀率", selection: $settings.fps) {
                ForEach(fpsOptions, id: \.self) { fps in
                    Text("\(fps) FPS").tag(fps)
                }
            }
            Picker("防抖", selection: stabilizationBinding) {
                ForEach(camera.availableStabilizations) { level in
                    Text(level.label).tag(level)
                }
            }
            Toggle("畫面優化", isOn: $settings.lookEnabled)
            Picker("優化過場", selection: $settings.lookTransition) {
                ForEach(LookTransition.allCases) { Text($0.label).tag($0) }
            }
            Toggle("影片左右鏡像", isOn: $settings.mirrorOutput)
        } header: {
            Text("影片")
        }
    }

    /// 顯示實際生效的強度；存下來的選擇在不支援的格式上不會被改掉。
    private var stabilizationBinding: Binding<StabilizationLevel> {
        Binding<StabilizationLevel>(
            get: { camera.effectiveStabilization(settings.stabilization) },
            set: { settings.stabilization = $0 }
        )
    }

    private var recordingSection: some View {
        Section {
            Picker("倒數", selection: $settings.countdown) {
                Text("不倒數").tag(0)
                Text("3 秒").tag(3)
                Text("5 秒").tag(5)
                Text("10 秒").tag(10)
            }
            Toggle("接片時裁掉每段頭尾的空白", isOn: $settings.trimSilence)
            Toggle("手機橫放時錄橫式影片", isOn: $settings.autoLandscape)
            Toggle("錄完檢查", isOn: $settings.takeCheck)
            if let onUnsaved {
                // 沒存的影片、收著的段落、最近丟掉（留 30 天）都在這張清單裡。主畫面只有還有沒存的影片時才有提示條。
                Button {
                    onUnsaved()
                    dismiss()
                } label: {
                    HStack {
                        Text("上次沒存的影片")
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
            }
        } header: {
            Text("錄影")
        }
    }

    /// 收音：哪支麥克風、藍牙、雙聲道。這一區要講清楚現在用的是哪支、藍牙音質會變差，所以有說明文字。
    private var micSection: some View {
        Section {
            Picker("麥克風", selection: $settings.micChoice) {
                ForEach(micOptions) { option in
                    Text(option.label).tag(option.id)
                }
            }
            Toggle("藍牙麥克風", isOn: $settings.bluetoothMic)
            Picker("雙聲道外接麥", selection: $settings.micChannelMode) {
                ForEach(MicChannelMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            if CameraService.supportsBluetoothHQ {
                Toggle("AirPods 高品質收音", isOn: $settings.airPodsMic)
            }
            Toggle("手機麥克風收前方", isOn: $settings.frontMic)
            if #available(iOS 18.0, *) {
                Toggle("消除風聲", isOn: $settings.windNoiseRemoval)
            }
            Button {
                camera.showMicrophoneModes()
            } label: {
                LabeledContent("麥克風模式", value: camera.micRoute.micMode)
            }
        } header: {
            Text("收音")
        } footer: {
            Text(micFooter)
                .font(.footnote)
        }
    }

    private struct MicOption: Identifiable {
        let id: String
        let label: String
    }

    private var micOptions: [MicOption] {
        var list = [MicOption(id: MicChoice.automatic.storage, label: "自動（有外接就用外接）"),
                    MicOption(id: MicChoice.builtIn.storage, label: "手機麥克風")]
        let external = camera.micRoute.available.filter { $0.kind != .builtIn }
        for port in external {
            list.append(MicOption(id: MicChoice.port(uid: port.id, name: port.name).storage, label: port.name))
        }
        // 指定過、現在沒接上的那支也列出來，選單才對得上。
        if case .port(let uid, let name) = MicChoice(storage: settings.micChoice),
           !external.contains(where: { $0.id == uid }) {
            list.append(MicOption(id: settings.micChoice, label: "\(name)（沒接上，先自動挑）"))
        }
        return list
    }

    private var micFooter: String {
        let route = camera.micRoute
        var lines = ["現在：\(route.summary)"]
        if let waiting = route.waitingFor {
            lines.append("「\(waiting)」這段錄完就會換過去。")
        }
        if route.isPhoneQuality {
            lines.append("藍牙麥克風走電話用的通道，聲音只有電話音質、會比較悶。DJI Mic Mini、Mic 3 要好音質，請把 USB-C 接收器插在手機上。")
        } else if settings.bluetoothMic {
            lines.append("藍牙麥克風（DJI 直連手機、AirPods）是電話音質，比 USB-C 接收器差。")
        } else {
            lines.append("藍牙麥克風關著：戴 AirPods、DJI 用藍牙直連時，還是用手機麥克風收音。")
        }
        if settings.micChannelMode == .stereo {
            lines.append("立體聲：兩支發射器各錄在左、右聲道。只有一支發射器時請選合成單聲道，不然只有一邊耳朵有聲音。")
        }
        if settings.frontMic {
            lines.append("手機麥克風收前方：用手機正面那支麥克風，收你講話這一側，背後的聲音會小一點。外接麥不受影響。")
        }
        if #available(iOS 18.0, *) {
            if route.windNoise == .unavailable && route.kind != .none {
                lines.append("消除風聲：現在這支麥克風不支援。")
            } else if settings.windNoiseRemoval {
                lines.append("消除風聲：錄的時候就處理掉，錄完拿不回原本的風聲。")
            }
        }
        lines.append("麥克風模式由系統管，按一下會打開系統選單，選了只對花椰菜相機有效。要 iOS 26 以上，有些手機選不了。")
        return lines.joined(separator: "\n")
    }

    private var subtitleSection: some View {
        Section {
            NavigationLink("字幕專案") {
                CaptionListView(onEditing: onCaptionEditing)
            }
            // 以語音為主：字照實際講的字，稿子只拿來對時間、校正錯字。多半的句子就不用再一句句確認。
            Toggle("字幕照我實際講的字", isOn: $settings.captionsFollowSpeech)
            CaptionStylePicker(style: $settings.captionStyle)
                .padding(.vertical, 8)
            LabeledSlider(title: "直式一行字數", value: $settings.captionCharsPortrait, range: 6...16, step: 1,
                          display: "\(Int(settings.captionCharsPortrait)) 字")
            LabeledSlider(title: "橫式一行字數", value: $settings.captionCharsLandscape, range: 8...24, step: 1,
                          display: "\(Int(settings.captionCharsLandscape)) 字")
            LabeledSlider(title: "SRT 每行最多字數", value: $settings.subtitleMaxChars, range: 8...20, step: 1,
                          display: "\(Int(settings.subtitleMaxChars)) 字")
        } header: {
            Text("字幕")
        }
    }

    private var advancedSection: some View {
        Section {
            Toggle("顯示除錯資訊", isOn: $settings.showDebug)
        } header: {
            Text("進階")
        }
    }

    /// 已經錄了幾段的時候關掉分段，先講一聲它們會收起來，畫面上的分段列才不會像是不見了。
    /// 打開分段不用問：沒有已錄的段落（一鏡到底時都收著），收著的會自己放回來。
    private var segmentedBinding: Binding<Bool> {
        Binding<Bool>(
            get: { settings.segmentedRecording },
            set: { wanted in
                if hasTakes && !wanted {
                    wantedSegmented = wanted
                } else {
                    settings.segmentedRecording = wanted
                }
            }
        )
    }

    private var confirmSegmentedShown: Binding<Bool> {
        Binding<Bool>(
            get: { wantedSegmented != nil },
            set: { shown in
                if !shown { wantedSegmented = nil }
            }
        )
    }

    private func askSpeech(_ on: Bool) {
        guard on, !SpeechFollower.isAuthorized else { return }
        SpeechFollower.requestAuthorization { granted in
            if !granted {
                settings.voiceFollow = false
                speechDenied = true
            }
        }
    }

    /// 模式選單的構圖區也用這個顯示百分比。
    static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }
}

/// 構圖線三選一：關、頭像框、九宮格。設定頁和主畫面的模式選單共用。
struct GuidePicker: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        HStack(spacing: 12) {
            ForEach(GuideStyle.allCases) { style in
                styleButton(style)
            }
        }
    }

    private func styleButton(_ style: GuideStyle) -> some View {
        let selected = settings.guideStyle == style
        return Button {
            settings.guideStyle = style
        } label: {
            VStack(spacing: 10) {
                GuideThumb(style: style, color: selected ? Color.black : Color.white)
                Text(style.label)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .modifier(ModeCard(selected: selected, height: 116))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 構圖線的小示意圖：直式畫面裡一個人形輪廓，或一個九宮格。
private struct GuideThumb: View {
    let style: GuideStyle
    let color: Color

    private let w: CGFloat = 34
    private let h: CGFloat = 58

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5)
                .fill(color.opacity(0.22))
            switch style {
            case .off:
                EmptyView()
            case .head:
                head
            case .grid:
                grid
            }
        }
        .frame(width: w, height: h)
        .accessibilityHidden(true)
    }

    private var head: some View {
        VStack(spacing: 2) {
            Ellipse()
                .stroke(color, lineWidth: 1.5)
                .frame(width: 15, height: 21)
            UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10)
                .stroke(color, lineWidth: 1.5)
                .frame(width: 26, height: 11)
        }
    }

    private var grid: some View {
        ZStack {
            HStack(spacing: w / 3) {
                bar(1.5, h)
                bar(1.5, h)
            }
            VStack(spacing: h / 3) {
                bar(w, 1.5)
                bar(w, 1.5)
            }
        }
    }

    private func bar(_ width: CGFloat, _ height: CGFloat) -> some View {
        Rectangle()
            .fill(color)
            .frame(width: width, height: height)
    }
}

/// 標題、目前的值、滑桿。設定頁和主畫面的模式選單共用。
struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let display: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(display)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: $value, in: range, step: step)
        }
    }
}
