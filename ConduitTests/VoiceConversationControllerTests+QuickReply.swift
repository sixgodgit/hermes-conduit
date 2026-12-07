import Foundation
import XCTest
@testable import Conduit

extension VoiceConversationControllerTests {
    func testQuickRepliesUseThePhoneTimeZoneAndRequireTheWholeQuestion() throws {
        let beforeMidnightUTC = Date(timeIntervalSince1970: 86_400 - 60)
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let utcPlusTwo = try XCTUnwrap(TimeZone(secondsFromGMT: 7_200))
        let time = try XCTUnwrap(ClassicVoiceQuickReply.answer(to: "现在几点了？", at: beforeMidnightUTC,
                                                               timeZone: utc))
        XCTAssertEqual(time.language, "zh-Hans")
        XCTAssertTrue(time.text.contains("23:59") || time.text.contains("11:59"))
        let first = try XCTUnwrap(ClassicVoiceQuickReply.answer(to: "What’s today's date?", at: beforeMidnightUTC,
                                                                timeZone: utc))
        let second = try XCTUnwrap(ClassicVoiceQuickReply.answer(to: "What’s today's date?", at: beforeMidnightUTC,
                                                                 timeZone: utcPlusTwo))
        XCTAssertTrue(first.text.contains("January 1"))
        XCTAssertTrue(second.text.contains("January 2"))
        XCTAssertEqual(ClassicVoiceQuickReply.answer(to: "今天幾號？")?.language, "zh-Hant")
        for longer in ["现在几点……伦敦呢？", "今天几号？帮我设个提醒。", "what time is it in London?"] {
            XCTAssertNil(ClassicVoiceQuickReply.answer(to: longer))
        }
    }

    func testQuickReplyWaitsForReleaseAndSpeaksWithoutOpeningHermesSpeech() async {
        let capture = MockCapture(permissionGranted: true)
        let playback = MockPlayback()
        let device = MockDeviceTranscriber(transcript: "现在几点？")
        let speech = QuickReplySpeechProbe()
        let gateway = MockGateway()
        let submitted = SubmitSpy()
        let controller = VoiceConversationController(
            capture: capture, playback: playback, deviceTranscriber: device, quickReplySynthesizer: speech,
            gateway: gateway, routePolicyProvider: { .speakerSafeHalfDuplex },
            submit: { await submitted.submit($0) }, interrupt: { true }
        )
        defer { controller.stop() }
        var preferences = VoiceProfilePreferences()
        preferences.transcriptionMode = .appleOnDevice
        preferences.pushToTalk = true
        controller.setProfilePreferences(preferences)
        controller.beginVoiceTurn(sessionID: "session")

        await controller.beginPushToTalk()
        let start = Date()
        controller.ingestAudioLevel(0.1, at: start)
        controller.ingestAudioLevel(0, at: start.addingTimeInterval(2))
        XCTAssertEqual(device.transcriptionCount, 0)
        XCTAssertEqual(speech.started.value, 0)

        controller.endPushToTalk(send: true, minimumHold: false)
        await speech.started.waitUntil(1)
        XCTAssertEqual(speech.language, "zh-Hans")
        XCTAssertEqual(device.transcriptionCount, 1)
        XCTAssertEqual(gateway.transcriptionCount, 0)
        XCTAssertEqual(gateway.openCount, 0)
        XCTAssertEqual(submitted.texts, [])
        XCTAssertTrue(playback.isPlaying)
        XCTAssertEqual(controller.conversationTranscript.map(\.speaker), [.user, .assistant])
        XCTAssertTrue(controller.conversationTranscript.last?.text.hasPrefix("现在是") == true)

        speech.finish()
        let settled = await controller.waitForState(.idle)
        XCTAssertTrue(settled, "A quick reply returns to waiting for the next press")
    }

    func testQualifiedQuestionFromTheDeviceRecognizerStillSubmitsToHermes() async {
        let question = "现在几点，伦敦又是几点？"
        let speech = QuickReplySpeechProbe()
        let submitted = SubmitSpy()
        let controller = VoiceConversationController(
            capture: MockCapture(permissionGranted: true), playback: MockPlayback(),
            deviceTranscriber: MockDeviceTranscriber(transcript: question), quickReplySynthesizer: speech,
            gateway: MockGateway(), submit: { await submitted.submit($0) }, interrupt: { true }
        )
        defer { controller.stop() }
        var preferences = VoiceProfilePreferences()
        preferences.transcriptionMode = .appleOnDevice
        controller.setProfilePreferences(preferences)
        controller.beginVoiceTurn(sessionID: "session")
        await controller.startListening()
        let start = Date()
        controller.ingestAudioLevel(0.1, at: start)
        controller.ingestAudioLevel(0, at: start.addingTimeInterval(1.3))

        await submitted.waitUntilSubmitted(1)
        XCTAssertEqual(submitted.texts, [question])
        XCTAssertEqual(speech.started.value, 0)
    }

    func testSpokenStopStopsPlaybackBeforeWaitingForServerCancellation() async {
        let playback = MockPlayback()
        let cancellation = InterruptParkingGate()
        let submitted = SubmitSpy()
        let controller = VoiceConversationController(
            capture: MockCapture(permissionGranted: true), playback: playback,
            gateway: MockGateway(transcript: "停止播报。"), submit: { await submitted.submit($0) },
            interrupt: { await cancellation.waitInInterrupt(); return true }
        )
        defer { cancellation.release(); controller.stop() }
        var preferences = VoiceProfilePreferences()
        preferences.spokenStopPhrases = ["停止播报"]
        controller.setProfilePreferences(preferences)
        controller.beginVoiceTurn(sessionID: "session")
        await controller.startListening()
        playback.isPlaying = true
        let start = Date()
        controller.ingestAudioLevel(0.1, at: start)
        controller.ingestAudioLevel(0, at: start.addingTimeInterval(1.3))

        await cancellation.waitUntilEntered()
        XCTAssertEqual(cancellation.count, 1)
        XCTAssertFalse(playback.isPlaying)
        XCTAssertEqual(submitted.texts, [])
        cancellation.release()
        let relistened = await controller.waitForState(.listening)
        XCTAssertTrue(relistened)
    }
}

@MainActor
private final class QuickReplySpeechProbe: OnDeviceSpeechSynthesizing {
    let started = AwaitableCounter()
    private(set) var language: String?
    private var completion: (@MainActor () -> Void)?

    func speak(_ text: String, language: String?,
               onAudio: @escaping @MainActor (Data, Double) -> Void,
               onDone: @escaping @MainActor () -> Void) {
        self.language = language
        completion = onDone
        onAudio(Data([0, 0]), 22_050)
        started.increment()
    }

    func stop() { completion = nil }

    func finish() {
        let done = completion
        completion = nil
        done?()
    }
}
