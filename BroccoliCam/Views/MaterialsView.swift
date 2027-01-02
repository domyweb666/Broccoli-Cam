import AVKit
import SwiftUI

/// 素材頁最上面那一條：上次編輯到一半、還沒存的影片。按了要做什麼由主畫面給。
struct MaterialsNotice {
    let text: String
    let actionTitle: String
    let onAction: () -> Void
    let onClose: () -> Void
}

/// 素材頁：做到一半的字幕專案、另存的成品，排成三欄直式縮圖，依日期分區。
/// 頂端只放按鈕：左「完成」，右邊獎盃鈕（打開成就頁）和另存鈕（按下去可以開關「成品另存一份」）。
/// 另存鈕寫同步狀態；iCloud 總開關（CloudSync）關著時只是一顆資料夾圓鈕，不提 iCloud。
/// 標題和支數放在捲動內容最上面：置中擺在頂端的話，字級調大會跟兩邊的按鈕疊在一起。
struct MaterialsView: View {
    /// 錄完的檢查。完成頁在對字幕時要請它讓開。
    let checker: TakeChecker
    /// 完成頁打開／關掉，主畫面要知道（打開時不可以把相機叫起來）。
    var onCaptionEditing: (Bool) -> Void = { _ in }
    var notice: MaterialsNotice?

    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var library = MaterialsLibrary()
    @State private var filter: MaterialsFilter = .all
    @State private var sort: MaterialsSort = .recent
    @State private var favoritesOnly = false
    @State private var playing: MaterialsFolder.Item?
    /// 正在編輯的專案，用完成頁打開：剪輯、聲音、字幕、匯出都在那裡。
    @State private var editing: RecordedVideo?
    @State private var pendingDelete: MaterialsTile?
    /// 正在開的分享選單。
    @State private var sharing: ExportFile?
    /// 付費頁開著，為了分享哪一支跳出來的。
    @State private var paywall: MaterialsTile?
    /// 付費頁關掉之後要接著做的事。直接關掉是 nil。
    @State private var afterPaywall: AfterPaywall?
    /// 從付費頁存的原片存好了。
    @State private var originalSaved = false

    enum AfterPaywall {
        case share(MaterialsTile)
        case original(MaterialsTile)
    }

    private let columns: [GridItem] = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    // 彈出視窗分兩層掛，串太長編譯器會算不完。
    var body: some View {
        dialogs
            .fullScreenCover(item: $editing, onDismiss: {
                onCaptionEditing(false)
                Task { await library.reload() }
            }) { video in
                VideoReviewView(video: video, checker: checker)
            }
    }

    private var dialogs: some View {
        shares
            .sheet(item: $playing) { item in
                MaterialsPlayer(url: item.url)
            }
            // 不用 confirmationDialog：新系統會變成小泡泡、不畫「取消」。刪了不能還原，取消要看得到。
            .alert(deleteTitle, isPresented: deleteShown, presenting: pendingDelete) { tile in
                Button("刪掉", role: .destructive) {
                    Task { await library.delete(tile) }
                }
                Button("取消", role: .cancel) {}
            } message: { tile in
                Text(deleteMessage(tile))
            }
            .alert("沒有成功", isPresented: problemShown) {
                Button("好") {}
            } message: {
                Text(library.problem ?? "")
            }
    }

    private var shares: some View {
        page
            .sheet(item: $sharing) { file in
                ShareSheet(items: [file.url])
            }
            .sheet(item: $paywall, onDismiss: paywallClosed) { tile in
                PaywallView(onUnlocked: { afterPaywall = .share(tile) },
                            onOriginal: { afterPaywall = .original(tile) })
            }
            .alert(PassText.originalSaved, isPresented: $originalSaved) {
                Button("好") {}
            }
    }

    private var page: some View {
        VStack(spacing: 0) {
            topBar
            if let notice {
                UndoToast(text: notice.text, actionTitle: notice.actionTitle,
                          onAction: notice.onAction, onClose: notice.onClose)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                    storageRow
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                    filterRow
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                    content
                }
                .padding(.bottom, 24)
            }
            .refreshable { await library.reload() }
        }
        .background(Color.black.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await library.reload() }
        // 有成品還在傳 iCloud、或還在下載：每 5 秒看一次好了沒。
        .task(id: isWaitingForCloud) {
            guard isWaitingForCloud else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                await library.reloadFiles()
            }
        }
    }

    // MARK: - 頂端

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                dismiss()
            } label: {
                Text("完成")
                    .font(.body)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(Color.white.opacity(0.12), in: Capsule())
                    .touchArea()
            }
            .buttonStyle(.plain)
            .fixedSize()
            Spacer(minLength: 8)
            NavigationLink {
                AchievementsView()
            } label: {
                Image(systemName: "trophy")
                    .font(.body)
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.12), in: Circle())
                    .touchArea()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("成就")
            syncMenu
        }
        // 輔助使用的大字會把這一列撐破，字級最大到 xxxLarge。
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    /// 大標題跟著內容捲走，頂端那一列才放得下三顆鈕。
    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("素材")
                .font(.largeTitle.bold())
                .foregroundStyle(.white)
            Text(summaryText)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.white.opacity(0.6))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var syncState: MaterialsSyncState {
        MaterialsShelf.syncState(isOn: settings.iCloudMaterials, place: library.place, files: library.files)
    }

    private var isWaitingForCloud: Bool {
        syncState == .uploading || library.files.contains { $0.isRemote }
    }

    private var syncMenu: some View {
        Menu {
            Toggle("成品另存一份", isOn: $settings.iCloudMaterials)
            Section {
                Text(whereText)
            }
        } label: {
            if CloudSync.isEnabled {
                syncLabel
            } else {
                // 跟獎盃鈕一樣大的圓鈕。開關和存在哪裡都在選單裡。
                Image(systemName: "folder")
                    .font(.body)
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.12), in: Circle())
                    .touchArea()
            }
        }
        .accessibilityLabel(syncSpokenLabel)
    }

    private var syncLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: syncState.icon)
                .foregroundStyle(Theme.accent)
            Text(syncState.title)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.footnote)
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Color.white.opacity(0.12), in: Capsule())
        .touchArea()
    }

    private var syncSpokenLabel: String {
        if CloudSync.isEnabled { return L("同步狀態：\(syncState.title)") }
        return settings.iCloudMaterials ? L("成品另存一份：開") : L("成品另存一份：關")
    }

    private var whereText: String {
        guard settings.iCloudMaterials else {
            guard CloudSync.isEnabled else { return L("現在成品只存進照片。打開後，素材頁也會留一份。") }
            return L("現在成品只存進照片。打開後會另存一份到 iCloud 雲碟，素材頁也看得到，會算進你的 iCloud 空間。")
        }
        guard CloudSync.isEnabled else {
            return L("在完成頁匯出的成品，另存一份在「檔案」App 的「我的 iPhone › 河馬相機 › 成品」。")
        }
        guard let place = library.place else { return L("正在確認存在哪裡。") }
        if place.isCloud {
            // 以前存在手機裡的沒有搬上去，要講，不然「已同步」會讓人以為全部都在 iCloud。
            guard library.files.contains(where: { !$0.isCloud }) else {
                return L("在完成頁匯出的成品，另存一份在 iCloud 雲碟的「河馬相機」資料夾，換手機、在電腦上都找得到。")
            }
            return L("在完成頁匯出的成品，另存一份在 iCloud 雲碟的「河馬相機」資料夾，換手機、在電腦上都找得到。之前存在「檔案」App「我的 iPhone › 河馬相機 › 成品」的還在原處，沒有搬上去。")
        }
        return L("這支手機現在用不到 iCloud，先存在「檔案」App 的「我的 iPhone › 河馬相機 › 成品」。")
    }

    /// 只寫支數：容量在正下方儲存空間那一列已經有。
    private var summaryText: String {
        guard let tiles = library.tiles else { return L("讀取中") }
        return L("\(tiles.count) 支影片")
    }

    // MARK: - 儲存空間、篩選

    private var storageRow: some View {
        let used: Int64 = library.totalBytes
        let fraction: Double = MaterialsShelf.usedFraction(used: used, available: library.available)
        return VStack(spacing: 6) {
            HStack(spacing: 0) {
                Text("儲存空間")
                Spacer(minLength: 8)
                Text(MaterialsShelf.sizeText(used))
                    .foregroundStyle(Theme.accent)
                if let free = library.available {
                    Text(" · \(MaterialsShelf.sizeText(free)) 可用")
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.6))
            // 大字級寧可縮小也不折行。
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.15))
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: used > 0 ? max(4, geo.size.width * fraction) : 0)
                }
            }
            .frame(height: 4)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    /// 一列排不下就換排法：先把排序選單縮成一顆圖示，再不夠才折成兩列。篩選的字不可以被擠成「…」。
    private var filterRow: some View {
        ViewThatFits(in: .horizontal) {
            filterLine(showsSortTitle: true)
            filterLine(showsSortTitle: false)
            filterTwoLines
        }
        // 篩選的字不截斷，字級再大三顆會超出右邊，所以最大到 accessibility1。
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func filterLine(showsSortTitle: Bool) -> some View {
        HStack(spacing: 0) {
            filterChips
            Spacer(minLength: 4)
            sortMenu(showsTitle: showsSortTitle)
            favoritesButton
        }
        // 愛心的點擊範圍比圓圈大，往右讓出來，圓圈照舊靠邊對齊。
        .padding(.trailing, -6)
    }

    private var filterTwoLines: some View {
        VStack(alignment: .leading, spacing: 0) {
            filterChips
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                sortMenu(showsTitle: true)
                favoritesButton
            }
            .padding(.trailing, -6)
        }
    }

    private var filterChips: some View {
        HStack(spacing: 6) {
            ForEach(MaterialsFilter.allCases, id: \.self) { item in
                filterChip(item)
            }
        }
    }

    /// showsTitle 關掉時只剩一顆圖示鈕，旁白唸的字一樣。
    private func sortMenu(showsTitle: Bool) -> some View {
        Menu {
            Picker("排序", selection: $sort) {
                ForEach(MaterialsSort.allCases, id: \.self) { item in
                    Text(item.title).tag(item)
                }
            }
        } label: {
            sortLabel(showsTitle: showsTitle)
        }
        .accessibilityLabel("排序：\(sort.title)")
    }

    @ViewBuilder
    private func sortLabel(showsTitle: Bool) -> some View {
        if showsTitle {
            HStack(spacing: 4) {
                Text(sort.title)
                    .lineLimit(1)
                    .fixedSize()
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Color.white.opacity(0.12), in: Capsule())
            .touchArea()
        } else {
            Image(systemName: "arrow.up.arrow.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Color.white.opacity(0.12), in: Circle())
                .touchArea()
        }
    }

    private var favoritesButton: some View {
        Button {
            favoritesOnly.toggle()
        } label: {
            Image(systemName: favoritesOnly ? "heart.fill" : "heart")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(favoritesOnly ? Theme.accent : .white)
                .frame(width: 32, height: 32)
                .background(favoritesOnly ? Theme.accent.opacity(0.22) : Color.white.opacity(0.12), in: Circle())
                .touchArea()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("只看收藏")
        .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
    }

    private func filterChip(_ item: MaterialsFilter) -> some View {
        let selected: Bool = filter == item
        return Button {
            filter = item
        } label: {
            Text(item.title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.accent : .white.opacity(0.75))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(selected ? Theme.accent.opacity(0.22) : Color.clear, in: Capsule())
                .touchArea()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - 格子

    private var sections: [MaterialsSection] {
        let shown: [MaterialsTile] = MaterialsShelf.visible(
            library.resolved(library.tiles ?? []),
            filter: filter,
            favoritesOnly: favoritesOnly,
            favorites: library.favorites
        )
        return MaterialsShelf.sections(shown, sort: sort)
    }

    @ViewBuilder
    private var content: some View {
        if let tiles = library.tiles {
            let found: [MaterialsSection] = sections
            if tiles.isEmpty {
                emptyNote(settings.iCloudMaterials
                          ? L("還沒有影片。錄完一支、在完成頁匯出後會出現在這裡。")
                          : L("還沒有影片。開始剪輯或上字幕的會放在這裡，匯出的在照片裡。錄完還沒存的，在設定的「沒存的和最近丟掉的影片」。\n匯出的也想留一份在這裡，點右上角打開「成品另存一份」。"))
            } else if found.isEmpty {
                emptyNote(favoritesOnly ? L("這裡還沒有收藏的影片。長按影片可以收藏。") : L("這裡沒有影片。"))
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(found) { section in
                        if let title = section.title {
                            Text(title)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .padding(.top, 20)
                                .padding(.bottom, 8)
                                .accessibilityAddTraits(.isHeader)
                        } else {
                            Color.clear.frame(height: 12)
                        }
                        LazyVGrid(columns: columns, spacing: 3) {
                            ForEach(section.tiles) { tile in
                                tileView(tile)
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
        }
    }

    private func emptyNote(_ text: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "film.stack")
                .font(.system(size: 36))
                .foregroundStyle(.white.opacity(0.35))
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 40)
        .padding(.top, 80)
    }

    private func tileView(_ tile: MaterialsTile) -> some View {
        let share = library.shareTarget(tile)
        return MaterialsTileView(
            tile: tile,
            spec: library.meta[tile.id]?.spec,
            isFavorite: library.isFavorite(tile),
            canShare: share != nil,
            shareTitle: (share?.original ?? false) ? L("分享原片") : L("分享"),
            loadThumbnail: { await library.thumbnail(for: tile) },
            onOpen: { open(tile) },
            onShare: { self.share(tile) },
            onFavorite: { library.toggleFavorite(tile) },
            onDelete: { pendingDelete = tile }
        )
    }

    // MARK: - 動作

    /// 分享。專案裡燒好的影片是後製成品，先問額度，按了就記一支；原片和另存過的成品不問。
    private func share(_ tile: MaterialsTile) {
        guard let target = library.shareTarget(tile) else { return }
        if let project = library.burnedProject(tile) {
            guard PurchaseStore.shared.allows(project, script: "") else {
                paywall = tile
                return
            }
            PurchaseStore.shared.count(project)
        }
        sharing = ExportFile(url: target.url)
    }

    private func paywallClosed() {
        guard let next = afterPaywall else { return }
        afterPaywall = nil
        switch next {
        case .share(let tile):
            share(tile)
        case .original(let tile):
            guard let project = library.burnedProject(tile) else { return }
            Task {
                switch await CaptionEditorModel.exportOriginal(project) {
                case .success: originalSaved = true
                case .failure(let error): library.problem = error.localizedDescription
                }
            }
        }
    }

    private func open(_ tile: MaterialsTile) {
        switch tile.kind {
        case .file(let item):
            if item.isRemote {
                library.problem = L("這支還在從 iCloud 下載，等一下再點。")
            } else {
                playing = item
            }
        case .project(let id):
            guard let entry = library.entries[id] else { return }
            if entry.isMissingVideo {
                library.problem = CaptionStoreError.videoMissing.localizedDescription
                return
            }
            guard let project = entry.project, let video = FinishModel.video(for: project) else {
                library.problem = L("這個專案這次讀不到，等一下再試。")
                Task { await library.reload() }
                return
            }
            onCaptionEditing(true)
            editing = video
        }
    }

    private var deleteTitle: String {
        (pendingDelete?.isEditing ?? false) ? L("刪掉這個字幕專案？") : L("刪掉這支成品？")
    }

    private func deleteMessage(_ tile: MaterialsTile) -> String {
        if tile.isEditing {
            return L("這裡的原片和燒好的影片會一起刪掉，不能復原。存在照片裡的不受影響。")
        }
        if tile.file?.isCloud == true {
            return L("iCloud 雲碟裡的這一份會刪掉，不能復原。存在照片裡的不受影響。")
        }
        return L("素材頁的這一份會刪掉，不能復原。存在照片裡的不受影響。")
    }

    private var deleteShown: Binding<Bool> {
        Binding<Bool>(
            get: { pendingDelete != nil },
            set: { shown in
                if !shown { pendingDelete = nil }
            }
        )
    }

    private var problemShown: Binding<Bool> {
        Binding<Bool>(
            get: { library.problem != nil },
            set: { shown in
                if !shown { library.problem = nil }
            }
        )
    }
}

/// 一格：直式縮圖，左上規格、規格下面一排「編輯中」、左下愛心（可點）、右下時長。長按：分享、收藏、刪除。
private struct MaterialsTileView: View {
    let tile: MaterialsTile
    let spec: String?
    let isFavorite: Bool
    let canShare: Bool
    let shareTitle: String
    let loadThumbnail: () async -> UIImage?
    let onOpen: () -> Void
    let onShare: () -> Void
    let onFavorite: () -> Void
    let onDelete: () -> Void

    @State private var image: UIImage?

    private var isRemote: Bool { tile.file?.isRemote ?? false }

    var body: some View {
        Button(action: onOpen) {
            Color.white.opacity(0.08)
                .aspectRatio(9.0 / 16.0, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: isRemote ? "icloud.and.arrow.down" : "film")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.35))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(alignment: .topLeading) { topBadges }
                .overlay(alignment: .bottomTrailing) { durationBadge }
                .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spokenLabel)
        .overlay(alignment: .bottomLeading) { heartButton }
        .contextMenu {
            if canShare {
                Button(action: onShare) {
                    Label(shareTitle, systemImage: "square.and.arrow.up")
                }
            }
            Button(action: onFavorite) {
                Label(isFavorite ? "取消收藏" : "收藏", systemImage: isFavorite ? "heart.slash" : "heart")
            }
            Button(role: .destructive, action: onDelete) {
                Label("刪除", systemImage: "trash")
            }
        }
        .task(id: tile.id) {
            image = await loadThumbnail()
        }
    }

    /// 左上直的疊：規格自己一排、「編輯中」在它下面。排同一排時格子太窄，規格字會被「編輯中」擠小、截斷。
    private var topBadges: some View {
        VStack(alignment: .leading, spacing: 3) {
            specBadge
            editingBadge
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(5)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var specBadge: some View {
        if let spec {
            Text(spec)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .truncationMode(.tail)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
        }
    }

    @ViewBuilder private var editingBadge: some View {
        if tile.isEditing {
            Text("編輯中")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AchievementPalette.onAccent)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Theme.accent, in: Capsule())
        }
    }

    @ViewBuilder private var durationBadge: some View {
        if let duration = tile.duration {
            Text(MaterialsShelf.durationText(duration))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .padding(5)
                .accessibilityHidden(true)
        }
    }

    private var heartButton: some View {
        Button(action: onFavorite) {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 2)
                .padding(7)
                .frame(width: 44, height: 44, alignment: .bottomLeading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")
    }

    private var spokenLabel: String {
        var parts: [String] = [tile.isEditing ? L("編輯中的字幕專案") : L("成品")]
        if let duration = tile.duration {
            parts.append(L("長度 \(MaterialsShelf.durationText(duration))"))
        }
        if isRemote { parts.append(L("還在從 iCloud 下載")) }
        if isFavorite { parts.append(L("已收藏")) }
        return parts.joined(separator: "，")
    }
}

private extension View {
    /// 看起來一樣大，按得到的範圍至少 44×44。
    func touchArea() -> some View {
        frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
}

/// 點成品原地播。
private struct MaterialsPlayer: View {
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            }
        }
        .onAppear {
            let made = AVPlayer(url: url)
            player = made
            made.play()
        }
        .onDisappear { player?.pause() }
    }
}
