import SwiftUI

@main
struct BroccoliCamApp: App {
    @StateObject private var settings: SettingsStore
    @StateObject private var library: ScriptLibrary
    @StateObject private var templates = TemplateLibrary()
    @StateObject private var camera = CameraService()

    /// ScriptLibrary 要跟畫面用同一個 SettingsStore，而且讀檔時就會寫回 script，
    /// 所以兩個都在這裡先建好，不等到畫面更新時才建。
    init() {
        // 以前有沒有用過，要在下面兩個寫進任何東西之前先看好（更新提示判斷是不是舊使用者）。
        _ = UpdateNoticeSetup.usedBefore
        #if targetEnvironment(simulator)
        // 成就的示範資料要趕在 AchievementStore.shared 建好之前寫。
        DemoProject.seedAchievements()
        #endif
        let settings = SettingsStore()
        let library = ScriptLibrary(settings: settings)
        _settings = StateObject(wrappedValue: settings)
        _library = StateObject(wrappedValue: library)
        // 家長同意、退款、別台手機買的，App 一打開就要開始聽，晚了會漏。
        PurchaseStore.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .overlay(alignment: .top) { AchievementToast() }
                .environmentObject(settings)
                .environmentObject(library)
                .environmentObject(templates)
                .environmentObject(camera)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

enum Theme {
    /// 奶油白 #F8EAD2，跟圖示取景框角同一個顏色。主要動作、開著或選中、可以點的字都用它；它上面的字一律用深色。
    static let accent = Color(red: 248 / 255, green: 234 / 255, blue: 210 / 255)
    /// 奶茶色 #BFA373，只給開關開著時的底用。奶油白上放白色圓鈕看不清楚（對比 1.2），所以開關用深一階的同色相（對比 2.4）。
    static let switchOn = Color(red: 191 / 255, green: 163 / 255, blue: 115 / 255)
    static let good = Color(red: 0.45, green: 0.82, blue: 0.60)
    static let record = Color(red: 0.90, green: 0.31, blue: 0.33)
}

/// 系統的開關，開著時的底換成 Theme.switchOn。整張表單一次套用，裡面的開關都跟著變。
struct ThemedSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .tint(Theme.switchOn)
    }
}

/// App 開啟後直接到相機；只有還沒授權時才先說明權限。
struct RootView: View {
    @EnvironmentObject private var camera: CameraService
    @EnvironmentObject private var library: ScriptLibrary
    @EnvironmentObject private var templates: TemplateLibrary
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            #if targetEnvironment(simulator)
            // 測試用：-debugDemoProject cut 直接開示範專案的剪一剪頁（CI 的 UI 測試截圖用）。
            if let mode = DemoProject.mode {
                DemoProjectView(mode: mode)
            } else {
                home
            }
            #else
            home
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                camera.refreshAuthorization()
                // 問一次支援對話有沒有新回覆（還沒送過訊息就不連網）
                Task {
                    await SupportChatSetup.refreshUnread()
                }
                Task {
                    await PurchaseStore.shared.refreshIfNeeded()
                }
            } else {
                // 從背景可能直接被滑掉，一離開前景就把腳本和範本寫進檔案。
                library.flush()
                templates.flush()
            }
        }
        // App 打開時看有沒有新版本（在背景查，馬上回來），再問一次支援對話有沒有新回覆
        .task {
            UpdateNoticeSetup.launch()
            await SupportChatSetup.refreshUnread()
        }
    }

    @ViewBuilder
    private var home: some View {
        switch camera.authorization {
        case .authorized:
            RecordingView()
        case .unknown:
            PermissionView(denied: false)
        case .denied:
            PermissionView(denied: true)
        }
    }
}

struct PermissionView: View {
    @EnvironmentObject private var camera: CameraService
    let denied: Bool

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // 小螢幕開最大的字會超出畫面，要捲得到「繼續」。放得下就照樣置中。
            GeometryReader { geo in
                ScrollView {
                    VStack(spacing: 18) {
                        Image(systemName: "video.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(Theme.accent)
                        Text(denied ? "需要相機與麥克風權限" : "先開啟相機與麥克風")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(.white)
                        Text(denied
                             ? "目前沒有權限，所以無法錄影。請到「設定」打開相機與麥克風。"
                             // 研究 21 改善 6、40-decisions #8 隱私句甲：只寫每支手機都成立的事。
                             : "河馬相機用前鏡頭和麥克風錄下你的口播。錄的影片存在這支手機上。語音辨識可能會把聲音送到 Apple。")
                            .font(.body)
                            .foregroundStyle(.white.opacity(0.75))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                        Button {
                            if denied {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                }
                            } else {
                                camera.requestAccess()
                            }
                        } label: {
                            // 系統的權限框接著會跳出來，這顆只寫「繼續」（研究 21 改善 6）。
                            Text(denied ? "前往設定" : "繼續")
                                .font(.headline)
                                .foregroundStyle(.black)
                                .padding(.horizontal, 28)
                                .padding(.vertical, 14)
                                .background(Theme.accent, in: Capsule())
                        }
                        .padding(.top, 8)
                    }
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }
}
