import SwiftUI
import UIKit

/// 設定頁的一列：圖示、名稱，會跳出 App 的右邊加 ↗。
struct SettingsRowLabel: View {
    let title: String
    let icon: String
    var leavesApp = false

    var body: some View {
        HStack {
            Label {
                Text(title)
                    .foregroundStyle(.white)
            } icon: {
                Image(systemName: icon)
                    .foregroundStyle(Theme.accent)
            }
            Spacer(minLength: 8)
            if leavesApp {
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }
}

/// 常見問題、新功能、評分、分享。接在支援對話那一區下面。
struct SettingsHelpSection: View {
    var body: some View {
        Section {
            if let url = AppInfo.helpURL {
                Link(destination: url) {
                    SettingsRowLabel(title: L("常見問題"), icon: "questionmark.circle", leavesApp: true)
                }
            }
            NavigationLink {
                WhatsNewHistoryView()
            } label: {
                SettingsRowLabel(title: L("新功能"), icon: "gift")
            }
            if let url = AppInfo.reviewURL {
                Link(destination: url) {
                    SettingsRowLabel(title: L("在 App Store 給我們評分"), icon: "star", leavesApp: true)
                }
            }
            if let url = AppInfo.storeURL {
                ShareLink(item: url, message: Text(AppInfo.shareMessage)) {
                    SettingsRowLabel(title: L("分享給朋友"), icon: "square.and.arrow.up")
                }
            }
        }
    }
}

struct SettingsAboutSection: View {
    var body: some View {
        Section {
            NavigationLink {
                OtherAppsView()
            } label: {
                SettingsRowLabel(title: L("多米的其他 App"), icon: "square.grid.2x2")
            }
            if let url = AppInfo.privacyURL {
                Link(destination: url) {
                    SettingsRowLabel(title: L("隱私權政策"), icon: "hand.raised", leavesApp: true)
                }
            }
        } header: {
            Text("關於")
        }
    }
}

/// 設定頁最下面：圖示、版本、網站和社群連結。長按版本號複製版本資訊。
struct SettingsFooter: View {
    @State private var isCopied = false
    private let device = SupportChatDeviceInfo.current()

    var body: some View {
        VStack(spacing: 12) {
            Image("AppLogo")
                .resizable()
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            version
            HStack(spacing: 16) {
                ForEach(AppLink.all) { link in
                    if let url = link.url {
                        Link(destination: url) {
                            icon(link.icon)
                                .foregroundStyle(.secondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(link.label)
                    }
                }
            }
            // 同一列放三顆，不寫這個的話，按一下會三個一起打開。
            .buttonStyle(.borderless)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            isCopied = false
        }
    }

    private var version: some View {
        VStack(spacing: 4) {
            Text(AppInfo.versionLine(device))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(isCopied ? "已複製版本資訊" : "Made by DOMYWEB")
                .font(.footnote)
                .foregroundStyle(isCopied ? Theme.accent : Color.secondary)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .onLongPressGesture { copy() }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "複製版本資訊") { copy() }
    }

    private func copy() {
        UIPasteboard.general.string = AppInfo.diagnostics(device)
        isCopied = true
        UIAccessibility.post(notification: .announcement, argument: L("已複製版本資訊"))
    }

    @ViewBuilder
    private func icon(_ icon: AppLink.Icon) -> some View {
        switch icon {
        case .symbol(let name):
            Image(systemName: name)
                .font(.title2)
        case .asset(let name):
            Image(name)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 26, height: 26)
        }
    }
}

/// 歷次的新功能。文字跟更新完跳出來的那頁是同一份（App/WhatsNew.swift）。
struct WhatsNewHistoryView: View {
    var body: some View {
        List {
            ForEach(Array(WhatsNew.notes.enumerated()), id: \.offset) { _, release in
                Section {
                    ForEach(release.value, id: \.self) { line in
                        Text(line)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } header: {
                    Text(release.key)
                }
            }
        }
        .navigationTitle("新功能")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 多米的其他 App，點了開 App Store。
struct OtherAppsView: View {
    var body: some View {
        List {
            ForEach(OtherApp.all) { app in
                if let url = AppInfo.storePage(id: app.storeID) {
                    Link(destination: url) {
                        row(app)
                    }
                }
            }
        }
        .navigationTitle("多米的其他 App")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ app: OtherApp) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(app.tagline)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text("取得")
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.accent)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
