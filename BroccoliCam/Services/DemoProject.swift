#if targetEnvironment(simulator)
import AVFoundation
import CoreImage
import SwiftUI
import UIKit

/// 測試用（只在模擬器版）：啟動參數 `-debugDemoProject cut` 會在 App 資料夾裡現做一支 1:44 的示範影片
/// 和一份字幕專案（句子照 31 規格 F2 的範例、有稿子），開 App 直接進剪一剪頁。給 CI 的 UI 測試截圖用。
///
/// 影片：直式 720×1280、30 格。畫面是 App 裡聆聽者 2（b）的短片一支接一支（商店截圖、README 要看得到人，不能是灰塊；
/// 主畫面預設的聆聽者是 1，截「有人聽」時兩個人不會撞在一起），短片讀不到才退回上下兩塊灰色。
/// 聲音：每句講話的時間是 220 Hz 加泛音（約 -26 dBFS），全程有 -55 dBFS 的底噪。
/// 時間設計成一鍵剪剛好剪 6 處共 18 秒（開頭空白 1.8、重講 3.0、停頓 2.4、4.2、4.5、結尾空白 2.1），1:44 → 1:26。
/// 每次開都重建一份新的專案，舊的示範專案刪掉，測試每次都從「還沒剪」開始。影片本身只做一次，存在 Caches 重複用。
enum DemoProject {
    /// 啟動參數寫的情境：cut、finish、look、lookFinish，截圖用的 home、materials、achievements（後面可以接 Empty、Last、Full、Banner）、settings、patch、patches、misses、resume、updateNotice、support、paywall、pass、marks。
    static var mode: String? {
        guard let value = UserDefaults.standard.string(forKey: "debugDemoProject"), !value.isEmpty else { return nil }
        return value
    }

    /// 成就頁和設定頁的示範紀錄，每次打開都寫成一樣的，不會越積越多。App 一啟動、AchievementStore 建好之前呼叫。
    /// achievements、settings、achievementsBanner：錄了 23 段、有錄影的日子 5 天、存了 4 次，拿到 6 個；
    /// achievementsEmpty 什麼都沒做過；achievementsLast 只差補錄；achievementsFull 全部拿到。
    static func seedAchievements() {
        guard let mode, mode == "settings" || mode.hasPrefix("achievements") else { return }
        var counts: [String: Int] = [:]
        var days: [String] = []
        var got: [String: String] = [:]
        var fresh: [String] = []
        switch mode {
        case "achievementsEmpty":
            break
        case "achievementsLast", "achievementsFull":
            counts = ["recording": 132, "cut": 9, "caption": 8, "tidy": 6, "export": 25, "longTake": 3]
            days = (1...30).map { String(format: "2026-11-%02d", $0) } + (1...11).map { String(format: "2026-12-%02d", $0) }
            for achievement in Achievement.all where achievement.id != "firstPatch" {
                got[achievement.id] = "2026-12-01"
            }
            if mode == "achievementsFull" {
                counts["patch"] = 2
                got["firstPatch"] = "2026-12-11"
            }
        default:
            counts = ["recording": 23, "cut": 3, "caption": 2, "tidy": 1, "export": 4]
            days = ["2026-12-13", "2026-12-14", "2026-12-18", "2026-12-22", "2026-12-27"]
            got = ["firstRecording": "2026-12-13", "firstCut": "2026-12-13", "firstCaption": "2026-12-14",
                   "firstExport": "2026-12-14", "tenRecordings": "2026-12-22", "firstTidy": "2026-12-27"]
            fresh = ["firstTidy"]
        }
        let defaults = UserDefaults.standard
        defaults.set(counts, forKey: "achievementCounts")
        defaults.set(days, forKey: "achievementDays")
        defaults.set(got.mapValues { noon($0) }, forKey: "achievementUnlocked")
        defaults.set(fresh, forKey: "achievementFresh")
    }

    /// 「2026-12-13」那天中午（秒，1970 起算）。
    private static func noon(_ key: String) -> Double {
        let parts: [Int] = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return 0 }
        let day = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)
        return (Calendar(identifier: .gregorian).date(from: day) ?? Date()).timeIntervalSince1970
    }

    private static let lastKey = "debugDemoProjectID"
    static let duration: Double = 104
    private static let fps: Int32 = 30
    private static let sampleRate: Double = 44100
    private static let width = 720
    private static let height = 1280
    /// 示範影片裡講話的人：聆聽者短片的哪一位。
    static let creator = "b"

    private struct DemoError: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    /// 一句：字、講話的時間、是不是多講的（重講時講壞的那次）。
    private struct Sentence: Sendable {
        let text: String
        let start: Double
        let end: Double
        var isExtra = false
    }

    /// 前六句照 31 規格 F2 的清單；後面是補滿 1:44 的。時間都是 0.05 秒的整數倍，跟掃音量的小窗對齊。
    private static var sentences: [Sentence] {
        var list: [Sentence] = [
            Sentence(text: "大家好，今天想跟你聊一本書", start: 2.3, end: 4.6),
            Sentence(text: "這本書改變了我看時", start: 5.0, end: 6.6, isExtra: true),
            Sentence(text: "這本書改變了我看時間的方式", start: 8.0, end: 12.0),
            Sentence(text: "我以前總覺得時間不夠用", start: 14.8, end: 18.6),
            Sentence(text: "後來發現是我把時間切得太碎", start: 19.2, end: 23.4),
            Sentence(text: "我們先從一天的開頭講起", start: 24.0, end: 27.6)
        ]
        let more: [String] = [
            "早上起床先不要看手機",
            "先想今天最重要的一件事",
            "把它寫在紙上，放在看得到的地方",
            "接下來的兩個小時只做這件事",
            "中間有人找你，先記下來",
            "等這段時間結束再回覆",
            "一開始會很不習慣",
            "總覺得漏掉了什麼訊息",
            "但做了一個禮拜之後",
            "我發現事情反而做得比較快",
            "因為注意力沒有一直被打斷",
            "書裡說，時間不是不夠，是被切碎了",
            "今天就先講到這裡",
            "下次再聊這本書的後半段",
            "謝謝你聽到最後"
        ]
        // 每句 3.75 秒，中間空 0.6 秒；第 6、11 句後面各停 4.6、4.9 秒（剪掉 4.2、4.5）。最後一句講到 101.1。
        var cursor: Double = 28.15
        for (index, text) in more.enumerated() {
            let end = cursor + 3.75
            list.append(Sentence(text: text, start: rounded(cursor), end: rounded(end)))
            if index == 5 {
                cursor = end + 4.6
            } else if index == 10 {
                cursor = end + 4.9
            } else {
                cursor = end + 0.6
            }
        }
        return list
    }

    private static func rounded(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }

    /// 做影片、建專案，回專案編號。
    static func make() async throws -> UUID {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("demo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        return try await build(in: folder).id
    }

    /// 完成頁的示範（-debugDemoProject finish）：影片留在 App 資料夾當「剛錄完的那一支」，
    /// 字幕專案用同一個檔、同一份稿子建，完成頁找得到它。專案裡有句子（一鍵整理不用再辨識），
    /// 但沒有按過「字幕」（wantsCaptions 是 false），所以完成頁的字幕列是「還沒做」。
    static func makeFinish() async throws -> RecordedVideo {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent("demo-finish", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let made = try await build(in: folder)
        return RecordedVideo(url: made.movie, script: made.script, isLandscape: false,
                             firstSound: sentences.first?.start, lastSound: sentences.last?.end)
    }

    /// 「接著編輯」的示範（-debugDemoProject resume）：一支已經存過照片、剪掉一段、完成頁還開著 App 就被關掉的影片。
    /// 清單寫好之後開主畫面，素材縮圖有數字，素材頁最上面那條按「接著編輯」回到完成頁、剪掉的那段還在。
    static func makeInterrupted() async throws {
        let made = try await makeFinish()
        guard var project = await FinishModel.existingProject(for: made) else {
            throw DemoError(reason: "找不到示範專案")
        }
        // 新建的專案長度是 0，App 裡都是先量好長度才剪；沒有長度，剪法會全部算成空的。
        project.duration = duration
        project.cuts = [CaptionCut(start: 5, end: 8, reason: .manual)]
        let edited = project
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            CaptionStore.shared.save(edited, backup: true) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
        let store = TakeStore.shared
        let file = made.url.lastPathComponent
        let target = store.url(file)
        let files = FileManager.default
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
        try files.copyItem(at: made.url, to: target)
        var manifest = TakeManifest()
        manifest.editing = SavedVideo(file: file, isStitched: false, script: made.script, isLandscape: false,
                                      firstSound: made.firstSound, lastSound: made.lastSound, isInPhotos: true)
        store.save(manifest)
    }

    /// 「畫面」的示範（-debugDemoProject look 直接開「畫面」頁，lookFinish 開完成頁）：剪了三刀（1:44 → 1:37）、
    /// 推近開著、大標題和人名條都有字、要燒字幕；「我們先從一天的開頭講起」配全螢幕的圖，下一句配上方小卡。
    static func makeLook() async throws -> (video: RecordedVideo, id: UUID) {
        let made = try await makeFinish()
        guard var project = await FinishModel.existingProject(for: made) else {
            throw DemoError(reason: "找不到示範專案")
        }
        project.duration = duration
        project.cuts = [CaptionCut(start: 0, end: 1.8, reason: .leadingSilence),
                        CaptionCut(start: 5, end: 8, reason: .retake),
                        CaptionCut(start: 12.4, end: 14.8, reason: .pause)]
        project.wantsCaptions = true
        project.visuals = VisualSettings(pushIn: true,
                                         opener: OpenerCard(isOn: true, text: "時間不夠用？"),
                                         nameTag: NameTag(isOn: true, name: "陳小明", role: "說書人"))
        let folder: URL = CaptionStore.shared.folder(project.id)
        let layouts: [(text: String, layout: LinePicture.Layout)] = [("我們先從一天的開頭講起", .full),
                                                                     ("早上起床先不要看手機", .card)]
        for item in layouts {
            guard let index = project.lines.firstIndex(where: { $0.text == item.text }) else { continue }
            let file: String = try LookPictureFile.save(morningPicture(), in: folder)
            project.lines[index].picture = LinePicture(file: file, layout: item.layout)
        }
        let ready = project
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            CaptionStore.shared.save(ready, backup: true) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
        return (made, project.id)
    }

    /// 示範的配圖：一張日出，現畫的。
    private static func morningPicture() -> Data {
        let size = CGSize(width: 1200, height: 900)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor(red: 0.98, green: 0.80, blue: 0.55, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.95, green: 0.45, blue: 0.25, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 400, y: 330, width: 400, height: 400))
            UIColor(red: 0.20, green: 0.35, blue: 0.38, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 600, width: 1200, height: 300))
        }
    }

    /// 補錄畫面用的長稿（第一版的使用說明，約 340 字）。使用說明後來縮短了，這裡留著長的才測得到字最多的情形。
    private static let longScript = """
    先按下面那顆紅色的鍵，倒數完照著這篇唸出來。

    你一開口，字就跟著你的聲音往下走。你唸多快，字就走多快。中間停下來喝口水，字會停在原地等你。字沒有跟上的話，按一下字下面那顆波形圖案的鍵。

    唸錯了不用重來，同一句再唸一次就好，講壞的那次之後可以剪掉。

    等一下唸完，再按一次紅色的鍵。河馬相機會把你剛剛講的聽過一遍，漏講的句子和講錯的數字都會列給你看，漏掉的可以當場補錄。

    然後按「一鍵整理」，停頓和重講的地方會剪掉，聲音也會順便修好。想上字幕就按「字幕」。都弄好了，按「匯出」。

    之後要錄自己的內容，按左下角的「腳本」，把稿子貼進去。不想照稿唸，「模式」裡可以改成只看提綱，還可以請一位聆聽者在鏡頭旁邊聽你講。做到一半的影片在「素材」，匯出的在照片裡。

    這篇到這裡。現在按紅色的鍵停下來，看看剛剛錄的這一段。
    """

    /// 補錄畫面的示範（-debugDemoProject patch）：整篇長稿都漏講，字最多的情形。
    static var longPatch: PatchTarget {
        PatchTarget(projectID: UUID(), lineIDs: [],
                    sentence: longScript.replacingOccurrences(of: "\n", with: ""),
                    lines: longScript.components(separatedBy: "\n").filter { !$0.isEmpty },
                    prompt: longScript,
                    before: "先按下面那顆紅色的鍵", after: nil,
                    match: .standard(mirrored: false, look: LookParams(), lookEnabled: false, stabilization: .off),
                    reference: nil, referenceFace: nil)
    }

    /// 一次補三處（-debugDemoProject patches，搭配 -debugFakePatch YES 才錄得起來）。-debugPatchCount 8 改成八處。
    static var manyPatches: [PatchTarget] {
        let wanted: Int = UserDefaults.standard.integer(forKey: "debugPatchCount")
        let count: Int = wanted > 0 ? wanted : 3
        let missed = fiveMisses.filter { !$0.heard }
        return (count > missed.count ? fiveMisses : missed).prefix(count).map { item in
            PatchTarget(projectID: UUID(), lineIDs: [], sentence: item.text, before: nil, after: nil,
                        match: .standard(mirrored: false, look: LookParams(), lookEnabled: false, stabilization: .off),
                        reference: nil, referenceFace: nil)
        }
    }

    /// 照著稿子編出聽到的字：heard 是 false 的句子沒講到。每個字 0.2 秒、句子之間停 0.6 秒。
    static func hearing(_ parts: [(text: String, heard: Bool)], language: SpokenLanguage = .current) -> TakeHearing {
        var words: [CaptionWord] = []
        var cursor: Double = 0.5
        for part in parts where part.heard {
            // 英文、韓文一個單字一個詞，其他的一個字一個。
            let spoken: [String] = language.spacesWords
                ? CaptionEngines.pieces(part.text, language: language) : part.text.map { String($0) }
            for word in spoken {
                words.append(CaptionWord(text: word, start: cursor, end: cursor + 0.2))
                cursor += 0.2
            }
            cursor += 0.6
        }
        return TakeHearing(words: words, failed: [], engine: "示範", onDevice: true,
                           fileLength: cursor, from: 0, to: cursor, language: language.id)
    }

    /// 照著稿子做一份錄完檢查。
    static func report(_ parts: [(text: String, heard: Bool)]) -> TakeReport {
        TakeReport(script: parts.map(\.text).joined(separator: "\n"), hearing: hearing(parts), maxChars: 16)
    }

    /// 漏講五處、每處都隔著一句有講到的（-debugDemoProject misses）。
    static let fiveMisses: [(text: String, heard: Bool)] = [
        ("早上起床先不要看手機", false), ("把它寫在紙上放在桌子旁邊", true),
        ("中間有人找你先記下來", false), ("一開始會覺得很不習慣", true),
        ("做了一個禮拜之後變快了", false), ("因為注意力沒有被打斷", true),
        ("書裡的例子我最喜歡這個", false), ("今天就先講到這裡為止", true),
        ("下次再聊後半段的內容", false)
    ]

    static var missesEntry: TakeCheckEntry {
        TakeCheckEntry(title: nil, url: URL(fileURLWithPath: "/demo.mov"),
                       check: TakeCheck(script: "", maxChars: 16, state: .done(report(fiveMisses))))
    }

    /// 完成頁漏講兩句（-debugDemoProject finish 加 -debugFinishMisses YES）：進度條上兩個黃點、右邊的提醒鍵。
    /// 時間放在示範影片兩句中間的空檔。
    static var twoMisses: TakeCheck {
        var made: TakeReport = report([("大家好，今天想跟你聊一本書", true)])
        made.issues = [TakeIssue(kind: .missing, script: "先去喝一杯水，再看今天的行程", heard: nil, time: 32.2),
                       TakeIssue(kind: .missing, script: "晚上也比較早睡得著", heard: nil, time: 71)]
        made.isIncomplete = false
        made.unclear = 0
        made.unclearTimes = []
        return TakeCheck(script: "", maxChars: 16, state: .done(made))
    }

    /// 商店截圖擺在提詞框的稿子（-debugDemoScript）：time 是示範影片講的那篇，outline 是同一篇的提綱。
    static func script(named name: String?) -> (title: String, body: String)? {
        switch name {
        case "time":
            let body = [
                "大家好，今天想跟你聊一本書。這本書改變了我看時間的方式。",
                "我以前總覺得時間不夠用，後來發現是我把時間切得太碎。",
                "我們先從一天的開頭講起。早上起床先不要看手機，先想今天最重要的一件事，把它寫在紙上，放在看得到的地方。",
                "接下來的兩個小時只做這件事。中間有人找你，先記下來，等這段時間結束再回覆。",
                "一開始會很不習慣，總覺得漏掉了什麼訊息。但做了一個禮拜之後，我發現事情反而做得比較快，因為注意力沒有一直被打斷。",
                "書裡說，時間不是不夠，是被切碎了。今天就先講到這裡，下次再聊這本書的後半段。謝謝你聽到最後。"
            ].joined(separator: "\n\n")
            return ("時間不夠用？聊一本書", body)
        case "outline":
            let body = [
                "・早上先想今天最重要的一件事",
                "・接下來兩個小時只做這件事",
                "・有人找你，先記下來",
                "・做一個禮拜，事情反而比較快"
            ].joined(separator: "\n")
            return ("時間不夠用？提綱", body)
        default:
            return nil
        }
    }

    /// 另存一份到素材（跟匯出後另存的是同一個地方）。
    static func keep(_ movie: URL) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            MaterialsFolder.keep(movie, evenIfOff: true) { _ in continuation.resume() }
        }
    }

    /// 素材頁截圖用：從示範影片直通剪幾段另存成品，長度各不同，第二支收藏。加上編輯中那一支和另存的整支一共 6 格。
    static func keepExtras(from movie: URL) async {
        let spans: [(start: Double, end: Double)] = [(6, 54), (20, 92), (31, 66), (40, 101)]
        for span in spans {
            let clip = FileManager.default.temporaryDirectory.appendingPathComponent("demo-\(UUID().uuidString).mov")
            guard let session = AVAssetExportSession(asset: AVURLAsset(url: movie),
                                                     presetName: AVAssetExportPresetPassthrough) else { continue }
            session.outputURL = clip
            session.outputFileType = .mov
            session.timeRange = CMTimeRange(start: CMTime(seconds: span.start, preferredTimescale: 600),
                                            end: CMTime(seconds: span.end, preferredTimescale: 600))
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                session.exportAsynchronously {
                    continuation.resume()
                }
            }
            if session.status == .completed { await keep(clip) }
            try? FileManager.default.removeItem(at: clip)
        }
        // 收藏一支，素材頁看得到愛心。
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            MaterialsFolder.list { items, _ in
                if items.count > 1 {
                    var favorites = MaterialsFavorites.load()
                    favorites.insert("file:" + items[1].name)
                    MaterialsFavorites.save(favorites)
                }
                continuation.resume()
            }
        }
    }

    /// 在 folder 裡做 demo.mov，再用它建字幕專案。上一份示範專案先刪掉。
    private static func build(in folder: URL) async throws -> (id: UUID, movie: URL, script: String) {
        let store = CaptionStore.shared
        // 「以後每支都這樣」按過的不留到下一次，每個示範都從沒設定過開始。
        UserDefaults.standard.removeObject(forKey: LookPreset.key)
        if let old = UserDefaults.standard.string(forKey: lastKey).flatMap(UUID.init(uuidString:)) {
            try? await store.delete(old)
        }
        let movie = folder.appendingPathComponent("demo.mov")
        let list = sentences
        try await copyCachedMovie(to: movie, sentences: list)

        let script = list.filter { !$0.isExtra }.map(\.text).joined(separator: "\n")
        let source = CaptionSource(url: movie, start: nil, end: nil, script: script,
                                   firstSound: list.first?.start, lastSound: list.last?.end)
        var project = try await store.create(sources: [source], isLandscape: false, style: CaptionStyle())
        project.lines = list.map { sentence in
            CaptionLine(text: sentence.text,
                        scriptText: sentence.isExtra ? nil : sentence.text,
                        heardText: sentence.text,
                        start: sentence.start, end: sentence.end,
                        status: sentence.isExtra ? .extra : .matched,
                        isConfirmed: !sentence.isExtra,
                        words: [CaptionWord(text: sentence.text, start: sentence.start, end: sentence.end)])
        }
        if UserDefaults.standard.bool(forKey: "debugCaptionDoubts") { addDoubts(to: &project.lines) }
        if UserDefaults.standard.bool(forKey: "debugCutExtras") { addCutExtras(to: &project.lines) }
        project.recognition = CaptionRecognition(engine: "示範", onDevice: true, failedRanges: [], coverage: 1)
        let saved = project
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            store.save(saved, backup: true) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
        UserDefaults.standard.set(project.id.uuidString, forKey: lastKey)
        return (project.id, movie, script)
    }

    /// 字幕校對的示範（-debugCaptionDoubts YES）：除了重講那句，再多兩句要確認，
    /// 一句對不太上，一句數字跟稿子不一樣（稿子兩個小時、聽到三個小時）。
    private static func addDoubts(to lines: inout [CaptionLine]) {
        for index in lines.indices {
            switch lines[index].text {
            case "後來發現是我把時間切得太碎":
                lines[index].status = .uncertain
                lines[index].isConfirmed = false
            case "接下來的兩個小時只做這件事":
                lines[index].status = .uncertain
                lines[index].isConfirmed = false
                lines[index].heardText = "接下來的三個小時只做這件事"
                lines[index].doubt = .number
                lines[index].doubtScript = "兩個小時"
                lines[index].doubtHeard = "三個小時"
                lines[index].doubtTime = lines[index].start
            default:
                break
            }
        }
    }

    /// 剪一剪的示範（-debugCutExtras YES）：「後來發現…」後面漏講一句，再放 7 處口頭禪（嗯 4、那個 2、然後 1）。
    /// 有口頭禪的句子每個字都要有時間才找得到，照字數平分。影片、剪得掉的地方都不變。
    private static func addCutExtras(to lines: inout [CaptionLine]) {
        let spoken: [String: [String]] = [
            "早上起床先不要看手機": ["嗯", "早上起床先不要看手機"],
            "先想今天最重要的一件事": ["先想", "那個", "今天最重要的一件事"],
            "把它寫在紙上，放在看得到的地方": ["把它寫在紙上，", "嗯", "放在看得到的地方"],
            "中間有人找你，先記下來": ["然後", "中間有人找你，先記下來"],
            "一開始會很不習慣": ["一開始", "嗯", "會很不習慣"],
            "總覺得漏掉了什麼訊息": ["總覺得", "那個", "漏掉了什麼訊息"],
            "但做了一個禮拜之後": ["但做了", "嗯", "一個禮拜之後"]
        ]
        for index in lines.indices {
            guard let parts = spoken[lines[index].text] else { continue }
            let text: String = parts.joined()
            let step: Double = (lines[index].end - lines[index].start) / Double(text.count)
            var cursor: Double = lines[index].start
            lines[index].text = text
            lines[index].heardText = text
            lines[index].words = parts.map { part -> CaptionWord in
                let word = CaptionWord(text: part, start: cursor, end: cursor + step * Double(part.count))
                cursor = word.end
                return word
            }
        }
        lines.append(CaptionLine(text: "重要的事先排進去", scriptText: "重要的事先排進去", heardText: nil,
                                 start: 23.5, end: 23.9, status: .missing, isHidden: true))
    }

    // MARK: - 做影片

    /// 示範影片的版本。句子、長度、畫面改了就加一，不然會一直拿到 Caches 裡的舊片。
    private static let movieVersion = 1

    /// 示範影片做一次就存在 Caches，之後每次開 App 複製一份。
    /// 畫面換成聆聽者短片之後（175c3f5），CI 的模擬器重壓一支 1:44 要三分鐘上下，每個測試都重做，
    /// 2026-12-15 那次 UI 測試從 12 分鐘拖到 37 分鐘、剪一剪等 180 秒逾時。同一次測試裡 App 不會重裝，Caches 留得住。
    private static func copyCachedMovie(to url: URL, sentences: [Sentence]) async throws {
        let files = FileManager.default
        let caches = files.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let cached = caches.appendingPathComponent("demo-movie-v\(movieVersion)-\(creator).mov")
        if !files.fileExists(atPath: cached.path) {
            // 先寫到暫存名字，寫完才改名：做到一半被關掉，下次不會拿到半支。
            let partial = caches.appendingPathComponent("demo-movie-\(UUID().uuidString).mov")
            do {
                try await Task.detached(priority: .userInitiated) {
                    try await writeMovie(to: partial, sentences: sentences)
                }.value
                try? files.removeItem(at: cached)
                try files.moveItem(at: partial, to: cached)
            } catch {
                try? files.removeItem(at: partial)
                throw error
            }
        }
        try? files.removeItem(at: url)
        try files.copyItem(at: cached, to: url)
    }

    private static func writeMovie(to url: URL, sentences: [Sentence]) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ])
        video.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: NSNumber(value: width),
            kCVPixelBufferHeightKey as String: NSNumber(value: height)
        ])
        guard writer.canAdd(video) else { throw DemoError(reason: "加不了畫面") }
        writer.add(video)

        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            throw DemoError(reason: "聲音格式建不出來")
        }
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVChannelLayoutKey: AudioFormatKeeper.channelLayoutData(channels: 1),
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        audio.expectsMediaDataInRealTime = false
        guard writer.canAdd(audio) else { throw DemoError(reason: "加不了聲音") }
        writer.add(audio)

        guard writer.startWriting() else { throw writer.error ?? DemoError(reason: "寫不了") }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw DemoError(reason: "沒有影格緩衝區") }
        let people = CreatorFrames(person: creator)

        // 講話的範圍換成樣本編號。
        let spans: [(Int, Int)] = sentences.map { sentence in
            (Int((sentence.start * sampleRate).rounded()), Int((sentence.end * sampleRate).rounded()))
        }
        let frames = Int((duration * Double(fps)).rounded())
        let perFrame = Int(sampleRate) / Int(fps)
        var videoIndex = 0
        var audioIndex = 0
        var idle = 0
        // 兩條軌誰收得下先寫誰（只等其中一條會卡住，見 EditedCompositionTests）。
        while videoIndex < frames || audioIndex < frames {
            if writer.status == .failed { throw writer.error ?? DemoError(reason: "寫檔器失敗") }
            var wrote = false
            if videoIndex < frames, video.isReadyForMoreMediaData {
                if let person = await people?.next(width: width, height: height) {
                    guard adaptor.append(person, withPresentationTime: CMTime(value: CMTimeValue(videoIndex),
                                                                               timescale: fps)) else {
                        throw writer.error ?? DemoError(reason: "畫面寫不進去")
                    }
                } else {
                    try appendFrame(videoIndex, pool: pool, adaptor: adaptor, writer: writer)
                }
                videoIndex += 1
                // 這條寫完就馬上說。不說的話寫檔器會一直等它的下一筆，另一條也不收，兩邊互等。
                if videoIndex == frames { video.markAsFinished() }
                wrote = true
            }
            if audioIndex < frames, audio.isReadyForMoreMediaData {
                try appendAudio(audioIndex, perFrame: perFrame, spans: spans, format: format, to: audio, writer: writer)
                audioIndex += 1
                if audioIndex == frames { audio.markAsFinished() }
                wrote = true
            }
            if wrote {
                idle = 0
            } else {
                idle += 1
                // CI 的模擬器很忙時會停很久（第二次開 App 時 10 秒就放棄過），放寬到 60 秒。
                if idle > 30000 { throw DemoError(reason: "寫檔器一直不收資料（畫面 \(videoIndex)、聲音 \(audioIndex)／\(frames)）") }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: fps))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? DemoError(reason: "沒寫完") }
    }

    /// 上半、下半兩塊灰，隨時間慢慢變亮變暗，看得出影片在動。
    private static func appendFrame(_ index: Int, pool: CVPixelBufferPool,
                                    adaptor: AVAssetWriterInputPixelBufferAdaptor, writer: AVAssetWriter) throws {
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &made)
        guard let frame = made else { throw DemoError(reason: "要不到影格") }
        CVPixelBufferLockBaseAddress(frame, [])
        if let base = CVPixelBufferGetBaseAddress(frame) {
            let row = CVPixelBufferGetBytesPerRow(frame)
            let rows = CVPixelBufferGetHeight(frame)
            let half = rows / 2
            let wave = Int32(abs((index % 120) - 60))
            memset(base, 70 + wave, row * half)
            memset(base + row * half, 150 - wave, row * (rows - half))
        }
        CVPixelBufferUnlockBaseAddress(frame, [])
        guard adaptor.append(frame, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps)) else {
            throw writer.error ?? DemoError(reason: "畫面寫不進去")
        }
    }

    /// 講話：220 Hz 加兩個泛音、慢慢晃一點音高（比單一正弦像人聲一點），約 -26 dBFS，聲音優化會把它拉大。
    private static func voice(_ position: Int) -> Float {
        let t = Double(position) / sampleRate
        let phase: Double = 2 * Double.pi * 220 * t + 0.6 * sin(2 * Double.pi * 5 * t)
        return Float((sin(phase) + 0.5 * sin(2 * phase) + 0.25 * sin(3 * phase)) * 0.045)
    }

    /// 底噪：約 -55 dBFS 的白噪音（固定的亂數，每次一樣），比一鍵剪的有聲門檻 -45 dBFS 小，不影響剪的地方。
    private static func hiss(_ position: Int) -> Float {
        var state = UInt64(truncatingIfNeeded: position) &* 6364136223846793005 &+ 1442695040888963407
        state ^= state >> 33
        state = state &* 0xff51afd7ed558ccd
        state ^= state >> 33
        return Float(Double(state >> 11) / Double(1 << 53) * 2 - 1) * 0.003
    }

    /// 第 index 格畫面那段時間的聲音：講話的範圍是 voice，全程有一點底噪。
    private static func appendAudio(_ index: Int, perFrame: Int, spans: [(Int, Int)], format: AVAudioFormat,
                                    to audio: AVAssetWriterInput, writer: AVAssetWriter) throws {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(perFrame)),
              let samples = buffer.floatChannelData else { throw DemoError(reason: "聲音緩衝區建不出來") }
        buffer.frameLength = AVAudioFrameCount(perFrame)
        let first = index * perFrame
        let last = first + perFrame
        // 這一小段碰得到的句子才逐個樣本比，不然 460 萬個樣本每個都比 21 句太慢。
        let near = spans.filter { $0.0 < last && first < $0.1 }
        for offset in 0..<perFrame {
            let position = first + offset
            let speaking = near.contains { $0.0 <= position && position < $0.1 }
            samples[0][offset] = speaking ? voice(position) + hiss(position) : hiss(position)
        }
        let time = CMTime(value: CMTimeValue(first), timescale: CMTimeScale(sampleRate))
        guard let sample = AudioReformatter.sampleBuffer(from: buffer, description: format.formatDescription, at: time),
              audio.append(sample) else {
            throw writer.error ?? DemoError(reason: "聲音寫不進去")
        }
    }
}

/// 示範影片的畫面：聆聽者短片一支接一支讀出來，讀完從頭再來。待機和反應穿插，看起來像講話時的小動作。
/// 短片沒放進 App 就是 nil，示範影片退回灰色色塊。
private final class CreatorFrames {
    private let urls: [URL]
    private var index = 0
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var pool: CVPixelBufferPool?
    private static let context = CIContext(options: [.cacheIntermediates: false])

    init?(person: String) {
        let names = ["idle_1", "nod_1", "idle_2", "tilt", "idle_3", "brow", "idle_1", "lean", "idle_2", "nod_2", "idle_3"]
        let found = names.compactMap { Bundle.main.url(forResource: "companion_\(person)_\($0)", withExtension: "mp4") }
        guard !found.isEmpty else { return nil }
        urls = found
    }

    /// 下一格，大小是 width×height。整輪都讀不到回 nil。
    func next(width: Int, height: Int) async -> CVPixelBuffer? {
        for _ in 0...urls.count {
            if output == nil { await open() }
            if let sample = output?.copyNextSampleBuffer(), let frame = CMSampleBufferGetImageBuffer(sample) {
                return fitted(frame, width: width, height: height)
            }
            reader?.cancelReading()
            reader = nil
            output = nil
            index = (index + 1) % urls.count
        }
        return nil
    }

    private func open() async {
        let asset = AVURLAsset(url: urls[index])
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let made = try? AVAssetReader(asset: asset) else { return }
        let trackOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: kCVPixelFormatType_32BGRA)
        ])
        trackOutput.alwaysCopiesSampleData = false
        guard made.canAdd(trackOutput) else { return }
        made.add(trackOutput)
        guard made.startReading() else { return }
        reader = made
        output = trackOutput
    }

    /// 大小一樣就直接用；不一樣就等比例填滿、置中裁掉。
    private func fitted(_ frame: CVPixelBuffer, width: Int, height: Int) -> CVPixelBuffer? {
        if CVPixelBufferGetWidth(frame) == width, CVPixelBufferGetHeight(frame) == height { return frame }
        if pool == nil {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: NSNumber(value: width),
                kCVPixelBufferHeightKey as String: NSNumber(value: height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
            ]
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
        }
        var made: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &made) == kCVReturnSuccess,
              let target = made else { return nil }
        let image = CIImage(cvPixelBuffer: frame)
        let scale = max(CGFloat(width) / image.extent.width, CGFloat(height) / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let moveX = (CGFloat(width) - scaled.extent.width) / 2 - scaled.extent.minX
        let moveY = (CGFloat(height) - scaled.extent.height) / 2 - scaled.extent.minY
        let placed = scaled.transformed(by: CGAffineTransform(translationX: moveX, y: moveY))
        Self.context.render(placed, to: target, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                            colorSpace: CGColorSpaceCreateDeviceRGB())
        return target
    }
}

/// 示範專案的入口畫面：做好就直接顯示剪一剪頁。
/// look 直接開「畫面」頁（剪過、有配圖、大標題、人名條），lookFinish 是同一份專案的完成頁。
/// finish 顯示完成頁（剛錄完那支），從那裡一鍵整理、匯出；匯出的截圖另外加 -debugPhotoResult ok／denied，
/// 加 -debugFinishMisses YES 是漏講兩句。
/// 畫面截圖用的另外四種：home 直接開相機主畫面（不等相機權限，模擬器沒有鏡頭、預覽是黑的），
/// materials 先做一支示範專案、另存整支和剪出來的 4 段（收藏一段）再開素材頁，一共 6 格，
/// achievements 開成就頁（拿到 6 個），achievementsEmpty、achievementsLast、achievementsFull 是一個都沒有、差一個、全部拿到，
/// achievementsBanner 打開後再記一次補錄，看上面滑下來那一條。紀錄都在 seedAchievements 寫好。
/// settings 用跟 achievements 一樣的紀錄開設定頁（最上面的成就卡才有郵票可以排）。
/// patch 直接開補錄畫面（整篇漏講的長稿），patches 是一次補三處（-debugPatchCount 改處數），misses 是完成頁那張檢查小卡、漏講五處，resume 是編輯到一半被關掉、重開之後的主畫面。
/// paywall 直接打開付費頁，pass 打開設定裡的「後製全開」內頁；額度和買斷的結果用 -debugPass、-debugPurchase 指定（見 PassDemo）。
/// marks 是「少字、全螢幕」改版的共用零件（LessTextDemoView）。
/// updateNotice 是更新提示在首頁的樣子（UpdateNoticeDemoView），App Store 的回應是假的，不連網。
struct DemoProjectView: View {
    let mode: String
    @State private var projectID: UUID?
    @State private var recorded: RecordedVideo?
    @State private var problem: String?
    @State private var screenReady = false
    /// 放成 State，重畫時才是同一份。
    @State private var longPatch = DemoProject.longPatch
    @State private var misses = DemoProject.missesEntry
    @State private var manyPatches = DemoProject.manyPatches
    /// 補錄畫面交出來的。
    @State private var handed: [PatchTake]?
    @StateObject private var checker = TakeChecker()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if mode == "home" || (mode == "resume" && screenReady) {
                RecordingView()
            } else if mode == "updateNotice" {
                UpdateNoticeDemoView()
            } else if mode == "support" {
                SupportChatDemoView()
            } else if mode == "marks" {
                LessTextDemoView()
            } else if mode == "paywall" {
                PaywallDemoView()
            } else if mode == "pass" {
                NavigationStack { PassView() }
            } else if mode == "patch" {
                PatchRecorderView(targets: [longPatch]) { _ in }
            } else if mode == "patches" {
                if let handed {
                    VStack {
                        Text("收到 \(handed.count) 處")
                        Text("共 \(Set(handed.map(\.url)).count) 支影片")
                    }
                    .foregroundStyle(.white)
                } else {
                    PatchRecorderView(targets: manyPatches) { takes in handed = takes }
                }
            } else if mode == "misses" {
                TakeCheckCard(entries: [misses], sendsAudioOut: false, onOpen: { _, _ in }, onPatch: { _ in },
                              onPatchAll: { _ in })
                    .padding(16)
            } else if screenReady, mode == "materials" {
                NavigationStack { MaterialsView(checker: checker, onCaptionEditing: { _ in }) }
            } else if screenReady, mode.hasPrefix("achievements") {
                // 跟主畫面打開成就頁一樣有「完成」，導覽列才會在。
                NavigationStack {
                    AchievementsView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("完成") {} }
                        }
                }
            } else if screenReady, mode == "settings" {
                // 設定頁自己帶導覽列和「完成」。
                SettingsView()
            } else if let recorded {
                VideoReviewView(video: recorded, checker: checker)
            } else if let projectID {
                if mode == "look" {
                    LookEditorView(projectID: projectID)
                } else {
                    CutEditorView(projectID: projectID)
                }
            } else if let problem {
                Text("示範專案做不出來：\(problem)")
                    .foregroundStyle(.yellow)
                    .padding(24)
            } else {
                ProgressView("正在做示範影片")
                    .tint(.white)
                    .foregroundStyle(.white)
            }
        }
        .task {
            guard mode != "home", !["patch", "patches", "misses", "updateNotice", "support", "paywall", "pass", "marks"].contains(mode), !screenReady, projectID == nil, recorded == nil, problem == nil else { return }
            do {
                if mode == "materials" {
                    let made = try await DemoProject.makeFinish()
                    await DemoProject.keep(made.url)
                    await DemoProject.keepExtras(from: made.url)
                    screenReady = true
                } else if mode == "settings" || mode.hasPrefix("achievements") {
                    // 「我的風格」從預設開始，不留前一個測試記住的。
                    UserDefaults.standard.removeObject(forKey: LookPreset.key)
                    screenReady = true
                    if mode == "achievementsBanner" {
                        try await Task.sleep(nanoseconds: 2_000_000_000)
                        AchievementStore.shared.record(.patch)
                    }
                } else if mode == "resume" {
                    try await DemoProject.makeInterrupted()
                    screenReady = true
                } else if mode == "finish" {
                    let made = try await DemoProject.makeFinish()
                    if UserDefaults.standard.bool(forKey: "debugFinishMisses") {
                        checker.seed(DemoProject.twoMisses, file: made.url.lastPathComponent)
                    }
                    recorded = made
                } else if mode == "look" {
                    projectID = try await DemoProject.makeLook().id
                } else if mode == "lookFinish" {
                    recorded = try await DemoProject.makeLook().video
                } else {
                    projectID = try await DemoProject.make()
                }
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

/// 付費頁的示範：一打開就跳付費頁，關掉之後寫出接著要做哪一件事。
private struct PaywallDemoView: View {
    @State private var isShown = true
    @State private var next = "直接關掉"

    var body: some View {
        VStack(spacing: 20) {
            Text(isShown ? "付費頁開著" : "接著做：\(next)")
                .foregroundStyle(.white)
            Button("打開付費頁") {
                next = "直接關掉"
                isShown = true
            }
        }
        .sheet(isPresented: $isShown) {
            PaywallView(onUnlocked: { next = "匯出" }, onOriginal: { next = "存原片" })
        }
    }
}

/// 支援對話的示範：「回報新問題」的空對話頁，還沒同意過說明。
/// 網址是保留給測試的 .invalid，一定連不到；app 代號也用自己的，就算按了同意也不會送到官網。
private struct SupportChatDemoView: View {
    @State private var config = SupportChatDemoView.makeConfig()

    var body: some View {
        if let config {
            NavigationStack {
                SupportChatView(config: config, style: SupportChatSetup.style)
            }
        }
    }

    /// 每次打開都從沒同意過開始。
    private static func makeConfig() -> SupportChatConfig? {
        let slug = "support-demo"
        UserDefaults.standard.removeObject(forKey: SupportChatConsent.storageKey(appSlug: slug))
        SupportChatDraftBox(appSlug: slug).save("", for: nil)
        return URL(string: "https://support-demo.invalid").map {
            SupportChatConfig(appSlug: slug, baseURL: $0, appName: "河馬相機")
        }
    }
}

/// 更新提示的示範：假裝剛從 1.1 更新到 1.2，App Store 上已經有 1.3.0，所以新功能頁和新版本卡片都在等。
/// 下面那顆按鈕切換首頁能不能跳提示（一打開是不能），測試看它會不會馬上收掉、之後再出現。紀錄存在自己的地方，每次重來。
private struct UpdateNoticeDemoView: View {
    @StateObject private var center = UpdateNoticeDemoView.makeCenter()
    @State private var canShow = false

    var body: some View {
        VStack {
            Spacer()
            Button(canShow ? "假裝開始錄影" : "假裝回到首頁") {
                canShow.toggle()
            }
            .font(.headline)
            .foregroundStyle(.white)
            .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(UpdateNoticeHost(center: center, style: UpdateNoticeSetup.style, canShow: canShow))
        .task {
            center.launch()
        }
    }

    @MainActor
    private static func makeCenter() -> UpdateNoticeCenter {
        let suite = "updateNoticeDemo"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        let records = UpdateNoticeRecords(defaults: defaults, prefix: "demo")
        records.lastOpenedVersion = "1.1"
        let config = UpdateNoticeConfig(
            bundleID: "org.domyweb.broccolicam",
            country: "tw",
            appName: "河馬相機",
            keyPrefix: "demo",
            currentVersion: "1.2",
            whatsNew: ["1.2": [
                "分段錄影可以先看剛錄好的那一段，再決定要不要重錄。",
                "字幕可以直接在影片上拖位置。",
                "錄前檢查會提醒你臉太暗。"
            ]],
            isExistingUser: { true }
        )
        let answer = #"{"resultCount":1,"results":[{"version":"1.3.0","trackId":123}]}"#
        return UpdateNoticeCenter(logic: UpdateNoticeLogic(config: config, records: records,
                                                           load: { _ in Data(answer.utf8) }))
    }
}
#endif
