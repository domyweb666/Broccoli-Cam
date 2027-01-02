import AVFoundation
import Speech

/// 校對頁叫到辨識（A）和燒錄（B）的地方都集中在這裡。那邊的介面改了只動這一個檔。
enum CaptionBridge {
    /// 這支手機辨識這種語言要不要把聲音送出去。
    static func sendsAudioOut(language: SpokenLanguage = .current) -> Bool {
        let recognizer = SFSpeechRecognizer(locale: language.locale)
        return !(recognizer?.supportsOnDeviceRecognition ?? false)
    }

    /// 接起來之後的長度和方向。
    struct Timeline {
        let offsets: [Double]
        let durations: [Double]
        let isLandscape: Bool?

        var total: Double {
            zip(offsets, durations).map { $0 + $1 }.max() ?? 0
        }
    }

    static func stitchClips(_ project: CaptionProject) -> [VideoStitcher.Clip] {
        stitchClips(project.clips, in: project)
    }

    /// 真正的原片：補錄過的用補錄前的片段。補錄好的是後製成品，不能從「存原片」帶出去。
    static func originalClips(_ project: CaptionProject) -> [VideoStitcher.Clip] {
        stitchClips(project.matchClips, in: project)
    }

    private static func stitchClips(_ clips: [CaptionClip], in project: CaptionProject) -> [VideoStitcher.Clip] {
        clips.map { clip in
            VideoStitcher.Clip(url: CaptionStore.shared.url(clip.file, in: project.id),
                               start: clip.start, end: clip.end)
        }
    }

    static func timeline(_ project: CaptionProject) async throws -> Timeline {
        let result = try await VideoStitcher.composition(stitchClips(project))
        let natural: CGSize = result.composition.naturalSize
        let turned: CGRect = CGRect(origin: .zero, size: natural).applying(result.transform)
        let width = abs(turned.width)
        let height = abs(turned.height)
        let known = width > 1 && height > 1
        return Timeline(offsets: result.offsets, durations: result.durations,
                        isLandscape: known ? width > height : nil)
    }

    /// 對字幕。progress 可能在任何執行緒。fresh：聽過的也重新辨識一次。
    /// hearings 是各段聽到的字，沒辨識的是 nil。
    static func build(_ project: CaptionProject, timeline: Timeline, maxChars: Int, fresh: Bool,
                      log: @escaping (String) -> Void,
                      progress: @escaping (Double) -> Void)
    async throws -> (lines: [CaptionLine], recognition: CaptionRecognition, hearings: [TakeHearing?]) {
        // 一進來就決定講哪種語言，等辨識的時候改了設定也不會換到一半。
        let language: SpokenLanguage = project.languageToHear()
        let count = min(project.clips.count, timeline.offsets.count, timeline.durations.count)
        let result = try await CaptionBuilder.build(
            clips: (0..<count).map { index in
                (url: CaptionStore.shared.url(project.clips[index].file, in: project.id),
                 clip: project.clips[index],
                 offset: timeline.offsets[index],
                 duration: timeline.durations[index])
            },
            maxChars: maxChars,
            fresh: fresh,
            language: language,
            log: log,
            progress: progress
        )
        return (lines: result.lines, recognition: result.recognition, hearings: result.hearings)
    }

    /// 整支都沒聽到（沒網路、不能辨識）。只有部分失敗不算。
    static func heardNothing(_ lines: [CaptionLine], _ recognition: CaptionRecognition) -> Bool {
        recognition.engine == CaptionBuilder.noEngine || lines.allSatisfy { $0.status == .unrecognized }
    }

    static func makeVideo(_ project: CaptionProject) -> CaptionVideo {
        CaptionVideo(
            clips: project.clips.map { clip in
                (CaptionStore.shared.url(clip.file, in: project.id), clip.start, clip.end)
            },
            isLandscape: project.isLandscape
        )
    }

    /// 套了剪法的那一支，「看成品」和匯出用。時間軸是剪完的；字幕照樣給專案裡的（原時間），它自己會換。
    /// 原時間和成品時間的換算在 prepare 之後從 video.timeline 拿。專案沒有啟用的剪法時，和 makeVideo 做出來的一樣。
    static func makeEditedVideo(_ project: CaptionProject) -> CaptionVideo {
        CaptionVideo(
            clips: project.clips.map { clip in
                (CaptionStore.shared.url(clip.file, in: project.id), clip.start, clip.end)
            },
            isLandscape: project.isLandscape,
            cuts: project.cuts
        )
    }

    /// 成品：剪好的那支，加上推近、配圖、標題。預覽成品和匯出用。
    static func makeFinishedVideo(_ project: CaptionProject) -> CaptionVideo {
        let video = makeEditedVideo(project)
        video.setLook(lookSource(project))
        return video
    }

    static func lookSource(_ project: CaptionProject) -> LookSource {
        LookSource(project: project, folder: CaptionStore.shared.folder(project.id))
    }

    /// 字幕檔的內容。時間是剪好的影片的時間，配匯出的成品對得上。
    static func srt(_ project: CaptionProject) -> String {
        SubtitleLines.srt(ExportPlan.subtitleLines(project))
    }

    /// 除錯資訊要帶的辨識檢測。log 可能在任何執行緒。
    static func probe(log: @escaping (String) -> Void) {
        CaptionProbe.report(log: log)
    }
}
