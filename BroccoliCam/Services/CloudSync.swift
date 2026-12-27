import Foundation

/// iCloud 總開關。2026-12-20 打開：容器建好了，權限檔 BroccoliCam/BroccoliCam.entitlements 在 project.yml 接給 Release。
///
/// 關掉的時候：不去要 iCloud 資料夾，素材頁另存的成品一律放在手機裡（「檔案」App 的「我的 iPhone › Expertake › 成品」），
/// 畫面上也不提 iCloud、同步、換手機。關掉後，已經在 iCloud 雲碟的成品不會被刪，只是素材頁看不到。
enum CloudSync {
    static let isEnabled = true
}
