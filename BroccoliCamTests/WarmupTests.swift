import XCTest
@testable import BroccoliCam

/// 錄前暖身（Warmup）的步驟和秒數：總長、每步都有字、繞口令清單。
final class WarmupTests: XCTestCase {
    func testTotalLengthIsAboutHalfAMinute() {
        for twister in Warmup.twisters {
            let total = Warmup.steps(twister: twister).reduce(0) { $0 + $1.seconds }
            XCTAssertGreaterThanOrEqual(total, 25, "暖身太短：\(total) 秒")
            XCTAssertLessThanOrEqual(total, 40, "暖身太長：\(total) 秒")
        }
        XCTAssertEqual(Warmup.totalSeconds, 33, accuracy: 0.001)
    }

    func testStepsInOrderWithText() {
        let steps = Warmup.steps()
        XCTAssertEqual(steps.map(\.kind), [.breathe, .vowels, .twister, .smile])
        for step in steps {
            XCTAssertFalse(step.title.trimmingCharacters(in: .whitespaces).isEmpty, "\(step.kind) 沒有標題")
            XCTAssertFalse(step.beats.isEmpty, "\(step.kind) 沒有任何一拍")
            for beat in step.beats {
                XCTAssertFalse(beat.text.trimmingCharacters(in: .whitespaces).isEmpty, "\(step.kind) 有一拍沒有字")
                XCTAssertGreaterThan(beat.seconds, 0, "\(step.kind) 有一拍是 0 秒")
            }
        }
    }

    func testBreathingIsTwoSlowBreaths() {
        let beats = Warmup.steps()[0].beats
        XCTAssertEqual(beats.map(\.text), ["吸氣", "吐氣", "吸氣", "吐氣"])
        XCTAssertEqual(beats.map(\.grows), [true, false, true, false])
        XCTAssertEqual(beats.map(\.seconds), [3, 4, 3, 4])
    }

    func testVowelsInOrder() {
        let beats = Warmup.steps()[1].beats
        XCTAssertEqual(beats.map(\.text), ["啊", "咿", "嗚"])
        XCTAssertTrue(beats.allSatisfy { $0.seconds == 2 && $0.grows == nil })
    }

    func testOnlyTwisterCanAdvanceEarly() {
        let steps = Warmup.steps(twister: Warmup.twisters[1])
        XCTAssertEqual(steps.filter(\.canAdvance).map(\.kind), [.twister])
        XCTAssertEqual(steps[2].beats.map(\.text), [Warmup.twisters[1]])
        XCTAssertEqual(steps[2].seconds, 10)
    }

    func testTwisterListIsShortAndUnique() {
        let list = Warmup.twisters
        XCTAssertGreaterThanOrEqual(list.count, 5)
        XCTAssertLessThanOrEqual(list.count, 8)
        XCTAssertEqual(Set(list).count, list.count, "繞口令有重複")
        for twister in list {
            XCTAssertFalse(twister.trimmingCharacters(in: .whitespaces).isEmpty)
            // 10 秒唸得完、畫面放得下：不超過 24 個字。
            XCTAssertLessThanOrEqual(twister.count, 24, "繞口令太長：\(twister)")
        }
    }

    func testRandomPickComesFromList() {
        for _ in 0..<20 {
            let picked = Warmup.steps()[2].beats[0].text
            XCTAssertTrue(Warmup.twisters.contains(picked))
        }
    }
}
