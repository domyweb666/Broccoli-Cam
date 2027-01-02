import PhotosUI
import SwiftUI
import UIKit

/// 「畫面」頁：自動推近、開場大標題、人名條，和每一句的推近、配圖。上面播的是成品，改了馬上看得到。
/// 當 fullScreenCover 的內容，外觀照剪一剪頁（CutEditorView）。
struct LookEditorView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var camera: CameraService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: LookEditorModel

    @State private var askLeave = false
    /// 正在幫哪一句選圖。
    @State private var pickingFor: UUID?
    @State private var showsPicker = false
    @State private var picked: PhotosPickerItem?
    @FocusState private var typing: LookEditorModel.Field?

    init(projectID: UUID) {
        _model = StateObject(wrappedValue: LookEditorModel(id: projectID))
    }

    var body: some View {
        lifecycle
            .alert("「畫面」還沒存成功", isPresented: $askLeave) {
                Button("再存一次") { leave() }
                Button("不存離開", role: .destructive) { dismiss() }
                Button("取消", role: .cancel) {}
            } message: {
                Text(model.saveError ?? "")
            }
            .photosPicker(isPresented: $showsPicker, selection: $picked, matching: .images)
            .onChange(of: picked) { _, item in
                guard let item else { return }
                // 清掉，下次選同一張才會有反應。
                picked = nil
                guard let lineID = pickingFor else { return }
                pickingFor = nil
                model.setPicture(item, for: lineID)
            }
            .tint(Theme.accent)
            .statusBarHidden(true)
    }

    private var lifecycle: some View {
        screen
            .onAppear(perform: appeared)
            .onDisappear {
                model.teardown()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    model.returnToForeground()
                } else {
                    model.leaveForeground(toBackground: phase == .background)
                }
            }
            .onChange(of: typing) { _, _ in
                model.endTyping()
            }
    }

    private func appeared() {
        // 鏡頭和麥克風先放掉，音訊才切得到播放。
        camera.stop()
        let camera = self.camera
        model.start(log: { [weak camera] message in
            camera?.log(message)
        })
    }

    private var screen: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch model.phase {
            case .loading:
                waiting
            case .failed(let message):
                failed(message)
            case .ready:
                editor
            }
        }
    }

    // MARK: - 還沒準備好

    private var waiting: some View {
        VStack(spacing: 24) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
            CaptionTextButton(title: L("取消")) { dismiss() }
        }
    }

    private func failed(_ message: String) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            Text(message)
                .font(.body)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            CaptionWideButton(title: L("再試一次"), prominent: true) { model.retry() }
            CaptionWideButton(title: L("關閉"), prominent: false) { dismiss() }
        }
        .padding(24)
    }

    // MARK: - 改畫面

    private var editor: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                topBar
                videoArea(in: geo.size)
                LookTransport(model: model, clock: model.clock)
                if let message = model.saveError {
                    ScriptErrorBanner(message: message) {
                        model.saveError = nil
                    }
                }
                options
                // 打字時鍵盤佔掉一半，先收起來，欄位才看得到。
                if typing == nil { bottomBar }
            }
        }
        .overlay(alignment: .center) {
            noteBubble
        }
    }

    private var topBar: some View {
        HStack(spacing: 0) {
            CaptionIconButton(icon: "xmark", label: L("關掉"), action: leave)
            Spacer(minLength: 4)
            Text("畫面")
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            CaptionIconButton(icon: "arrow.uturn.backward", label: L("復原")) { model.undo() }
                .disabled(!model.canUndo)
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
    }

    /// 比剪一剪頁大一點：這一頁就是在看畫面長怎樣。
    private func videoArea(in size: CGSize) -> some View {
        let ratio: CGFloat = model.project.isLandscape ? 9.0 / 16.0 : 16.0 / 9.0
        let maxHeight: CGFloat = max(80, size.height * 0.32)
        let maxWidth: CGFloat = max(80, size.width - 32)
        let height: CGFloat = min(maxHeight, maxWidth * ratio)
        let width: CGFloat = height / ratio
        return CutPlayerSurface(player: model.player)
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay { playerProblem }
            .contentShape(Rectangle())
            .onTapGesture { model.togglePlay() }
            .accessibilityLabel(model.isPlaying ? "暫停" : "播放")
            .accessibilityAddTraits(.isButton)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var playerProblem: some View {
        if let message = model.playerProblem {
            ZStack {
                Color.black
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.yellow)
                    .multilineTextAlignment(.center)
                    .padding(8)
            }
        }
    }

    private var options: some View {
        ScrollView {
            VStack(spacing: 12) {
                pushCard
                openerCard
                nameCard
                lineSection
                rememberSection
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .frame(maxHeight: .infinity)
    }

    private var bottomBar: some View {
        let isLoading: Bool = !model.loadingPictures.isEmpty
        return CaptionWideButton(title: isLoading ? L("圖片還在放進來") : L("完成"), prominent: true, busy: isLoading,
                                 action: leave)
            .disabled(isLoading)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(CutLook.editorBar.ignoresSafeArea(edges: .bottom))
    }

    @ViewBuilder
    private var noteBubble: some View {
        if let note = model.note {
            Text(note)
                .font(.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(.black.opacity(0.8), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.2)))
                .padding(.horizontal, 24)
                .allowsHitTesting(false)
                // show 已經唸過一次。
                .accessibilityHidden(true)
        }
    }

    // MARK: - 三個開關

    private var pushCard: some View {
        card {
            toggleRow(L("自動推近"), isOn: Binding(get: { model.project.visuals.pushIn }, set: { model.setPushIn($0) }))
            // 日文、韓文還不會挑重點字，只有剪掉的地方會推近。
            small(model.project.spokenLanguage.picksEmphasis
                  ? L("剪掉的地方和重點句，畫面會稍微放大。") : L("剪掉的地方，畫面會稍微放大。"))
            if model.project.visuals.pushIn {
                Text(pushStatus)
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var pushStatus: String {
        let count: Int = model.plan.pushes.count
        if count > 0 { return L("現在有 \(count) 處") }
        return model.rows.isEmpty ? L("現在還沒有要放大的地方") : L("現在還沒有要放大的地方，可以按下面句子旁邊的放大鏡自己加")
    }

    private var openerCard: some View {
        let opener: OpenerCard = model.project.visuals.opener
        return card {
            toggleRow(L("開場大標題"),
                      isOn: Binding(get: { model.project.visuals.opener.isOn }, set: { model.setOpener($0) }))
            small(L("影片一開始用大字顯示 3 秒。"))
            if opener.isOn {
                field(L("打一句標題"), label: L("大標題"), text: \.opener.text, as: .title)
                if opener.shown == nil {
                    warning(L("還沒打字，影片上不會出現。"))
                }
            }
        }
    }

    private var nameCard: some View {
        let tag: NameTag = model.project.visuals.nameTag
        return card {
            toggleRow(L("人名條"),
                      isOn: Binding(get: { model.project.visuals.nameTag.isOn }, set: { model.setNameTag($0) }))
            small(L("影片前面顯示 5 秒，讓大家知道你是誰。"))
            if tag.isOn {
                field(L("名字"), label: L("名字"), text: \.nameTag.name, as: .name)
                field(L("身分，例如：國小老師"), label: L("身分"), text: \.nameTag.role, as: .role)
                if !tag.isShown {
                    warning(L("還沒打名字，影片上不會出現。"))
                }
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            content()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CutLook.sheet, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
        }
        .toggleStyle(.switch)
        .tint(Theme.switchOn)
        .frame(minHeight: 44)
    }

    private func small(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(CutLook.text72)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func warning(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.yellow)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func field(_ prompt: String, label: String, text: KeyPath<VisualSettings, String>,
                       as field: LookEditorModel.Field) -> some View {
        // 每次都讀最新的字，注音選字的時候才不會被蓋回去。
        TextField(prompt, text: Binding(get: { model.project.visuals[keyPath: text] },
                                        set: { model.typed($0, in: field) }))
            .focused($typing, equals: field)
            .submitLabel(.done)
            .font(.body)
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel(label)
    }

    // MARK: - 每一句

    @ViewBuilder
    private var lineSection: some View {
        if model.rows.isEmpty {
            noLines
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(lineHelp)
                    .font(.footnote)
                    .foregroundStyle(CutLook.text72)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                LazyVStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        lineRow(row)
                    }
                }
                .background(CutLook.sheet, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding(.top, 4)
        }
    }

    private var lineHelp: String {
        model.project.visuals.pushIn
            ? L("點句子，影片會跳到那裡。按放大鏡，可以選那一句要不要放大。按圖片，講那一句的時候會放你選的圖。")
            : L("點句子，影片會跳到那裡。按圖片，講那一句的時候會放你選的圖。")
    }

    private func lineRow(_ row: LookRow) -> some View {
        VStack(spacing: 0) {
            LookLineRow(row: row, isPlaying: model.playingID == row.id,
                        showsPush: model.project.visuals.pushIn,
                        isLoading: model.loadingPictures.contains(row.id),
                        folder: model.folder, isLandscape: model.project.isLandscape,
                        onJump: { model.jump(to: row) },
                        onPush: { model.togglePush(row) },
                        onPick: { pick(for: row) },
                        onLayout: { model.setLayout($0, for: row) },
                        onRemove: { model.removePicture(for: row) })
            Rectangle()
                .fill(CutLook.fill12)
                .frame(height: 0.5)
                .padding(.leading, 12)
        }
    }

    /// 清單是空的：說原因、還能做什麼。
    private var noLines: some View {
        card {
            Text(noLinesTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            small(L("所以這裡沒有句子，也沒辦法幫某一句配圖。開場大標題和人名條還是可以用，有剪過的話，自動推近也可以用。"))
            if needsSpeechPermission {
                CaptionTextButton(title: L("前往設定")) {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
                .padding(.leading, -16)
            }
        }
    }

    private var needsSpeechPermission: Bool {
        model.project.lines.isEmpty && !SpeechFollower.isAuthorized
    }

    private var noLinesTitle: String {
        if model.isAllCut { return L("這支影片的句子都剪掉了") }
        return needsSpeechPermission ? L("還沒有打開語音辨識，不知道你講了什麼") : L("這支影片沒有聽到講話")
    }

    // MARK: - 以後每支都這樣

    private var rememberSection: some View {
        VStack(spacing: 6) {
            CaptionWideButton(title: model.isRemembered ? L("記住了") : L("以後每支都這樣"),
                              icon: model.isRemembered ? "checkmark" : nil, prominent: false) {
                typing = nil
                model.remember(in: settings)
            }
            .disabled(model.isRemembered)
            Text("新影片會自動用一樣的大標題、人名條和字幕樣式，大標題的字用那支稿子的第一句。推近會在按「一鍵整理」時打開。")
                .font(.footnote)
                .foregroundStyle(CutLook.text60)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .padding(.top, 8)
    }

    // MARK: - 動作

    private func pick(for row: LookRow) {
        typing = nil
        model.pause()
        pickingFor = row.id
        showsPicker = true
    }

    /// 改了就存；離開前再寫一次，沒寫成功先問。
    private func leave() {
        typing = nil
        model.finish { saved in
            if saved {
                dismiss()
            } else {
                askLeave = true
            }
        }
    }
}

// MARK: - 播放列

/// 播放鍵、進度、時間。只有這一條跟著時間重畫。
private struct LookTransport: View {
    @ObservedObject var model: LookEditorModel
    @ObservedObject var clock: CaptionClock

    private var duration: Double { max(0.1, model.duration) }

    var body: some View {
        HStack(spacing: 6) {
            CaptionIconButton(icon: model.isPlaying ? "pause.fill" : "play.fill",
                              label: model.isPlaying ? L("暫停") : L("播放")) {
                model.togglePlay()
            }
            Slider(value: position, in: 0...duration) { editing in
                if editing { model.pause() }
            }
            .accessibilityLabel("播放位置")
            .accessibilityValue(CutTime.position(clock.time))
            Text("\(CutTime.position(clock.time)) / \(CutTime.length(model.duration))")
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(CutLook.text72)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 48)
        .disabled(model.playerProblem != nil)
    }

    private var position: Binding<Double> {
        Binding<Double>(
            get: { min(max(0, clock.time), duration) },
            set: { model.scrub(to: $0) }
        )
    }
}

// MARK: - 一句

/// 色條（正在播是奶油白）｜時間碼｜句子｜推近鍵｜配圖鍵或縮圖。輔助使用的大字時兩顆鍵放到句子下面。
private struct LookLineRow: View {
    let row: LookRow
    let isPlaying: Bool
    /// 自動推近關著就沒有推近鍵。
    let showsPush: Bool
    let isLoading: Bool
    let folder: URL
    let isLandscape: Bool
    let onJump: () -> Void
    let onPush: () -> Void
    let onPick: () -> Void
    let onLayout: (LinePicture.Layout) -> Void
    let onRemove: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(isPlaying ? Theme.accent : CutLook.doneMark)
                .frame(width: 4)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    words
                    HStack(spacing: 12) { tools }
                }
            } else {
                words
                HStack(spacing: 2) { tools }
            }
        }
        .padding(.vertical, 8)
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(minHeight: 60)
    }

    private var words: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(CutTime.code(row.line.start))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(CutLook.text60)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.line.text)
                    .font(.body.weight(isPlaying ? .semibold : .regular))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                if let picture = row.line.picture {
                    Text(L("配圖・\(LookPictureMenu.label(picture.layout, isLandscape: isLandscape))"))
                        .font(.caption)
                        .foregroundStyle(CutLook.text72)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: onJump)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var tools: some View {
        if showsPush { pushButton }
        if isLoading {
            ProgressView()
                .tint(.white)
                .frame(width: 44, height: 44)
                .accessibilityLabel("圖片還在放進來")
        } else if let picture = row.line.picture {
            LookPictureMenu(picture: picture, url: folder.appendingPathComponent(picture.file),
                            isLandscape: isLandscape, sentence: row.line.text,
                            onLayout: onLayout, onPick: onPick, onRemove: onRemove)
        } else {
            Button(action: onPick) {
                Image(systemName: "photo")
                    .font(.body)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(CutLook.text72)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("加配圖")
            .accessibilityHint(row.line.text)
        }
    }

    private var pushButton: some View {
        Button(action: onPush) {
            Image(systemName: "plus.magnifyingglass")
                .font(.body)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(row.isPushed ? Color.black : CutLook.text72)
                .frame(width: 36, height: 36)
                .background(row.isPushed ? Theme.accent : Color.clear, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("推近")
        .accessibilityValue(row.isPushed ? "開" : "關")
        .accessibilityHint(row.line.text)
    }
}

/// 有配圖的那句：小縮圖，點了選放法、換一張、拿掉。
private struct LookPictureMenu: View {
    let picture: LinePicture
    let url: URL
    let isLandscape: Bool
    let sentence: String
    let onLayout: (LinePicture.Layout) -> Void
    let onPick: () -> Void
    let onRemove: () -> Void

    @State private var image: UIImage?
    /// 檔案不見了、讀不出來。
    @State private var isMissing = false

    /// 橫式影片的小卡放在右邊（LookRenderer.cardFrame），名稱跟著換。
    static func label(_ layout: LinePicture.Layout, isLandscape: Bool) -> String {
        layout == .card && isLandscape ? L("右邊小卡") : layout.label
    }

    var body: some View {
        Menu {
            ForEach(LinePicture.Layout.allCases) { layout in
                Button {
                    onLayout(layout)
                } label: {
                    if layout == picture.layout {
                        Label(Self.label(layout, isLandscape: isLandscape), systemImage: "checkmark")
                    } else {
                        Text(Self.label(layout, isLandscape: isLandscape))
                    }
                }
            }
            Divider()
            Button("換一張", systemImage: "photo", action: onPick)
            Button("拿掉", systemImage: "trash", role: .destructive, action: onRemove)
        } label: {
            thumbnail
        }
        .accessibilityLabel("這句的配圖")
        .accessibilityValue(isMissing ? L("圖片讀不到") : Self.label(picture.layout, isLandscape: isLandscape))
        .accessibilityHint(sentence)
        .task(id: url) {
            let made: UIImage? = await LookThumbnails.image(at: url)
            guard !Task.isCancelled else { return }
            image = made
            isMissing = made == nil
        }
    }

    private var thumbnail: some View {
        ZStack {
            CutLook.fill16
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if isMissing {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.yellow)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
    }
}
