import XCTest
@testable import BroccoliCam

/// 編輯到一半 App 被關掉：清單要留得住那支影片，重開才能接著編輯。
final class ResumeEditingTests: XCTestCase {
    private func video(_ file: String, inPhotos: Bool? = nil) -> SavedVideo {
        SavedVideo(file: file, isStitched: false, script: "稿子", isLandscape: false, isInPhotos: inPhotos)
    }

    func testEditingFileIsNeverCleanedUp() {
        var manifest = TakeManifest()
        manifest.editing = video("a.mov", inPhotos: true)
        XCTAssertTrue(manifest.files.contains("a.mov"))
        XCTAssertTrue(manifest.withoutHearings.files.contains("a.mov"))
    }

    func testSavedVideoComesBackWhileEditing() {
        var manifest = TakeManifest()
        manifest.editing = video("a.mov", inPhotos: true)
        manifest.settleEditing()
        XCTAssertEqual(manifest.videos.map(\.file), ["a.mov"])
        XCTAssertEqual(manifest.editing?.file, "a.mov")
        XCTAssertNil(manifest.trash)
    }

    func testUnsavedVideoIsNotDuplicated() {
        var manifest = TakeManifest()
        manifest.videos = [video("a.mov")]
        manifest.editing = video("a.mov")
        manifest.settleEditing()
        XCTAssertEqual(manifest.videos.count, 1)
    }

    /// 存過照片、又沒有要接著編的：收進最近丟掉，沒存過的不動。
    func testSavedVideoNotBeingEditedGoesToTrash() {
        var manifest = TakeManifest()
        manifest.videos = [video("a.mov", inPhotos: true), video("b.mov")]
        manifest.settleEditing()
        XCTAssertEqual(manifest.videos.map(\.file), ["b.mov"])
        XCTAssertEqual(manifest.trash?.compactMap { $0.video?.file }, ["a.mov"])
        XCTAssertTrue(manifest.files.contains("a.mov"))
    }

    func testDiscardedVideoDoesNotComeBack() {
        var manifest = TakeManifest()
        manifest.trash = [TrashedItem(video: video("a.mov"))]
        manifest.editing = video("a.mov")
        manifest.settleEditing()
        XCTAssertTrue(manifest.videos.isEmpty)
        XCTAssertNil(manifest.editing)
    }

    func testOldManifestStillReads() throws {
        let json = "{\"recordings\":[],\"videos\":[{\"file\":\"a.mov\",\"isStitched\":false,\"script\":\"\",\"isLandscape\":false}]}"
        let manifest = try JSONDecoder().decode(TakeManifest.self, from: Data(json.utf8))
        XCTAssertNil(manifest.editing)
        XCTAssertNil(manifest.videos[0].isInPhotos)
        XCTAssertNil(manifest.videos[0].sources)
    }
}
