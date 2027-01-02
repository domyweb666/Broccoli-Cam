import Foundation

/// 設定頁「支援、關於、頁尾」用到的連結。項目照豆鍵（蔬菜家族共用的 VeggieKit），網址要改也兩邊一起改。
enum AppInfo {
    static let name = L("河馬相機")
    /// App Store Connect → App 資訊 → Apple ID
    static let storeID = "6835099283"
    /// 分享給朋友時跟連結一起送出的字
    static let shareMessage = L("我在用河馬相機：看著字唸、錄完自動整理的短影音相機")

    static let storeURL = storePage(id: storeID)
    /// 打開 App Store 的寫評論畫面
    static let reviewURL = URL(string: "https://apps.apple.com/app/id\(storeID)?action=write-review")
    static let helpURL = URL(string: "https://domyweb.org/tools/broccolicam/support/")
    /// 要跟 App Store Connect 填的同一頁
    static let privacyURL = URL(string: "https://domyweb.org/tools/broccolicam/privacy/")

    static func storePage(id: String) -> URL? {
        URL(string: "https://apps.apple.com/app/id\(id)")
    }

    /// 「河馬相機 1.1 (132)」
    static func versionLine(_ device: SupportChatDeviceInfo) -> String {
        "\(name) \(device.appVersion) (\(device.appBuild))"
    }

    /// 長按版本號複製的字，回報問題時貼給多米用
    static func diagnostics(_ device: SupportChatDeviceInfo) -> String {
        [
            "App：\(versionLine(device))",
            "iOS：\(device.osVersion)",
            "機型：\(device.deviceModel)",  // i18n: 回報問題貼給多米看的
            "語言：\(device.locale)"  // i18n: 回報問題貼給多米看的
        ].joined(separator: "\n")
    }
}

/// 頁尾的一顆連結鈕。
struct AppLink: Identifiable {
    enum Icon {
        case symbol(String)
        case asset(String)
    }

    /// 給旁白唸的名稱
    let label: String
    let address: String
    let icon: Icon

    var id: String { address }
    var url: URL? { URL(string: address) }

    static let all: [AppLink] = [
        AppLink(label: L("網站"), address: "https://domyweb.org/", icon: .symbol("globe")),
        AppLink(label: "Facebook", address: "https://www.facebook.com/profile.php?id=61556891560581",
                icon: .asset("Facebook")),
        AppLink(label: "Instagram", address: "https://www.instagram.com/domyweb_fc/", icon: .asset("Instagram"))
    ]
}

/// 多米其他已經上架的 App。不連網抓，新的上架了就在這裡加一行。
struct OtherApp: Identifiable {
    let storeID: String
    let name: String
    let tagline: String

    var id: String { storeID }

    static let all: [OtherApp] = [
        OtherApp(storeID: "6829151838", name: L("茄記"), tagline: L("想到就記")),
        OtherApp(storeID: "6829152938", name: L("豆鍵"), tagline: L("字大鍵緊，少按錯的注音鍵盤")),
        OtherApp(storeID: "6835095023", name: L("蒜日子"), tagline: L("手機上看得清楚的月曆"))
    ]
}
