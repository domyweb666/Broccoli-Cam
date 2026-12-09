import Foundation

/// 聲音設定，掛在字幕專案上（project.json 的 sound）。原片的聲音永遠不動，這裡記的是匯出時要怎麼做。
///
/// 第十四輪第 4 片只有開關有作用：開著時匯出的聲音一律解開重壓（走第 5 片會接上的那條路），內容還是原音。
/// 降噪、量響度、限幅的處理本體是第 5 片（`ExportSoundStage`，見 `Services/ExportSound.swift`），
/// 細調的兩個值（F3 的「降噪」「音量」滑桿）先把位置留好。
struct SoundSettings: Codable, Equatable {
    /// 聲音優化開著（F3 的「聲音優化」開關、完成頁「聲音」那列的「已優化」）。
    var isOn = false
    /// 降噪開著。降噪要能單獨關；跑不動時第 5 片會當成沒開，只做音量。
    var denoise = true
    /// 降噪強度 0–1（F3 細調「降噪」滑桿，弱到強）。預設 0.5，原型的滑桿在一半。
    var denoiseStrength = SoundSettings.defaultStrength
    /// 音量微調（dB，F3 細調「音量」滑桿，小到大）。nil 是「目前：自動」，照目標響度拉齊。
    var loudnessOffset: Double?

    static let defaultStrength = 0.5

    /// 細調動過沒有（F3 的「歸零」用）。
    var isTuned: Bool { denoiseStrength != Self.defaultStrength || loudnessOffset != nil }

    // 存檔的欄位。加新欄位要一起加在這裡和下面的 init(from:)。
    private enum CodingKeys: String, CodingKey {
        case isOn, denoise, denoiseStrength, loudnessOffset
    }
}

extension SoundSettings {
    /// 每一欄都可以缺；缺的、讀不懂的那一欄用預設值，不連累整個專案。強度夾在 0–1。
    /// 寫檔用系統合成的。放在 extension 裡，逐欄位的 init 才留得住。
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        let strength: Double = (try? box.decodeIfPresent(Double.self, forKey: .denoiseStrength)) ?? Self.defaultStrength
        let offset: Double? = try? box.decodeIfPresent(Double.self, forKey: .loudnessOffset)
        self.init(
            isOn: (try? box.decodeIfPresent(Bool.self, forKey: .isOn)) ?? false,
            denoise: (try? box.decodeIfPresent(Bool.self, forKey: .denoise)) ?? true,
            denoiseStrength: strength.isFinite ? min(1, max(0, strength)) : Self.defaultStrength,
            loudnessOffset: (offset?.isFinite ?? false) ? offset : nil
        )
    }
}
