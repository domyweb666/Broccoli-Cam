import SwiftUI

/// 簡單設定。只列出此裝置實際支援的畫質與幀率。不放說明文字，選項要大、好按（QC-0005）。
/// 最上面是成就卡。主畫面、模式選單、素材頁、校對頁已經有的項目，這裡不再放一份。
struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @ObservedObject private var achievements = AchievementStore.shared
    @EnvironmentObject private var camera: CameraService
    @Environment(\.dismiss) private var dismiss
    /// 多米回了幾則還沒讀，所有回報加起來（App 回到前景時問官網、清單頁撈到時加總，SupportChatUnread 存的）
    @AppStorage(SupportChatSetup.unreadKey) private var supportUnread = 0
    /// 主畫面有錄好、還沒接起來的段落。
    var hasTakes = false
    /// 要打開「上次沒存的影片」清單（設定頁先收起來，主畫面再打開）。nil 就不列這一項。
    var onUnsaved: (() -> Void)?

    /// 按了「再看一次教學」（設定頁先收起來，主畫面再換稿）。
    var onGuide: (() -> Void)?

    /// 想關掉分段錄影，等使用者確認已錄的段落先收起來。
    @State private var wantedSegmented: Bool?
    /// 成就卡上點的那張郵票，蓋上來看詳情。
    @State private var stickerDetail: Achievement?

    private var fpsOptions: [Int] {
        camera.availableFPS[settings.resolution] ?? [30]
    }

    var body: some View {
        NavigationStack {
            styledForm
                .fullScreenCover(item: $stickerDetail) { achievement in
                    AchievementDetailView(achievement: achievement)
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
        // 測試開關叫出來的更新提示蓋在設定頁上，正式版沒有作用
        .updateNoticeTests()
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
        // 別處已經有的，這裡不再重複一份：
        // 看多少字、有人聽、顯示我的畫面、即時反應（QC-0012，回報 #94）和構圖線，在主畫面的「拍攝模式」選單；
        // 文字大小、提詞框位置、語音跟隨、畫面優化的開關，在主畫面；素材從主畫面的工具列進；
        // 「成品另存一份」和字幕專案在素材頁；這支影片的字幕樣式在校對頁，新影片用的在「我的風格」。
        Form {
            achievementSection
            passSection
            lessonSection
            homeSection
            guideSection
            promptSection
            videoSection
            recordingSection
            micSection
            styleSection
            subtitleSection
            ScriptBackupSection()
            supportSection
            SettingsHelpSection()
            updateSection
            advancedSection
            SettingsAboutSection()
            // 測試開關放最下面，只有頁尾在它後面
            // 審查員跑的也是測試環境，會看到這一區，所以只留在 Debug。
            #if DEBUG
            UpdateNoticeTestSection(center: UpdateNoticeSetup.center)
            #endif
            Section {
                SettingsFooter()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
        }
        // 開關開著時的底用奶茶色，白色圓鈕才看得清楚。表單裡的選單、滑桿照舊用主色。
        .toggleStyle(ThemedSwitchStyle())
    }

    /// 支援對話：寫意見、附截圖給多米，回覆出現在同一頁。河馬相機原本沒有回饋入口，放在進階前面。
    /// 點進去是「我的回報」清單，再點一張（或「回報新問題」）才是對話頁。這款沒有自畫的分頁列，不用藏
    @ViewBuilder
    private var supportSection: some View {
        if let chat = SupportChatSetup.config {
            Section {
                NavigationLink {
                    SupportChatListView(config: chat, style: SupportChatSetup.style)
                } label: {
                    HStack {
                        Label(SupportChatText.title, systemImage: "bubble.left")
                        Spacer()
                        if supportUnread > 0 {
                            Text(SupportChatText.unreadBadge(supportUnread))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }
            } header: {
                Text("支援")
            } footer: {
                Text(SupportChatText.settingsFooter)
            }
        }
    }

    /// App Store 有新版本時要不要提示。自己一區：跟支援對話放一起的話，那一區下面寫的「這一列」會看不出是哪一列。
    private var updateSection: some View {
        Section {
            UpdateNoticeToggleRow(center: UpdateNoticeSetup.center)
        }
    }

    /// 成就卡，放在最上面：一個 Section 兩列，系統畫成一張圓角卡。
    /// 上面一列是拿到幾張和拿到的郵票，點一張看詳情；下面一列進成就頁。成就永遠開著，不放開關。
    private var achievementSection: some View {
        Section {
            // 左右邊距拿掉，那排郵票才能捲到卡片邊緣（字和小卡自己留 16）。
            AchievementSummaryRow(store: achievements) { achievement in
                stickerDetail = achievement
            }
            .listRowInsets(EdgeInsets(top: 16, leading: 0, bottom: 14, trailing: 0))
            .listRowBackground(AchievementPalette.summaryTop)
            NavigationLink {
                AchievementsView()
            } label: {
                Label(AchievementText.allTitle, systemImage: "seal")
                    .foregroundStyle(AchievementPalette.cream)
            }
            .listRowBackground(AchievementPalette.summaryBottom)
        }
    }

    /// 後製全開：還能免費匯出幾支、買斷、恢復購買，都在內頁。
    private var passSection: some View {
        Section {
            NavigationLink {
                PassView()
            } label: {
                PassRow()
            }
        } header: {
            Text("後製")
        }
    }

    /// 練習稿刪掉了也能從這裡找回來。
    private var lessonSection: some View {
        Section {
            Button {
                onGuide?()
                dismiss()
            } label: {
                Label("再看一次教學", systemImage: "doc.text")
                    .foregroundStyle(.white)
            }
        } header: {
            Text("教學")
        } footer: {
            Text("按了會回到主畫面，換成〈\(GuideScript.title)〉那篇稿。你自己的稿子都還在。")
        }
    }

    /// 主畫面排法 A／B 兩種都做，多米在真機上切著比。提詞框的位置在主畫面的「調整字框」裡拖，回預設位置也在那裡。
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
            // 這顆膠囊只有橫放錄影才看得到，沒開就不列，免得切了沒反應。
            if settings.autoLandscape {
                Picker("模式膠囊", selection: $settings.modeChipStyle) {
                    ForEach(ModeChipStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
            }
        } header: {
            Text("主畫面")
        }
    }

    /// 構圖線選哪一種、濃淡、頭像框大小、錄影中留不留，都在主畫面的「拍攝模式」選單。這裡只留那邊沒有的。
    private var guideSection: some View {
        Section {
            if settings.guideStyle == .head {
                // 品牌外觀二選一（40-decisions #13）：虛線橢圓或 App 圖示那種四角括號，多米真機切著比。
                Toggle("頭像框角括號", isOn: $settings.brandCorners)
                // 偵測到臉、但頭不在框裡：框和畫面四周變紅。沒偵測到臉照舊不警告。
                Toggle("頭不在框裡時變紅", isOn: $settings.redFrameAlert)
            }
            // 主畫面預設只放語音跟隨和一鍵優化，要的人自己打開（回報 #87）。
            Toggle("主畫面也放構圖和防抖鍵", isOn: $settings.showAllQuickToggles)
        } header: {
            Text("構圖")
        }
    }

    /// 文字大小在主畫面調（提詞框調整面板、排法 A 的「大小」鍵），這裡不放。
    private var promptSection: some View {
        Section {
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
            // 畫面優化的開關在主畫面優化鈕的面板，這裡只選套上去時的過場。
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
            Toggle("錄前檢查", isOn: $settings.recordPrecheck)
            Toggle("錄前暖身", isOn: $settings.recordWarmup)
            Toggle("錄完檢查", isOn: $settings.takeCheck)
            if let onUnsaved {
                // 沒存的影片、收著的段落、最近丟掉（留 30 天）都在這張清單裡。主畫面只有還有沒存的影片時才有提示條。
                Button {
                    onUnsaved()
                    dismiss()
                } label: {
                    HStack {
                        Text("沒存的和最近丟掉的影片")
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
        } footer: {
            Text("錄前檢查：按下錄影先花一秒看光線和背景聲音，臉太暗、背光、太吵才會跳提醒。分段錄影只檢查第一段。\n錄前暖身：主畫面多一顆「暖身」，緊張時按一下，花半分鐘呼吸、開嗓、唸一句繞口令。")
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
        lines.append("麥克風模式由系統管，按一下會打開系統選單，選了只對河馬相機有效。要 iOS 26 以上，有些手機選不了。")
        return lines.joined(separator: "\n")
    }

    /// 新影片自動套的樣子。設定裡只有這一個入口，字幕樣式也收在裡面。
    private var styleSection: some View {
        Section {
            NavigationLink("我的風格") {
                MyStyleView()
            }
        } footer: {
            Text("字幕樣式、開場大標題、人名條設定一次，新錄的影片會自動套用。")
        }
    }

    /// 字幕專案從素材頁進（同一批），樣式在「我的風格」或校對頁的樣式面板調。這裡只留字照誰的、一行幾個字。
    private var subtitleSection: some View {
        Section {
            // 以語音為主：字照實際講的字，稿子只拿來對時間、校正錯字。多半的句子就不用再一句句確認。
            Toggle("字幕照我實際講的字", isOn: $settings.captionsFollowSpeech)
            LabeledSlider(title: "直式一行字數", value: $settings.captionCharsPortrait, range: 6...16, step: 1,
                          display: "\(Int(settings.captionCharsPortrait)) 字")
            LabeledSlider(title: "橫式一行字數", value: $settings.captionCharsLandscape, range: 8...24, step: 1,
                          display: "\(Int(settings.captionCharsLandscape)) 字")
            LabeledSlider(title: "SRT 每行最多字數", value: $settings.subtitleMaxChars, range: 8...20, step: 1,
                          display: "\(Int(settings.subtitleMaxChars)) 字")
        } header: {
            Text("字幕")
        } footer: {
            Text("「SRT 每行最多字數」用在還沒對過字幕的影片。對過的，字幕檔照字幕頁的句子寫。")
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

    /// 模式選單的構圖區也用這個顯示百分比。
    static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }
}

/// 構圖線三選一：關、頭像框、九宮格。主畫面的模式選單在用，設定頁不再放一份。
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
