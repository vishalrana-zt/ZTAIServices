import AVFoundation
import XCTest
@testable import ZTAIServices

final class VoiceRecordingTests: XCTestCase {

    // MARK: - Recorded sound

    /// A steady tone shows any repeated or missing piece of sound as a jump in its phase.
    func testConverterNeitherRepeatsNorDropsSound() throws {
        for rate in [48_000.0, 44_100, 24_000, 16_000] {
            for frames in [1024, 4800] {
                let output = try convertTone(rate: rate, framesPerBuffer: frames, seconds: 12)
                let label = "\(Int(rate)) Hz, \(frames) frames"
                XCTAssertEqual(Double(output.count) / 16_000, 12, accuracy: 0.005, label)

                let step = 2 * Double.pi * tone / 16_000
                var worst = 0.0
                // For a pure tone, neighbours fix each sample: x[n+1] = 2cos(w)x[n] - x[n-1].
                for n in 200..<(output.count - 200) {
                    let expected = 2 * cos(step) * Double(output[n]) - Double(output[n - 1])
                    worst = max(worst, abs(Double(output[n + 1]) - expected))
                }
                XCTAssertLessThan(worst, 0.01, label)
            }
        }
    }

    func testConverterIgnoresSoundAfterFinish() throws {
        let input = try XCTUnwrap(format(48_000)), output = try XCTUnwrap(format(16_000))
        let converter = try XCTUnwrap(CaptureAudioConverter(from: input, to: output))
        let buffer = try toneBuffer(format: input, start: 0, frames: 4800)
        XCTAssertNotNil(converter.convert(buffer))
        _ = converter.finish()
        XCTAssertNil(converter.convert(buffer))
        XCTAssertNil(converter.finish())
    }

    // MARK: - Transcript

    func testTranscriptKeepsEverySentenceOfALongRecording() {
        var transcript = TranscriptAssembler()
        transcript.apply(start: 0, end: 2, finalizedUpTo: 0, text: "replace two", isFinal: false)
        transcript.apply(start: 0, end: 4, finalizedUpTo: 4, text: "Replaced two heads.", isFinal: true)
        transcript.apply(start: 5, end: 7, finalizedUpTo: 4, text: "the gauge", isFinal: false)
        XCTAssertEqual(transcript.committedText, "Replaced two heads.")
        XCTAssertEqual(transcript.volatileText, "the gauge")
        transcript.apply(start: 5, end: 9, finalizedUpTo: 9, text: "The gauge reads sixty.", isFinal: true)
        XCTAssertEqual(transcript.fullText, "Replaced two heads. The gauge reads sixty.")
        XCTAssertEqual(transcript.volatileText, "")
    }

    // MARK: - Waiting

    func testBoundedWaitStopsAtTheLimit() async {
        let started = Date()
        let finished = await BoundedWait.run(seconds: 0.2) {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + 2) { continuation.resume() }
            }
        }
        XCTAssertFalse(finished)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        let quick = await BoundedWait.run(seconds: 2) {}
        XCTAssertTrue(quick)
    }

    // MARK: - On-device voice pause

    func testPauseEndsAfterUpdateOrAFewDays() throws {
        let defaults = try makeDefaults()
        let now = Date()
        let version1 = OnDeviceVoiceQuarantine(defaults: defaults, appVersion: "1")
        let version2 = OnDeviceVoiceQuarantine(defaults: defaults, appVersion: "2")

        version1.arm()
        version1.resolveAtLaunch(now: now)
        XCTAssertTrue(version1.isActive)
        version1.resolveAtLaunch(now: now.addingTimeInterval(3600))
        XCTAssertTrue(version1.isActive)
        version1.resolveAtLaunch(now: now.addingTimeInterval(OnDeviceVoiceQuarantine.retryAfter))
        XCTAssertFalse(version1.isActive)

        version1.arm()
        version1.resolveAtLaunch(now: now)
        version2.resolveAtLaunch(now: now)
        XCTAssertFalse(version2.isActive)

        version1.arm()
        version1.disarm()
        version1.resolveAtLaunch(now: now)
        XCTAssertFalse(version1.isActive)
    }

    func testPauseSetByAnOlderAppIsLifted() throws {
        let defaults = try makeDefaults()
        defaults.set(true, forKey: "SpeechToTextManager.appleAdvancedQuarantined")
        let quarantine = OnDeviceVoiceQuarantine(defaults: defaults, appVersion: "1")
        quarantine.resolveAtLaunch()
        XCTAssertFalse(quarantine.isActive)
    }

    // MARK: - Words and region

    func testScreenWordsComeFirstAndFitTheLimit() {
        guard #available(iOS 26.0, *) else { return }
        for language in [SupportedLanguage.english, .spanish, .french] {
            let builtIn = SpeechTradeVocabulary.terms(for: language)
            XCTAssertLessThanOrEqual(builtIn.count, SpeechContextHints.maxTerms)
            XCTAssertEqual(Set(builtIn.map { $0.lowercased() }).count, builtIn.count)
            XCTAssertTrue(builtIn.allSatisfy { $0.count <= SpeechContextHints.maxTermLength })
            XCTAssertEqual(SpeechTradeVocabulary.merged(screenTerms: ["Harbor Mall"], language: language).first, "Harbor Mall")
        }
    }

    // MARK: - Helpers

    private let tone = 440.0

    private func makeDefaults() throws -> UserDefaults {
        let name = "voice-tests-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private func format(_ rate: Double) -> AVAudioFormat? {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)
    }

    private func toneBuffer(format: AVAudioFormat, start: Int, frames: Int) throws -> AVAudioPCMBuffer {
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        let samples = try XCTUnwrap(buffer.floatChannelData)[0]
        for index in 0..<frames {
            samples[index] = Float(0.5 * sin(2 * Double.pi * tone * Double(start + index) / format.sampleRate))
        }
        return buffer
    }

    private func convertTone(rate: Double, framesPerBuffer: Int, seconds: Double) throws -> [Float] {
        let input = try XCTUnwrap(format(rate)), output = try XCTUnwrap(format(16_000))
        let converter = try XCTUnwrap(CaptureAudioConverter(from: input, to: output))
        var samples: [Float] = []
        func keep(_ buffer: AVAudioPCMBuffer?) {
            guard let buffer, let data = buffer.floatChannelData else { return }
            samples += UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength))
        }
        let total = Int(rate * seconds)
        for start in stride(from: 0, to: total, by: framesPerBuffer) {
            keep(converter.convert(try toneBuffer(format: input, start: start, frames: min(framesPerBuffer, total - start))))
        }
        keep(converter.finish())
        return samples
    }

    func testCanadianEnglishNeedsACanadianPhoneWithTheFiles() {
        XCTAssertEqual(EnglishRecognition.choose(region: "CA", canadianReady: true).identifier, "en-CA")
        XCTAssertEqual(EnglishRecognition.choose(region: "CA", canadianReady: false).identifier, "en-US")
        for region in ["US", "IN", "GB", nil] {
            XCTAssertEqual(EnglishRecognition.choose(region: region, canadianReady: true).identifier, "en-US")
        }
    }

    func testDownloadsRunOnceAtATimeAndNobodyWaitsLong() async throws {
        let downloads = BackgroundDownloads()
        let slowRuns = Counter()
        let slow: @Sendable () async throws -> Void = {
            await slowRuns.add()
            try await Task.sleep(nanoseconds: 600_000_000)
        }
        let startedAt = Date()
        let first = await downloads.start("fr-CA", waitingUpTo: 0.1, download: slow)
        let second = await downloads.start("fr-CA", waitingUpTo: 0.1, download: slow)
        XCTAssertLessThan(Date().timeIntervalSince(startedAt), 0.5)
        XCTAssertFalse(first || second)
        let runs = await slowRuns.value
        XCTAssertEqual(runs, 1)

        let filesAlreadyThere = await downloads.start("en-US", waitingUpTo: 1) {}
        XCTAssertTrue(filesAlreadyThere)
        let failed = await downloads.start("es-MX", waitingUpTo: 1) { throw CancellationError() }
        XCTAssertFalse(failed)
        let retried = await downloads.start("es-MX", waitingUpTo: 1) {}
        XCTAssertTrue(retried)
    }

    private actor Counter {
        private(set) var value = 0
        func add() { value += 1 }
    }

    func testPunctuationAloneIsNotSpeech() {
        for text in ["", " ", ". .", "...", "?\n"] { XCTAssertFalse(SpeechToTextManager.isUsableTranscript(text), text) }
        for text in ["62", "OK.", "Está bien", "é"] { XCTAssertTrue(SpeechToTextManager.isUsableTranscript(text), text) }
    }

    func testSilentRecordingIsNotSentToTheCloud() {
        func recording(_ parts: [(level: Float, seconds: Double)]) -> [Float] {
            parts.flatMap { part in
                let amplitude = pow(10, part.level / 20) * Float(2).squareRoot()
                return (0..<Int(16_000 * part.seconds)).map { amplitude * sin(Float($0) * 0.1) }
            }
        }
        XCTAssertTrue(SilentRecording.isSilent([], sampleRate: 16_000))
        XCTAssertTrue(SilentRecording.isSilent(recording([(-72, 5)]), sampleRate: 16_000))
        XCTAssertTrue(SilentRecording.isSilent(recording([(-72, 2), (-50, 0.1), (-72, 2)]), sampleRate: 16_000), "one click")
        XCTAssertFalse(SilentRecording.isSilent(recording([(-72, 2), (-38, 0.4), (-72, 2)]), sampleRate: 16_000), "one word")
        XCTAssertFalse(SilentRecording.isSilent(recording([(-72, 1), (-55, 1)]), sampleRate: 16_000), "quiet speech")
        XCTAssertTrue(SilentRecording.isSilent(recording([(-55, 4)]), sampleRate: 16_000, phoneHeardNothing: true), "room noise")
        XCTAssertTrue(SilentRecording.isSilent(recording([(-40, 4)]), sampleRate: 16_000, phoneHeardNothing: true), "steady loud noise")
        XCTAssertFalse(SilentRecording.isSilent(recording([(-72, 1), (-40, 0.8)]), sampleRate: 16_000, phoneHeardNothing: true), "missed speech")
    }

    func testInventedCloudTextIsRecognised() {
        XCTAssertTrue(SilentRecording.isInvented("Thank you for watching."))
        XCTAssertTrue(SilentRecording.isInvented("You"))
        XCTAssertFalse(SilentRecording.isInvented("Thank you for watching the panel."))
        XCTAssertFalse(SilentRecording.isInvented("Thank you."))
        XCTAssertTrue(SilentRecording.isInvented("Thank you.", phoneHeardNothing: true))
    }

    // MARK: Too noisy

    /// Three words with pauses, `voice` dB loud, over steady noise.
    private func speech(voice: Float, noise: Float, seconds: Int = 4) -> [Float] {
        (0..<(seconds * 16_000)).map { index in
            let isWord = (index / 4_800) % 2 == 0
            let wave = sin(Float(index) * 0.2) * sqrt(2)
            let hiss = sin(Float(index) * 1.7) * sqrt(2)
            return (isWord ? wave * pow(10, voice / 20) : 0) + hiss * pow(10, noise / 20)
        }
    }

    private func warns(_ samples: [Float]) -> Bool {
        var noise = BackgroundNoise(sampleRate: 16_000)
        var didWarn = false
        // In the small pieces the microphone delivers.
        for start in stride(from: 0, to: samples.count, by: 341) {
            if noise.add(Array(samples[start..<min(start + 341, samples.count)])) == true { didWarn = true }
        }
        return didWarn
    }

    func testNoiseWarningOnlyWhenNoiseIsAboutAsLoudAsTheVoice() {
        XCTAssertFalse(warns(speech(voice: -38, noise: -72)), "quiet room")
        XCTAssertFalse(warns(speech(voice: -38, noise: -50)), "some noise")
        XCTAssertTrue(warns(speech(voice: -38, noise: -40)), "loud noise")
        XCTAssertFalse(warns(speech(voice: -20, noise: -40)), "speaking close to the phone")
        XCTAssertFalse(warns(speech(voice: -200, noise: -72)), "nobody speaks in a quiet room")
    }

    func testNoiseWarningGoesAwayWhenTheVoiceIsCloser() {
        var noise = BackgroundNoise(sampleRate: 16_000)
        _ = noise.add(speech(voice: -38, noise: -40))
        XCTAssertTrue(noise.isTooLoud)
        XCTAssertEqual(noise.add(speech(voice: -20, noise: -40)), false)
        XCTAssertFalse(noise.isTooLoud)
    }

    func testInventedVideoEndingsAreRecognisedInEveryLanguage() {
        XCTAssertTrue(SilentRecording.isInvented("la vidéo se termine, merci d'avoir regardé"))
        XCTAssertTrue(SilentRecording.isInvented("Merci d’avoir regardé cette vidéo !"))
        XCTAssertTrue(SilentRecording.isInvented("Sous-titrage Société Radio-Canada"))
        XCTAssertTrue(SilentRecording.isInvented("¡Gracias por ver el video!"))
        XCTAssertTrue(SilentRecording.isInvented("Subtítulos realizados por la comunidad de Amara.org"))
        XCTAssertFalse(SilentRecording.isInvented("Merci, le client a regardé la pompe"))
        XCTAssertFalse(SilentRecording.isInvented("Gracias por ver el sistema de rociadores conmigo"))
        XCTAssertFalse(SilentRecording.isInvented("Customer was watching the test, thank you for the help"))
    }

    func testLoopingCloudTextIsRecognised() {
        let loop = "In case these things actually happen. " + String(repeating: "Take these electro, ", count: 12)
        XCTAssertTrue(SilentRecording.isLooping(loop))
        XCTAssertFalse(SilentRecording.isLooping("Sprinkler head replaced, sprinkler head replaced, sprinkler head replaced"))
        XCTAssertFalse(SilentRecording.isLooping("Backflow preventer passed. Fire pump passed. Tamper switch passed. "
            + "Flow switch passed. Main drain passed. Inspector test valve passed. Control valve passed."))
        XCTAssertFalse(SilentRecording.isLooping(""))
    }

    @MainActor
    func testEveryFieldHasItsOwnMessage() {
        let messages = ZTAIVoiceField.allCases.map(\.nothingAddedMessage)
        XCTAssertEqual(Set(messages).count, messages.count)
        XCTAssertFalse(messages.contains { $0.hasPrefix("msg_") })
    }
}
