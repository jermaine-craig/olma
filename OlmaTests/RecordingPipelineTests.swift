import XCTest
import AVFoundation
@testable import Olma

// MARK: - AudioRecorderRecoveryPolicy

final class AudioRecoveryPolicyTests: XCTestCase {
    func testFormatMismatchIsRetryable() {
        let e = NSError(domain: "test", code: -1, userInfo: [NSLocalizedDescriptionKey: "Audio format mismatch"])
        XCTAssertTrue(AudioRecorderRecoveryPolicy.isRetryable(e))
    }

    func testFormatMismatchCaseInsensitive() {
        let e = NSError(domain: "test", code: -1, userInfo: [NSLocalizedDescriptionKey: "FORMAT MISMATCH"])
        XCTAssertTrue(AudioRecorderRecoveryPolicy.isRetryable(e))
    }

    func testConfigChangePendingIsRetryable() {
        let e = NSError(domain: "test", code: -1, userInfo: [NSLocalizedDescriptionKey: "config change pending"])
        XCTAssertTrue(AudioRecorderRecoveryPolicy.isRetryable(e))
    }

    func testOSStatusMinus10868IsRetryable() {
        // -10868 = kAudioUnitErr_FormatNotSupported — surfaces as part of localizedDescription on some paths
        let e = NSError(domain: "test", code: -1, userInfo: [NSLocalizedDescriptionKey: "AudioUnit error -10868"])
        XCTAssertTrue(AudioRecorderRecoveryPolicy.isRetryable(e))
    }

    func testOSStatusMinus10877IsRetryable() {
        let e = NSError(domain: "test", code: -1, userInfo: [NSLocalizedDescriptionKey: "AudioUnit error -10877"])
        XCTAssertTrue(AudioRecorderRecoveryPolicy.isRetryable(e))
    }

    func testFormatNotSupportedOSStatusErrorDomainIsRetryable() {
        let e = NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FormatNotSupported), userInfo: nil)
        XCTAssertTrue(AudioRecorderRecoveryPolicy.isRetryable(e))
    }

    func testInvalidElementOSStatusErrorDomainIsRetryable() {
        let e = NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_InvalidElement), userInfo: nil)
        XCTAssertTrue(AudioRecorderRecoveryPolicy.isRetryable(e))
    }

    func testUnrelatedErrorIsNotRetryable() {
        let e = NSError(domain: "test", code: -1, userInfo: [NSLocalizedDescriptionKey: "disk full"])
        XCTAssertFalse(AudioRecorderRecoveryPolicy.isRetryable(e),
                       "Disk full is permanent; retry would just thrash the device")
    }

    func testFileNotFoundIsNotRetryable() {
        let e = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError, userInfo: nil)
        XCTAssertFalse(AudioRecorderRecoveryPolicy.isRetryable(e))
    }

    func testRetryBackoffIsBoundedShort() {
        // One 50ms retry. Anything longer would block the recording start.
        XCTAssertEqual(AudioRecorderRecoveryPolicy.retryBackoff.count, 1,
                       "Single retry policy; growing this delays record-start")
        XCTAssertEqual(AudioRecorderRecoveryPolicy.retryBackoff.first ?? -1, 0.05, accuracy: 0.0001)
    }
}

// MARK: - ModifierKey enum

final class ModifierKeyEnumTests: XCTestCase {
    func testKeyCodesMatchAppleHIDDefinitions() {
        // Locked against the IOKit/HID layout — renaming or remapping silently
        // unbinds the user's chosen modifier hotkey.
        XCTAssertEqual(ModifierKey.leftCommand.keyCode, 55)
        XCTAssertEqual(ModifierKey.rightCommand.keyCode, 54)
        XCTAssertEqual(ModifierKey.leftOption.keyCode, 58)
        XCTAssertEqual(ModifierKey.rightOption.keyCode, 61)
        XCTAssertEqual(ModifierKey.leftShift.keyCode, 56)
        XCTAssertEqual(ModifierKey.rightShift.keyCode, 60)
        XCTAssertEqual(ModifierKey.leftControl.keyCode, 59)
        XCTAssertEqual(ModifierKey.rightControl.keyCode, 62)
        XCTAssertEqual(ModifierKey.fn.keyCode, 63)
    }

    func testNoneHasZeroKeyCode() {
        XCTAssertEqual(ModifierKey.none.keyCode, 0)
    }

    func testModifierFlagsMapCorrectly() {
        XCTAssertEqual(ModifierKey.leftCommand.modifierFlag, .command)
        XCTAssertEqual(ModifierKey.leftOption.modifierFlag, .option)
        XCTAssertEqual(ModifierKey.leftShift.modifierFlag, .shift)
        XCTAssertEqual(ModifierKey.leftControl.modifierFlag, .control)
        XCTAssertEqual(ModifierKey.fn.modifierFlag, .function)
    }

    func testCGEventFlagsMapCorrectly() {
        XCTAssertEqual(ModifierKey.leftCommand.cgEventFlag, .maskCommand)
        XCTAssertEqual(ModifierKey.leftOption.cgEventFlag, .maskAlternate)
        XCTAssertEqual(ModifierKey.leftShift.cgEventFlag, .maskShift)
        XCTAssertEqual(ModifierKey.leftControl.cgEventFlag, .maskControl)
        XCTAssertEqual(ModifierKey.fn.cgEventFlag, .maskSecondaryFn)
    }

    func testLeftAndRightVariantsShareModifierFlag() {
        // Left/right cmd both surface as .command in NSEvent — important for
        // the "pressing either ⌘ starts recording" behaviour.
        XCTAssertEqual(ModifierKey.leftCommand.modifierFlag, ModifierKey.rightCommand.modifierFlag)
        XCTAssertEqual(ModifierKey.leftOption.modifierFlag, ModifierKey.rightOption.modifierFlag)
    }

    func testIsCommandOrOptionMatrix() {
        XCTAssertTrue(ModifierKey.leftCommand.isCommandOrOption)
        XCTAssertTrue(ModifierKey.rightCommand.isCommandOrOption)
        XCTAssertTrue(ModifierKey.leftOption.isCommandOrOption)
        XCTAssertTrue(ModifierKey.rightOption.isCommandOrOption)
        XCTAssertFalse(ModifierKey.leftShift.isCommandOrOption)
        XCTAssertFalse(ModifierKey.fn.isCommandOrOption)
        XCTAssertFalse(ModifierKey.none.isCommandOrOption)
    }

    func testRawValuesStable() {
        // Persisted via AppPreferences.modifierOnlyHotkey; renaming silently
        // unbinds users.
        XCTAssertEqual(ModifierKey.none.rawValue, "none")
        XCTAssertEqual(ModifierKey.leftCommand.rawValue, "leftCommand")
        XCTAssertEqual(ModifierKey.rightCommand.rawValue, "rightCommand")
        XCTAssertEqual(ModifierKey.fn.rawValue, "fn")
    }

    func testAllCasesCoverExpectedKeys() {
        XCTAssertEqual(ModifierKey.allCases.count, 10,
                       "Adding/removing a modifier key requires a UI audit")
    }

    func testShortSymbolForNoneIsEmpty() {
        XCTAssertEqual(ModifierKey.none.shortSymbol, "")
    }

    func testShortSymbolForCommandIsAppleSymbol() {
        XCTAssertEqual(ModifierKey.leftCommand.shortSymbol, "⌘")
        XCTAssertEqual(ModifierKey.rightCommand.shortSymbol, "⌘")
    }

    func testCodableRoundTrip() throws {
        let original: [ModifierKey] = [.leftCommand, .rightOption, .none, .fn]
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode([ModifierKey].self, from: data)
        XCTAssertEqual(original, decoded)
    }
}

// MARK: - EventBus

@MainActor
final class EventBusTests: XCTestCase {
    func testEmitDeliversToSingleSubscriber() {
        let bus = EventBus()
        var received: [String] = []
        bus.subscribe { event in
            if case .transcriptionCompleted(let text, _) = event {
                received.append(text)
            }
        }
        bus.emit(.transcriptionCompleted(text: "hi", duration: 1.0))
        XCTAssertEqual(received, ["hi"])
    }

    func testEmitDeliversToAllSubscribers() {
        let bus = EventBus()
        var hits = 0
        for _ in 0..<3 { bus.subscribe { _ in hits += 1 } }
        bus.emit(.recordingStarted)
        XCTAssertEqual(hits, 3)
    }

    func testSubscribersReceiveInRegistrationOrder() {
        let bus = EventBus()
        var order: [Int] = []
        bus.subscribe { _ in order.append(1) }
        bus.subscribe { _ in order.append(2) }
        bus.subscribe { _ in order.append(3) }
        bus.emit(.recordingStarted)
        XCTAssertEqual(order, [1, 2, 3])
    }

    func testUnsubscribeStopsDelivery() {
        let bus = EventBus()
        var hits = 0
        let id = bus.subscribe { _ in hits += 1 }
        bus.emit(.recordingStarted)
        XCTAssertEqual(hits, 1)
        bus.unsubscribe(id)
        bus.emit(.recordingStarted)
        XCTAssertEqual(hits, 1, "Handler must not fire after unsubscribe")
    }

    func testUnsubscribeUnknownIdIsNoop() {
        let bus = EventBus()
        var hits = 0
        bus.subscribe { _ in hits += 1 }
        bus.unsubscribe(UUID())  // never subscribed
        bus.emit(.recordingStarted)
        XCTAssertEqual(hits, 1)
    }

    func testEmitWithNoSubscribersDoesNotCrash() {
        let bus = EventBus()
        bus.emit(.recordingStarted)
        bus.emit(.transcriptionStarted)
        bus.emit(.transcriptionFailed)
        bus.emit(.transcriptionCancelled)
        // No assertion needed — surviving the call is the test.
    }

    func testHandlerThatUnsubscribesItselfDoesNotCrash() {
        let bus = EventBus()
        var unsubID: UUID?
        unsubID = bus.subscribe { _ in
            if let id = unsubID { bus.unsubscribe(id) }
        }
        bus.emit(.recordingStarted)
        // No crash even though subscriptions array was mutated during iteration
        // (the iterator was over a snapshot — verifying our assumption holds).
    }

    func testReturnedIDsAreUnique() {
        let bus = EventBus()
        let id1 = bus.subscribe { _ in }
        let id2 = bus.subscribe { _ in }
        let id3 = bus.subscribe { _ in }
        XCTAssertNotEqual(id1, id2)
        XCTAssertNotEqual(id2, id3)
        XCTAssertNotEqual(id1, id3)
    }
}

// MARK: - OlmaEvent semantics

final class OlmaEventTests: XCTestCase {
    func testTranscriptionCompletedCarriesText() {
        let e: OlmaEvent = .transcriptionCompleted(text: "hello world", duration: 2.5)
        if case .transcriptionCompleted(let text, let dur) = e {
            XCTAssertEqual(text, "hello world")
            XCTAssertEqual(dur, 2.5, accuracy: 0.0001)
        } else {
            XCTFail("Wrong case")
        }
    }
}

// MARK: - PillLatencyTracker — safe-to-call assertions

final class PillLatencyTrackerTests: XCTestCase {
    func testMarkTriggerIsCallableFromAnyThread() {
        // Production calls it from the keypress callback. Must not crash off-main.
        let exp = expectation(description: "off-main markTrigger")
        DispatchQueue.global(qos: .userInteractive).async {
            PillLatencyTracker.shared.markTrigger()
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)
    }

    func testMarkAppearedBeforeTriggerIsNoop() {
        // Calling markAppeared without a paired markTrigger first should
        // silently no-op (no crash, no log spam).
        PillLatencyTracker.shared.markAppeared()
    }

    func testMarkRecordingBeforeTriggerIsNoop() {
        PillLatencyTracker.shared.markRecording()
    }

    func testMarkTriggerThenAppearedThenRecordingDoesNotCrash() {
        PillLatencyTracker.shared.markTrigger()
        PillLatencyTracker.shared.markAppeared()
        PillLatencyTracker.shared.markRecording()
    }

    func testRepeatedMarkAppearedOnlyLogsOnce() {
        // Idempotency: calling markAppeared multiple times within a single show
        // shouldn't log multiple times. We can't easily intercept the logger,
        // but we can assert it doesn't crash and the second call is cheap.
        PillLatencyTracker.shared.markTrigger()
        PillLatencyTracker.shared.markAppeared()
        PillLatencyTracker.shared.markAppeared()  // second call must not crash
        PillLatencyTracker.shared.markAppeared()  // third call must not crash
    }
}

// MARK: - RecordingStatus raw values for resume-after-relaunch

final class RecordingStatusPersistenceTests: XCTestCase {
    func testStatusCanRoundTripThroughDecoder() throws {
        for s in [RecordingStatus.pending, .converting, .transcribing, .completed, .failed] {
            let data = try JSONEncoder().encode(s)
            let decoded = try JSONDecoder().decode(RecordingStatus.self, from: data)
            XCTAssertEqual(s, decoded)
        }
    }

    func testStatusDecodesFromLowercaseString() throws {
        let data = Data(#""completed""#.utf8)
        let decoded = try JSONDecoder().decode(RecordingStatus.self, from: data)
        XCTAssertEqual(decoded, .completed)
    }

    func testStatusFailsToDecodeUnknownString() {
        let data = Data(#""launched""#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(RecordingStatus.self, from: data),
                             "Unknown status string must NOT silently map to a default case")
    }
}
