import XCTest
@testable import TurboAssistant
#if os(iOS)
import UIKit
#endif

final class Host523Tests: XCTestCase {
    func testOnly523BundleIsAdmitted() {
        let info = ["CFBundleIdentifier": "com.rayneo.venus.pub", "CFBundleShortVersionString": "1.0.30", "CFBundleVersion": "523"]
        XCTAssertTrue(Host523Identity.matches(info))
        for key in info.keys {
            var wrong = info
            wrong[key] = "other"
            XCTAssertFalse(Host523Identity.matches(wrong))
        }
    }

    @MainActor func testCaptionDisconnectClearsOnlyItsOwnSession() {
        let route = CaptionRoute()
        var first: [String?] = [], second: [String?] = []
        let old = route.bind { first.append($0) }
        route.emit("23.45 °C")
        let current = route.bind { second.append($0) }
        route.unbind(old)
        route.emit("23.60 °C")
        route.unbind(current); route.close(); route.emit("late")
        XCTAssertEqual(first, ["23.45 °C", nil])
        XCTAssertEqual(second, ["23.60 °C", nil])
    }

    @MainActor func testSupersededTurnCannotDeliverAndFailureReturnsOriginal() async {
        let turn = AnswerTurn()
        let began = expectation(description: "first request started")
        let resumed = expectation(description: "first request resumed after cancellation")
        let fallback = expectation(description: "second turn delivered")
        var continuation: CheckedContinuation<String, Never>?
        var outputs: [String] = []
        turn.start(original: "first", generate: {
            let value = await withCheckedContinuation { continuation = $0; began.fulfill() }
            resumed.fulfill(); return value
        }, deliver: { outputs.append($0) })
        await fulfillment(of: [began], timeout: 3)
        turn.start(original: "原厂回复", generate: { throw AssistantError.timeout }, deliver: {
            outputs.append($0); fallback.fulfill()
        })
        continuation?.resume(returning: "expired reply")
        await fulfillment(of: [fallback, resumed], timeout: 3)
        XCTAssertEqual(outputs, ["原厂回复"])
    }

    #if os(iOS)
    @MainActor func testUIKitBindingDisconnectionAndMenu() {
        let binding = Host523(module: AssistantModule())
        let action = binding.menuAction(from: UIViewController())
        XCTAssertEqual(action.title, "Turbo IO")
        XCTAssertNotNil(binding.bindCaptions { _ in })
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        XCTAssertNil(binding.bindCaptions { _ in })
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertNotNil(binding.bindCaptions { _ in })
        binding.disconnect()
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertNil(binding.bindCaptions { _ in })
        var deliveries = [String]()
        binding.chat(question: "Q", original: "original") { deliveries.append($0) }
        binding.proactiveHint("hint") { deliveries.append($0) }
        XCTAssertEqual(deliveries, ["original", "hint"])
    }
    #endif
}
