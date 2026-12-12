import XCTest
@testable import BroccoliCam

/// 剪法掛在字幕專案上之後，存檔讀檔不能弄壞舊資料，也不能弄丟新資料。
final class CaptionCutCodingTests: XCTestCase {
    /// 第十三輪的 App 寫出來的 project.json 長這樣，沒有 cuts 這一欄。
    private let oldProjectJSON = """
    {
      "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF",
      "createdAt": 786000000,
      "updatedAt": 786000100.5,
      "isLandscape": true,
      "duration": 12.5,
      "clips": [
        {"file": "broccoli-1.mov", "start": 0.4, "end": 6.1, "script": "第一段"},
        {"file": "broccoli-2.mov", "script": ""}
      ],
      "lines": [
        {"id": "11111111-2222-3333-4444-555555555555", "text": "你好", "scriptText": "你好",
         "start": 0.5, "end": 1.5, "status": "matched", "isHidden": false, "isConfirmed": true,
         "words": [{"text": "你好", "start": 0.5, "end": 1.5}]}
      ],
      "style": {"look": "yellow", "size": "large", "position": "top"},
      "recognition": {"engine": "裝置端", "onDevice": true, "failedRanges": [], "coverage": 0.9},
      "burnedFile": "burned-20261128-101010-ab12.mov",
      "burnedResolution": "hd1080",
      "isBurnStale": true
    }
    """

    private func decode(_ json: String) throws -> CaptionProject {
        try JSONDecoder().decode(CaptionProject.self, from: Data(json.utf8))
    }

    private func sampleProject() -> CaptionProject {
        var project = CaptionProject(isLandscape: false, duration: 30, clips: [
            CaptionClip(file: "a.mov", start: nil, end: nil, script: "稿子", firstSound: 2.3, lastSound: 27)
        ])
        project.lines = [
            CaptionLine(text: "第一句", start: 3, end: 5, status: .matched),
            CaptionLine(text: "第二句", start: 6, end: 9, status: .extra)
        ]
        project.style = CaptionStyle(look: .box, scale: 1.2, position: .middle,
                                     spot: CaptionStyle.Spot(x: 0.4, y: 0.7), width: 0.9)
        project.burnedFile = "burned-x.mov"
        project.burnedResolution = .uhd4K
        project.isBurnStale = true
        return project
    }

    // MARK: - 舊檔

    func testOldProjectWithoutCutsStillReads() throws {
        let project = try decode(oldProjectJSON)
        XCTAssertTrue(project.cuts.isEmpty)
        XCTAssertEqual(project.id.uuidString, "6F9619FF-8B86-D011-B42D-00C04FC964FF")
        XCTAssertEqual(project.createdAt, Date(timeIntervalSinceReferenceDate: 786000000))
        XCTAssertEqual(project.updatedAt, Date(timeIntervalSinceReferenceDate: 786000100.5))
        XCTAssertTrue(project.isLandscape)
        XCTAssertEqual(project.duration, 12.5)
        XCTAssertEqual(project.clips.map(\.file), ["broccoli-1.mov", "broccoli-2.mov"])
        XCTAssertEqual(project.clips[0].start, 0.4)
        XCTAssertEqual(project.clips[0].end, 6.1)
        XCTAssertNil(project.clips[1].start)
        XCTAssertNil(project.clips[0].firstSound)
        XCTAssertNil(project.clips[0].lastSound)
        XCTAssertEqual(project.lines.count, 1)
        XCTAssertEqual(project.lines[0].text, "你好")
        XCTAssertTrue(project.lines[0].isConfirmed)
        XCTAssertEqual(project.style.look, .yellow)
        XCTAssertEqual(project.style.scale, CaptionStyle.Size.large.scale)
        XCTAssertEqual(project.style.position, .top)
        XCTAssertEqual(project.recognition?.engine, "裝置端")
        XCTAssertEqual(project.burnedFile, "burned-20261128-101010-ab12.mov")
        XCTAssertEqual(project.burnedResolution, .hd1080)
        XCTAssertTrue(project.isBurnStale)
        XCTAssertTrue(project.editTimeline.isIdentity)
    }

    func testOldProjectMissingARequiredFieldStillFails() {
        // 原本就規定要有的欄位少了，照舊整份讀不進來（CaptionStore 會改從備份救），這個行為不能變。
        let broken = oldProjectJSON.replacingOccurrences(of: "\"isBurnStale\": true", with: "\"other\": true")
        XCTAssertThrowsError(try decode(broken))
    }

    // MARK: - 新檔

    func testCutsSurviveSaveAndLoad() throws {
        var project = sampleProject()
        let lineID = project.lines[1].id
        project.cuts = [
            CaptionCut(start: 0, end: 1.8, reason: .leadingSilence),
            CaptionCut(start: 5.2, end: 7.6, reason: .pause, isEnabled: false),
            CaptionCut(start: 6, end: 9, reason: .retake, lineID: lineID),
            CaptionCut(start: 12, end: 14, reason: .manual, lineID: project.lines[0].id),
            CaptionCut(start: 27.8, end: 30, reason: .trailingSilence)
        ]
        let data = try JSONEncoder().encode(project)
        let loaded = try JSONDecoder().decode(CaptionProject.self, from: data)
        // 整個專案一模一樣：既有欄位沒有因為加了 cuts 掉資料，cuts 自己也都在。
        XCTAssertEqual(loaded, project)
        XCTAssertEqual(loaded.cuts.map(\.reason), [.leadingSilence, .pause, .retake, .manual, .trailingSilence])
        XCTAssertEqual(loaded.cuts[2].lineID, lineID)
        XCTAssertFalse(loaded.cuts[1].isEnabled)
        XCTAssertEqual(loaded.clips[0].firstSound, 2.3)
        XCTAssertEqual(loaded.clips[0].lastSound, 27)
    }

    func testProjectWithoutCutsWritesTheSameFieldsAsBefore() throws {
        // 沒剪過的專案存出來，舊欄位一個都沒少。
        let data = try JSONEncoder().encode(sampleProject())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["id", "createdAt", "updatedAt", "isLandscape", "duration", "clips", "lines", "style",
                    "burnedFile", "burnedResolution", "isBurnStale", "cuts"] {
            XCTAssertNotNil(object[key], "少了 \(key)")
        }
        XCTAssertEqual((object["cuts"] as? [Any])?.count, 0)
    }

    func testSavedWithStoreEncoderStrategy() throws {
        // CaptionStore 存檔時把無限大寫成字串，剪法混進一個也要存得進去、讀得回來。
        var project = sampleProject()
        project.cuts = [CaptionCut(start: 1, end: .infinity, reason: .manual)]
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        let loaded = try decoder.decode(CaptionProject.self, from: try encoder.encode(project))
        XCTAssertEqual(loaded.cuts.count, 1)
        XCTAssertEqual(loaded.cuts[0].end, .infinity)
        // 時間不正常的那一條不會生效。
        XCTAssertTrue(loaded.editTimeline.isIdentity)
    }

    // MARK: - 壞掉的剪法

    private func projectJSON(cuts: String) -> String {
        oldProjectJSON.replacingOccurrences(of: "\"isBurnStale\": true", with: "\"isBurnStale\": true, \"cuts\": \(cuts)")
    }

    func testBrokenCutIsSkippedOthersStay() throws {
        let project = try decode(projectJSON(cuts: """
        [
          {"id": "AAAAAAAA-0000-0000-0000-000000000001", "start": 1, "end": 2, "reason": "pause", "isEnabled": true},
          {"start": "不是數字", "end": 2, "reason": "pause"},
          {"reason": "pause"},
          "亂七八糟",
          {"start": 3, "end": 4}
        ]
        """))
        XCTAssertEqual(project.cuts.count, 2)
        XCTAssertEqual(project.cuts[0].id.uuidString, "AAAAAAAA-0000-0000-0000-000000000001")
        XCTAssertEqual(project.cuts[0].reason, .pause)
        // 只有起訖時間的那一條：其他欄位用預設值。
        XCTAssertEqual(project.cuts[1].start, 3)
        XCTAssertEqual(project.cuts[1].end, 4)
        XCTAssertEqual(project.cuts[1].reason, .manual)
        XCTAssertTrue(project.cuts[1].isEnabled)
        XCTAssertNil(project.cuts[1].lineID)
        // 其他欄位照舊。
        XCTAssertEqual(project.lines.count, 1)
        XCTAssertEqual(project.duration, 12.5)
    }

    func testUnknownReasonBecomesManual() throws {
        let project = try decode(projectJSON(cuts: """
        [{"start": 1, "end": 2, "reason": "以後才有的原因", "isEnabled": false}]
        """))
        XCTAssertEqual(project.cuts.count, 1)
        XCTAssertEqual(project.cuts[0].reason, .manual)
        XCTAssertFalse(project.cuts[0].isEnabled)
    }

    func testCutsFieldOfTheWrongShapeIsEmpty() throws {
        XCTAssertTrue(try decode(projectJSON(cuts: "\"壞掉\"")).cuts.isEmpty)
        XCTAssertTrue(try decode(projectJSON(cuts: "null")).cuts.isEmpty)
        XCTAssertTrue(try decode(projectJSON(cuts: "{}")).cuts.isEmpty)
    }

    // MARK: - 救回

    func testRestoreKeepsTheData() {
        var project = sampleProject()
        project.cuts = [
            CaptionCut(start: 0, end: 2, reason: .leadingSilence),
            CaptionCut(start: 10, end: 12, reason: .pause),
            CaptionCut(start: 20, end: 22, reason: .manual, lineID: UUID())
        ]
        XCTAssertEqual(project.editTimeline.outputDuration, 24, accuracy: 1e-9)

        // 救回一條：資料還在，只是不剪。
        XCTAssertTrue(project.setCut(project.cuts[1].id, enabled: false))
        XCTAssertEqual(project.cuts.count, 3)
        XCTAssertEqual(project.activeCuts.map(\.reason), [.leadingSilence, .manual])
        XCTAssertEqual(project.editTimeline.outputDuration, 26, accuracy: 1e-9)

        // 再剪回去。
        XCTAssertTrue(project.setCut(project.cuts[1].id, enabled: true))
        XCTAssertEqual(project.editTimeline.outputDuration, 24, accuracy: 1e-9)

        // 找不到的那條不會亂動。
        XCTAssertFalse(project.setCut(UUID(), enabled: false))
        XCTAssertEqual(project.activeCuts.count, 3)

        // 全部救回：一條都沒刪，成品回到原長。
        let before = project.cuts
        project.restoreAllCuts()
        XCTAssertEqual(project.cuts.count, 3)
        XCTAssertTrue(project.activeCuts.isEmpty)
        XCTAssertEqual(project.cuts.map(\.id), before.map(\.id))
        XCTAssertEqual(project.cuts.map(\.start), before.map(\.start))
        XCTAssertEqual(project.cuts.map(\.lineID), before.map(\.lineID))
        XCTAssertTrue(project.editTimeline.isIdentity)
        XCTAssertEqual(project.editTimeline.outputDuration, 30, accuracy: 1e-9)
    }

    // MARK: - 一鏡到底的開頭、結尾空白

    func testProjectSilenceCuts() {
        let project = sampleProject()
        let cuts = project.silenceCuts
        XCTAssertEqual(cuts.map(\.reason), [.leadingSilence, .trailingSilence])
        XCTAssertEqual(cuts[0].end, 1.8, accuracy: 1e-9)
        XCTAssertEqual(cuts[1].start, 27.8, accuracy: 1e-9)
        XCTAssertEqual(cuts[1].end, 30, accuracy: 1e-9)
    }

    func testProjectSilenceCutsOnlyForOneUntrimmedClip() {
        // 接片時裁過的、好幾段的，不用這組數字。
        var trimmed = sampleProject()
        trimmed.clips[0].start = 1
        XCTAssertTrue(trimmed.silenceCuts.isEmpty)

        var stitched = sampleProject()
        stitched.clips.append(CaptionClip(file: "b.mov", start: nil, end: nil, script: ""))
        XCTAssertTrue(stitched.silenceCuts.isEmpty)

        var unmeasured = sampleProject()
        unmeasured.clips[0].firstSound = nil
        unmeasured.clips[0].lastSound = nil
        XCTAssertTrue(unmeasured.silenceCuts.isEmpty)
    }

    // MARK: - 錄影清單

    func testOldManifestVideoStillReads() throws {
        // 第十三輪的清單，一鏡到底那支沒有 firstSound、lastSound。
        let json = """
        {"recordings": [], "videos": [
          {"file": "broccoli-1.mov", "isStitched": false, "script": "稿子", "isLandscape": false}
        ]}
        """
        let manifest = try JSONDecoder().decode(TakeManifest.self, from: Data(json.utf8))
        XCTAssertEqual(manifest.videos.count, 1)
        XCTAssertNil(manifest.videos[0].firstSound)
        XCTAssertNil(manifest.videos[0].lastSound)
    }

    func testManifestKeepsSoundRange() throws {
        var manifest = TakeManifest()
        manifest.videos = [SavedVideo(file: "broccoli-1.mov", isStitched: false, script: "稿子",
                                      isLandscape: true, firstSound: 1.25, lastSound: 42.5)]
        let loaded = try JSONDecoder().decode(TakeManifest.self, from: try JSONEncoder().encode(manifest))
        XCTAssertEqual(loaded, manifest)
        XCTAssertEqual(loaded.videos[0].firstSound, 1.25)
        XCTAssertEqual(loaded.videos[0].lastSound, 42.5)
        // 不含聽到的字的那一份（開錄前先寫的）也要帶著。
        XCTAssertEqual(loaded.withoutHearings.videos[0].firstSound, 1.25)
    }

    func testRecordedVideoCarriesSoundRangeToTheProject() {
        let url = URL(fileURLWithPath: "/tmp/broccoli-1.mov")
        let video = RecordedVideo(url: url, script: "稿子", firstSound: 1.25, lastSound: 42.5)
        XCTAssertEqual(video.wholeSource.first?.firstSound, 1.25)
        XCTAssertEqual(video.captionSources.first?.lastSound, 42.5)
    }
}
