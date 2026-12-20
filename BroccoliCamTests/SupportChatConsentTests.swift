import XCTest
@testable import BroccoliCam

/// 支援對話送出前的同意：什麼時候要問、按先不要不算、說明改版再問；沒同意時不產生裝置代碼、不連網。
/// 網路一律攔下來，裝置代碼用假的，不碰 Keychain。
final class SupportChatConsentTests: XCTestCase {
    private let suite = "SupportChatConsentTests"
    private let slug = "consent-test"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        UserDefaults.standard.removeObject(forKey: SupportChatConsent.storageKey(appSlug: slug))
        BlockedNetwork.requests = 0
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    /// 攔下所有請求：記次數，一律回沒網路。
    private final class BlockedNetwork: URLProtocol {
        static var requests = 0

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            Self.requests += 1
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }

        override func stopLoading() {}
    }

    /// 假的裝置代碼：記被要了幾次。
    private final class FakeToken: @unchecked Sendable {
        var calls = 0

        func obtain() -> String {
            calls += 1
            return "test-token"
        }
    }

    private func consent(version: Int = 1) -> SupportChatConsent {
        SupportChatConsent(appSlug: slug, version: version, defaults: defaults)
    }

    private func client(token: FakeToken) throws -> SupportChatClient {
        let url = try XCTUnwrap(URL(string: "https://support-test.invalid"))
        let setup = URLSessionConfiguration.ephemeral
        setup.protocolClasses = [BlockedNetwork.self]
        return SupportChatClient(
            config: SupportChatConfig(appSlug: slug, baseURL: url, appName: "測試"),
            session: URLSession(configuration: setup),
            obtainToken: { _ in token.obtain() }
        )
    }

    /// 送一則，回傳碰到的錯誤。
    private func sendError(_ client: SupportChatClient) async -> SupportChatError? {
        let draft = SupportChatDraft(clientID: "c1", text: "字幕跑掉了", jpeg: nil)
        do {
            _ = try await client.send(draft, conversationID: nil)
            return nil
        } catch {
            return SupportChatError.wrap(error)
        }
    }

    // MARK: 要不要問

    func testAsksBeforeFirstSend() {
        var gate = SupportChatSendGate(consent: consent())
        XCTAssertFalse(gate.pass(.draft), "還沒同意就放行")
        XCTAssertEqual(gate.asking, .draft, "沒有打開說明頁")
        XCTAssertFalse(consent().isGiven, "只是打開說明頁，不能算同意")
    }

    func testAgreeContinuesOnceAndStopsAsking() {
        var gate = SupportChatSendGate(consent: consent())
        _ = gate.pass(.draft)
        XCTAssertEqual(gate.agree(), .draft, "同意後沒有接著送剛才那則")
        XCTAssertNil(gate.asking, "同意後說明頁沒收掉")
        XCTAssertNil(gate.agree(), "連按兩下會送兩次")
        XCTAssertTrue(gate.pass(.draft), "同意過又問")

        var nextTime = SupportChatSendGate(consent: consent())
        XCTAssertTrue(nextTime.pass(.draft), "下次打開又問")
        XCTAssertNil(nextTime.asking)
    }

    func testDeclineIsNotConsent() {
        var gate = SupportChatSendGate(consent: consent())
        _ = gate.pass(.draft)
        gate.decline()
        XCTAssertNil(gate.asking)
        XCTAssertFalse(consent().isGiven, "按先不要被當成同意")
        XCTAssertFalse(gate.pass(.draft), "按先不要之後沒有再問")
    }

    /// 往下滑關掉時，畫面把 asking 設回 nil。
    func testSwipeDownIsNotConsent() {
        var gate = SupportChatSendGate(consent: consent())
        _ = gate.pass(.draft)
        gate.asking = nil
        XCTAssertNil(gate.agree(), "說明頁關掉了還送得出去")
        XCTAssertFalse(consent().isGiven)
    }

    func testNewVersionAsksAgain() {
        consent(version: 1).give()
        XCTAssertTrue(consent(version: 1).isGiven)
        XCTAssertFalse(consent(version: 2).isGiven, "說明改版了沒有再問")

        var gate = SupportChatSendGate(consent: consent(version: 2))
        XCTAssertFalse(gate.pass(.retry(clientID: "c1")), "說明改版後，重送沒有先問")
        XCTAssertEqual(gate.agree(), .retry(clientID: "c1"), "同意後沒有接著重送那則")
        XCTAssertTrue(consent(version: 2).isGiven)
    }

    func testEachAppAsksSeparately() {
        consent().give()
        let other = SupportChatConsent(appSlug: "other-app", defaults: defaults)
        XCTAssertFalse(other.isGiven)
    }

    // MARK: 沒同意就不送

    func testClientRefusesWithoutConsent() async throws {
        let token = FakeToken()
        let failure = await sendError(try client(token: token))
        XCTAssertEqual(failure, .needsConsent)
        XCTAssertEqual(token.calls, 0, "沒同意就產生裝置代碼")
        XCTAssertEqual(BlockedNetwork.requests, 0, "沒同意就連網")
    }

    func testClientSendsAfterConsent() async throws {
        let token = FakeToken()
        var agreed = try client(token: token)
        agreed.hasConsent = { _ in true }
        let failure = await sendError(agreed)
        XCTAssertEqual(failure, .offline)
        XCTAssertEqual(token.calls, 1)
        XCTAssertEqual(BlockedNetwork.requests, 1, "同意了卻沒有送")
    }
}
