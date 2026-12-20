import AVFoundation
import UIKit

/// 停錄成功震一下。
///
/// 主畫面開著相機時音訊 session 是 playAndRecord，系統預設會把震動關掉，震之前要先打開允許。
/// 打開著的話，別的系統震動（通知、鍵盤）會被麥克風收進去，所以震完就關、每次開錄之前再關一次。
/// 打不開就不震，錄影不受影響。
@MainActor
enum StopHaptics {
    /// 放著不丟，震到一半才不會被收走。
    private static let generator = UINotificationFeedbackGenerator()

    /// 檔案存好、錄影停了之後才可以叫。
    static func success(log: @escaping (String) -> Void) {
        do {
            try AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
        } catch {
            log("停錄的震動打不開：\(error.localizedDescription)")
            return
        }
        generator.notificationOccurred(.success)
        Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            silence(log: log)
        }
    }

    /// 錄影中不准震。已經關著就不動。任何執行緒都能叫。
    nonisolated static func silence(log: (String) -> Void) {
        let session = AVAudioSession.sharedInstance()
        guard session.allowHapticsAndSystemSoundsDuringRecording else { return }
        do {
            try session.setAllowHapticsAndSystemSoundsDuringRecording(false)
        } catch {
            log("錄影前關不掉震動：\(error.localizedDescription)")
        }
    }
}
