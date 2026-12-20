import SwiftUI

/// 掛在首頁。canShow 是 true 而且有東西等著才顯示；變 false 馬上收掉，沒看完的留著，之後再顯示
struct UpdateNoticeHost: ViewModifier {
    @ObservedObject var center: UpdateNoticeCenter
    let style: UpdateNoticeStyle
    let canShow: Bool
    /// 新功能頁蓋滿首頁時給 true、收掉給 false。首頁拿來停掉音量鍵、藍牙鍵這些看不到的操作；上方的小卡不算
    var onCover: (Bool) -> Void = { _ in }

    private var item: UpdateNoticeItem? {
        canShow ? center.waiting : nil
    }

    private var isCovering: Bool {
        if case .whatsNew = item {
            return true
        }
        return false
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                UpdateNoticeLayer(item: item,
                                  appName: center.logic.config.appName,
                                  style: style,
                                  isAnimated: canShow,
                                  onFinish: { center.finish($0) })
            }
            .onChange(of: isCovering, initial: true) { _, covering in
                onCover(covering)
            }
    }
}

/// 掛在設定頁的最外層。測試開關叫出來的在這裡顯示；設定頁打開時才問是不是測試版
struct UpdateNoticeTestHost: ViewModifier {
    @ObservedObject var center: UpdateNoticeCenter
    let style: UpdateNoticeStyle

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                UpdateNoticeLayer(item: center.simulated,
                                  appName: center.logic.config.appName,
                                  style: style,
                                  isAnimated: true,
                                  onFinish: { _ in center.endSimulation() })
            }
            .task {
                await center.checkBuild()
            }
            .onDisappear {
                center.endSimulation()
            }
    }
}

/// 照 item 放卡片或整頁；沒有就什麼都不放，也不擋底下的點擊
private struct UpdateNoticeLayer: View {
    let item: UpdateNoticeItem?
    let appName: String
    let style: UpdateNoticeStyle
    let isAnimated: Bool
    let onFinish: (UpdateNoticeItem) -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: Animation? {
        isAnimated && !reduceMotion ? UpdateNoticeMetric.motion : nil
    }

    var body: some View {
        ZStack(alignment: .top) {
            if let item {
                notice(item)
            }
        }
        .animation(motion, value: item)
    }

    @ViewBuilder
    private func notice(_ item: UpdateNoticeItem) -> some View {
        switch item {
        case .whatsNew(let notes):
            UpdateNoticePage(notes: notes, appName: appName, style: style, onClose: { onFinish(item) })
                .transition(.opacity)
        case .update(let release):
            UpdateNoticeCard(release: release, appName: appName, style: style,
                             onOpen: { open(release, item) },
                             onClose: { onFinish(item) })
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func open(_ release: UpdateNoticeRelease, _ item: UpdateNoticeItem) {
        openURL(release.url)
        onFinish(item)
    }
}

/// 設定頁那一列：鈴鐺、「產品更新」、開關
struct UpdateNoticeToggleRow: View {
    @ObservedObject var center: UpdateNoticeCenter

    var body: some View {
        Toggle(isOn: $center.isEnabled) {
            Label(UpdateNoticeText.toggle, systemImage: "bell.badge.fill")
        }
    }
}

/// 測試開關那一區，放在設定頁 Form 的最下面。正式版什麼都不放
struct UpdateNoticeTestSection: View {
    @ObservedObject var center: UpdateNoticeCenter
    @State private var isCleared = false

    var body: some View {
        if center.showsTests {
            Section {
                Button(UpdateNoticeText.testUpdate) {
                    center.simulateUpdate()
                }
                Button(UpdateNoticeText.testWhatsNew) {
                    center.simulateWhatsNew()
                }
                clearButton
            } header: {
                Text(UpdateNoticeText.testTitle)
            } footer: {
                Text(UpdateNoticeText.testFooter)
            }
        }
    }

    private var clearButton: some View {
        Button {
            center.clearRecords()
            isCleared = true
        } label: {
            HStack {
                Text(UpdateNoticeText.testClear)
                Spacer()
                if isCleared {
                    Text(UpdateNoticeText.testCleared)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
