import Foundation

/// iCloud 總開關。要開、要關只改這一處。
///
/// 1.0 不開 iCloud：權限檔還停在 docs/BroccoliCam.entitlements.icloud，App 拿不到 iCloud，
/// 素材頁另存的成品一律放在手機裡（「檔案」App 的「我的 iPhone › 花椰菜相機 › 成品」）。
/// 關著的時候：不去要 iCloud 資料夾，畫面上也不提 iCloud、同步、換手機，免得每個人都看到「用不到 iCloud」像壞掉。
///
/// 接回去的步驟在 docs/1.0上架準備.md：建好 iCloud 容器、把權限檔接回 project.yml，再把這裡改成 true。
enum CloudSync {
    static let isEnabled = false
}
