import AVKit
import SwiftUI

/// 素材頁：做到一半的字幕專案、另存的成品，都從這裡找。
struct MaterialsView: View {
    /// 校對頁打開／關掉，主畫面要知道（打開時不可以把相機叫起來）。
    var onCaptionEditing: (Bool) -> Void = { _ in }

    @EnvironmentObject private var settings: SettingsStore
    /// nil 是還在讀。
    @State private var items: [MaterialsFolder.Item]?
    @State private var place: MaterialsFolder.Place?
    @State private var playing: MaterialsFolder.Item?

    var body: some View {
        List {
            Section {
                NavigationLink {
                    CaptionListView(onEditing: onCaptionEditing)
                } label: {
                    Label("字幕專案", systemImage: "captions.bubble")
                }
            } header: {
                Text("編輯中")
            } footer: {
                Text("加過字幕、剪過的影片都在這裡，點進去可以接著改。")
            }
            Section {
                Toggle("成品另存一份到 iCloud", isOn: $settings.iCloudMaterials)
                finished
            } header: {
                Text("成品")
            } footer: {
                Text(whereText)
            }
        }
        .navigationTitle("素材")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .refreshable { reload() }
        .sheet(item: $playing) { item in
            MaterialsPlayer(url: item.url)
        }
    }

    @ViewBuilder
    private var finished: some View {
        if let items {
            if items.isEmpty {
                Text("還沒有成品。在完成頁按「匯出到照片」之後，這裡會另存一份。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items) { item in
                    row(item)
                }
            }
        } else {
            ProgressView()
        }
    }

    private func row(_ item: MaterialsFolder.Item) -> some View {
        HStack(spacing: 12) {
            Button {
                if !item.isRemote { playing = item }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: item.isRemote ? "icloud.and.arrow.down" : "play.rectangle.fill")
                        .font(.title3)
                        .foregroundStyle(Theme.accent)
                        .frame(width: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(item.isRemote ? "在 iCloud 上，正在下載" : sizeText(item.size))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !item.isRemote {
                ShareLink(item: item.url) {
                    Image(systemName: "square.and.arrow.up")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("分享")
            }
        }
    }

    private var whereText: String {
        guard settings.iCloudMaterials else { return "關掉了：成品只存進照片。" }
        guard let place else { return "" }
        if place.isCloud {
            return "存在 iCloud Drive 的「花椰菜相機」資料夾，換手機、在電腦上都找得到。"
        }
        return "這支手機現在用不到 iCloud，先存在「檔案」App 的「我的 iPhone › 花椰菜相機 › 成品」。"
    }

    private func sizeText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func reload() {
        MaterialsFolder.list { found, spot in
            items = found
            place = spot
        }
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
