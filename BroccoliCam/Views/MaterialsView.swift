import AVKit
import SwiftUI

/// 素材頁：做到一半的字幕專案、另存的成品，排成三欄直式縮圖，依日期分區。
/// 頂端：左「完成」、中間標題和總數、右邊同步狀態（按下去可以開關「成品另存一份」）；獎盃鈕打開成就頁。
struct MaterialsView: View {
    /// 校對頁打開／關掉，主畫面要知道（打開時不可以把相機叫起來）。
    var onCaptionEditing: (Bool) -> Void = { _ in }

    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var library = MaterialsLibrary()
    @State private var filter: MaterialsFilter = .all
    @State private var sort: MaterialsSort = .recent
    @State private var favoritesOnly = false
    @State private var playing: MaterialsFolder.Item?
    @State private var editing: CaptionTicket?
    @State private var pendingDelete: MaterialsTile?

    private let columns: [GridItem] = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    // 彈出視窗分兩層掛，串太長編譯器會算不完。
    var body: some View {
        dialogs
            .fullScreenCover(item: $editing, onDismiss: {
                onCaptionEditing(false)
                Task { await library.reload() }
            }) { ticket in
                CaptionEditorView(projectID: ticket.id)
            }
    }

    private var dialogs: some View {
        page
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

    private var page: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    storageRow
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                    filterRow
                        .padding(.horizontal, 16)
                        .padding(.top, 16)
                    content
                }
                .padding(.bottom, 24)
            }
            .refreshable { await library.reload() }
        }
        .background(Color.black.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await library.reload() }
        // 有成品還在傳 iCloud：每 5 秒看一次傳完沒。
        .task(id: syncState == .uploading) {
            guard syncState == .uploading else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                await library.reloadFiles()
            }
        }
    }

    // MARK: - 頂端

    private var topBar: some View {
        ZStack {
            VStack(spacing: 1) {
                Text("素材")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(summaryText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: 140)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                Button("完成") { dismiss() }
                    .font(.body)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(Color.white.opacity(0.12), in: Capsule())
                    .buttonStyle(.plain)
                NavigationLink {
                    AchievementsView()
                } label: {
                    Image(systemName: "trophy")
                        .font(.body)
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("成就")
                Spacer(minLength: 8)
                syncMenu
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var syncState: MaterialsSyncState {
        MaterialsShelf.syncState(isOn: settings.iCloudMaterials, place: library.place, files: library.files)
    }

    private var syncMenu: some View {
        Menu {
            Toggle("成品另存一份", isOn: $settings.iCloudMaterials)
            Section {
                Text(whereText)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: syncState.icon)
                    .foregroundStyle(Theme.accent)
                Text(syncState.title)
                    .lineLimit(1)
            }
            .font(.footnote)
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Color.white.opacity(0.12), in: Capsule())
        }
        .accessibilityLabel("同步狀態：\(syncState.title)")
    }

    private var whereText: String {
        guard settings.iCloudMaterials else { return "關掉了：成品只存進照片。" }
        guard let place = library.place else { return "正在確認存在哪裡。" }
        if place.isCloud {
            return "在完成頁匯出的成品，另存一份在 iCloud Drive 的「花椰菜相機」資料夾，換手機、在電腦上都找得到。"
        }
        return "這支手機現在用不到 iCloud，先存在「檔案」App 的「我的 iPhone › 花椰菜相機 › 成品」。"
    }

    private var summaryText: String {
        guard let tiles = library.tiles else { return "讀取中" }
        return "\(tiles.count) 支影片 · \(MaterialsShelf.sizeText(library.totalBytes))"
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

    private var filterRow: some View {
        HStack(spacing: 6) {
            ForEach(MaterialsFilter.allCases, id: \.self) { item in
                filterChip(item)
            }
            Spacer(minLength: 4)
            Menu {
                Picker("排序", selection: $sort) {
                    ForEach(MaterialsSort.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(sort.title)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Color.white.opacity(0.12), in: Capsule())
            }
            .accessibilityLabel("排序：\(sort.title)")
            Button {
                favoritesOnly.toggle()
            } label: {
                Image(systemName: favoritesOnly ? "heart.fill" : "heart")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(favoritesOnly ? Theme.accent : .white)
                    .frame(width: 32, height: 32)
                    .background(favoritesOnly ? Theme.accent.opacity(0.22) : Color.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("只看收藏")
            .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
        }
    }

    private func filterChip(_ item: MaterialsFilter) -> some View {
        let selected: Bool = filter == item
        return Button {
            filter = item
        } label: {
            Text(item.title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.accent : .white.opacity(0.75))
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(selected ? Theme.accent.opacity(0.22) : Color.clear, in: Capsule())
                .contentShape(Capsule())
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
                emptyNote("還沒有影片。錄完一支、在完成頁匯出後會出現在這裡。")
            } else if found.isEmpty {
                emptyNote(favoritesOnly ? "這裡還沒有收藏的影片。長按影片可以收藏。" : "這裡沒有影片。")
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
            shareURL: share?.url,
            shareTitle: (share?.original ?? false) ? "分享原片" : "分享",
            loadThumbnail: { await library.thumbnail(for: tile) },
            onOpen: { open(tile) },
            onFavorite: { library.toggleFavorite(tile) },
            onDelete: { pendingDelete = tile }
        )
    }

    // MARK: - 動作

    private func open(_ tile: MaterialsTile) {
        switch tile.kind {
        case .file(let item):
            if item.isRemote {
                library.problem = "這支還在從 iCloud 下載，等一下再點。"
            } else {
                playing = item
            }
        case .project(let id):
            guard let entry = library.entries[id] else { return }
            if entry.isMissingVideo {
                library.problem = CaptionStoreError.videoMissing.localizedDescription
                return
            }
            guard entry.project != nil else {
                library.problem = "這個專案這次讀不到，等一下再試。"
                Task { await library.reload() }
                return
            }
            onCaptionEditing(true)
            editing = CaptionTicket(id: id)
        }
    }

    private var deleteTitle: String {
        (pendingDelete?.isEditing ?? false) ? "刪掉這個字幕專案？" : "刪掉這支成品？"
    }

    private func deleteMessage(_ tile: MaterialsTile) -> String {
        if tile.isEditing {
            return "這裡的原片和燒好的影片會一起刪掉，不能復原。存在照片裡的不受影響。"
        }
        if library.place?.isCloud == true {
            return "iCloud Drive 裡的這一份會刪掉，不能復原。存在照片裡的不受影響。"
        }
        return "素材頁的這一份會刪掉，不能復原。存在照片裡的不受影響。"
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

/// 一格：直式縮圖，左上規格、右上「編輯中」、左下愛心（可點）、右下時長。長按：分享、收藏、刪除。
private struct MaterialsTileView: View {
    let tile: MaterialsTile
    let spec: String?
    let isFavorite: Bool
    let shareURL: URL?
    let shareTitle: String
    let loadThumbnail: () async -> UIImage?
    let onOpen: () -> Void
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
                .overlay(alignment: .top) { topBadges }
                .overlay(alignment: .bottomTrailing) { durationBadge }
                .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spokenLabel)
        .overlay(alignment: .bottomLeading) { heartButton }
        .contextMenu {
            if let shareURL {
                ShareLink(item: shareURL) {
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

    /// 左上規格、右上「編輯中」排在同一排：格子窄時規格字先縮小、再不夠才截斷，不會被「編輯中」蓋住。
    private var topBadges: some View {
        HStack(alignment: .top, spacing: 4) {
            specBadge
            Spacer(minLength: 0)
            editingBadge
        }
        .padding(5)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var specBadge: some View {
        if let spec {
            Text(spec)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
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
                .layoutPriority(1)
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
        var parts: [String] = [tile.isEditing ? "編輯中的字幕專案" : "成品"]
        if let duration = tile.duration {
            parts.append("長度 " + MaterialsShelf.durationText(duration))
        }
        if isRemote { parts.append("還在從 iCloud 下載") }
        if isFavorite { parts.append("已收藏") }
        return parts.joined(separator: "，")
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
