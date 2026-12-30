//
//  RecordScreen.swift
//  Compact bottom panel for on-device recording + transcription.
//

import SwiftUI
#if canImport(ZTAIServices)
import ZTAIServices
#endif

struct RecordScreen: View {
    private enum RecordingUIPhase: Equatable {
        case idle
        case starting
        case recording
        case finishing
        case transcribing
    }

    @Environment(\.colorScheme) private var colorScheme

    private let manager = SpeechToTextManager.shared
    private let autoStartOnAppear: Bool
    private let preferredLanguage: SupportedLanguage?
    private let initialLiveTranscriptionEnabled: Bool?
    private let showsLiveTranscriptionToggle: Bool
    private let livePartialMaxAudioSeconds: Double
    private let livePartialMinimumAudioSeconds: Double
    private let livePollingIntervalNanoseconds: UInt64
    private let onLiveTranscriptChanged: ((LiveTranscriptPartial) -> Void)?
    private let onTranscriptReady: ((UUID, String) -> Void)?
    private let onProcessingCompleted: (() -> Void)?
    private let onCloseRequested: (() -> Void)?
    private let onRecordingStateChanged: ((Bool) -> Void)?
    private let nothingAddedMessage: String?
    private let onTypeInstead: (() -> Void)?
    private let minimumRecordingDuration: TimeInterval = 0.45
    private let blankAudioRegex = try! NSRegularExpression(
        pattern: #"\[\s*blank_audio\s*\]"#,
        options: [.caseInsensitive]
    )
    private let nonSpeechAnnotationRegex = try! NSRegularExpression(
        pattern: #"\[[^\]]*\]"#,
        options: [.caseInsensitive]
    )
    private let controlTokenRegex = try! NSRegularExpression(
        pattern: #"<\|[^|>]+\|>"#,
        options: [.caseInsensitive]
    )
    private let multiWhitespaceRegex = try! NSRegularExpression(
        pattern: #"\s{2,}"#,
        options: []
    )
    private let dialogDashRegex = try! NSRegularExpression(
        pattern: #"(^|\s)-\s+"#,
        options: []
    )
    private let dialogChevronRegex = try! NSRegularExpression(
        pattern: #"(^|\s)>>+\s*"#,
        options: []
    )
    private let parentheticalNonSpeechRegex = try! NSRegularExpression(
        pattern: #"\((?:\s*(?:music|upbeat music|laughs?|laughter|inaudible|sighs?)\s*)\)"#,
        options: [.caseInsensitive]
    )
    private let accentedNtRegex = try! NSRegularExpression(
        pattern: #"\b([A-Za-z]+)n[íìîï]t\b"#,
        options: [.caseInsensitive]
    )
    private let invalidTranscriptMarkers: [String] = [
        "SwiftUI.ModifiedContent<",
        "Text(storage:",
        "_EnvironmentKeyTransformModifier<",
        "AccentColorProvider",
        "AnyTextStorage("
    ]

    @State private var isOnDeviceLiveStreamingAvailable = false
    @State private var uiPhase: RecordingUIPhase = .idle
    @State private var transcript = ""
    @State private var errorMessage: String?
    @State private var isTooNoisy = false
    @State private var wasTooNoisy = false
    @State private var showsTooNoisyResult = false
    @State private var recordingStartedAt: Date?
    @State private var lastRecordingDuration: TimeInterval = 0
    @State private var micLevel: CGFloat = 0
    @State private var hasAutoStartedRecording = false
    @State private var isLiveTranscriptionEnabled = SpeechToTextManager.shared.isLiveTranscriptionEnabled
    @State private var liveTranscriptionTask: Task<Void, Never>?
    @State private var liveTickCounter: Int = 0
    @State private var hasLoggedFirstLiveText = false
    @State private var maxMicLevelDuringSession: CGFloat = 0
    @State private var activeSessionID = UUID()
    @State private var isRecordingTransitionInFlight = false
    @State private var liveTaskGeneration: Int = 0
    @State private var hasFinishedFirstLiveDecodeAttempt = false
    @State private var liveRecentDecodeLatencyMs: Double?
    @State private var lastForwardedLiveText = ""
    @State private var lastForwardedLiveAt = Date.distantPast
    @State private var bestLiveTranscriptForSession = ""
    @State private var showDeferredTransitionStatus = false
    @State private var deferredTransitionStatusTask: Task<Void, Never>?
    @State private var recordingUITimerTask: Task<Void, Never>?
    @State private var displayedRecordingSeconds: Int = 0
    @State private var stopTapCoolingDown = false

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var panelCornerRadius: CGFloat { isPad ? 20 : 16 }
    private var panelContentPadding: CGFloat { isPad ? 10 : 8 }
    private var headerSpacing: CGFloat { isPad ? 8 : 6 }
    private var actionButtonHorizontalPadding: CGFloat { isPad ? 10 : 8 }
    private var actionButtonVerticalPadding: CGFloat { isPad ? 9 : 7 }
    private var statusFont: Font { isPad ? .subheadline.weight(.semibold) : .footnote.weight(.semibold) }
    private var timeFont: Font { isPad ? .subheadline.monospacedDigit().weight(.semibold) : .footnote.monospacedDigit().weight(.semibold) }

    init(
        autoStartOnAppear: Bool = false,
        preferredLanguage: SupportedLanguage? = nil,
        initialLiveTranscriptionEnabled: Bool? = nil,
        showsLiveTranscriptionToggle: Bool = true,
        livePartialMaxAudioSeconds: Double = 12.0,
        livePartialMinimumAudioSeconds: Double = 0.8,
        livePollingIntervalNanoseconds: UInt64 = 1_200_000_000,
        nothingAddedMessage: String? = nil,
        onLiveTranscriptChanged: ((LiveTranscriptPartial) -> Void)? = nil,
        onTranscriptReady: ((UUID, String) -> Void)? = nil,
        onProcessingCompleted: (() -> Void)? = nil,
        onCloseRequested: (() -> Void)? = nil,
        onRecordingStateChanged: ((Bool) -> Void)? = nil,
        onTypeInstead: (() -> Void)? = nil
    ) {
        self.autoStartOnAppear = autoStartOnAppear
        self.preferredLanguage = preferredLanguage
        self.initialLiveTranscriptionEnabled = initialLiveTranscriptionEnabled
        self.showsLiveTranscriptionToggle = showsLiveTranscriptionToggle
        self.livePartialMaxAudioSeconds = max(2.0, livePartialMaxAudioSeconds)
        self.livePartialMinimumAudioSeconds = max(0.2, min(livePartialMinimumAudioSeconds, self.livePartialMaxAudioSeconds))
        self.livePollingIntervalNanoseconds = max(300_000_000, livePollingIntervalNanoseconds)
        self.onLiveTranscriptChanged = onLiveTranscriptChanged
        self.onTranscriptReady = onTranscriptReady
        self.onProcessingCompleted = onProcessingCompleted
        self.onCloseRequested = onCloseRequested
        self.onRecordingStateChanged = onRecordingStateChanged
        self.nothingAddedMessage = nothingAddedMessage
        self.onTypeInstead = onTypeInstead
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isPad ? 12 : 10) {
            if showsTooNoisyResult {
                tooNoisyResult
            } else {
                recordingRow
            }

            if showsLiveTranscriptionToggle && isOnDeviceLiveStreamingAvailable {
                Toggle(ZTAIServiceLocalizer.localized("lbl_live_transcription"), isOn: $isLiveTranscriptionEnabled)
                    .font(.caption.weight(.semibold))
                    .tint(.accentColor)
                    .onChange(of: isLiveTranscriptionEnabled) { isEnabled in
                        manager.isLiveTranscriptionEnabled = isEnabled
                        if isEnabled {
                            startLiveTranscriptionIfNeeded()
                        } else {
                            stopLiveTranscription()
                        }
                    }
            }

            if isListening || isTranscribing {
                VStack(alignment: .leading, spacing: 6) {
                    ListeningWaveformView(
                        isListening: isListening,
                        isTranscribing: isTranscribing,
                        level: micLevel,
                        recordingColor: isTooNoisy ? Self.noiseColor : .red
                    )
                    .frame(maxWidth: .infinity)
                }
                .transition(.opacity)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(panelContentPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: panelCornerRadius, style: .continuous)
                .fill(panelFillColor)
                .overlay(
                    RoundedRectangle(cornerRadius: panelCornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: isTranscribing
                                    ? [
                                        Color.white.opacity(0.16),
                                        Color.white.opacity(0.04)
                                    ]
                                    : [Color.clear, Color.clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(
                            panelBorderColor,
                            lineWidth: 1
                        )
                )
        )
        .shadow(color: panelShadowColor, radius: 14, y: 4)
        .animation(phaseAnimation, value: uiPhase)
        .onAppear {
            manager.onAudioLevelChange = { rmsLevel in
                Task { @MainActor in
                    let amplified = pow(max(rmsLevel, 0) * 18.0, 0.62)
                    let target = CGFloat(max(0, min(1, amplified)))
                    // Smooth quick fluctuations so the panel feels stable but alive.
                    micLevel = (micLevel * 0.35) + (target * 0.65)
                    if isListening {
                        maxMicLevelDuringSession = max(maxMicLevelDuringSession, target)
                    }
                }
            }
            manager.onTooNoisyChange = { isNoisy in
                isTooNoisy = isNoisy
                if isNoisy { wasTooNoisy = true }
            }
            manager.onSilenceAutoStopTriggered = {
                Task { await handleManagerAutoStop() }
            }
            manager.onBackendStatusChange = { _ in
                Task { @MainActor in
                    let capable = manager.isOnDeviceLiveStreamingAvailable
                    isOnDeviceLiveStreamingAvailable = capable
                    if !capable {
                        isLiveTranscriptionEnabled = false
                        manager.isLiveTranscriptionEnabled = false
                        stopLiveTranscription()
                    }
                }
            }
            isOnDeviceLiveStreamingAvailable = manager.isOnDeviceLiveStreamingAvailable
            syncDeferredTransitionStatus(for: uiPhase)
            manager.prewarmRecordingPathIfNeeded()
            if let initialLiveTranscriptionEnabled {
                isLiveTranscriptionEnabled = initialLiveTranscriptionEnabled
                manager.isLiveTranscriptionEnabled = initialLiveTranscriptionEnabled
            } else {
                isLiveTranscriptionEnabled = manager.isLiveTranscriptionEnabled
            }

            guard autoStartOnAppear, !hasAutoStartedRecording else {
                return
            }
            hasAutoStartedRecording = true
            uiPhase = .starting
            Task {
                guard !Task.isCancelled else { return }
                // Let the sheet render one frame before expensive first-start work.
                try? await Task.sleep(nanoseconds: 180_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard !isListening, !isTranscribing, !isRecordingTransitionInFlight else {
                        uiPhase = .idle
                        return
                    }
                }
                await toggleRecording()
            }
        }
        .onChange(of: uiPhase) { newPhase in
            syncDeferredTransitionStatus(for: newPhase)
            let isActivelyRecording = newPhase == .recording || newPhase == .starting
            onRecordingStateChanged?(isActivelyRecording)
        }
        .onDisappear {
            stopLiveTranscription()
            DispatchQueue.global(qos: .utility).async {
                self.manager.stopListening()
            }
            manager.onAudioLevelChange = nil
            manager.onTooNoisyChange = nil
            manager.onSilenceAutoStopTriggered = nil
            manager.onBackendStatusChange = nil
            micLevel = 0
            deferredTransitionStatusTask?.cancel()
            deferredTransitionStatusTask = nil
            stopRecordingUITimer()
            showDeferredTransitionStatus = false
            uiPhase = .idle
        }
    }

    /// Dark enough to read on the light panel, and bright on the dark one.
    private static let noiseColor = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .systemOrange : UIColor(red: 0.6, green: 0.35, blue: 0, alpha: 1)
    })

    private var tooNoisyResult: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ZTAIServiceLocalizer.localized("lbl_too_noisy_to_hear_you"))
                        .font(.subheadline.weight(.semibold))
                    Text(nothingAddedMessage ?? ZTAIServiceLocalizer.localized("msg_nothing_added"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(action: requestClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Color.secondary.opacity(0.85))
                }
                .accessibilityLabel(Text(ZTAIServiceLocalizer.localized("btn_cancel")))
            }
            HStack(spacing: 8) {
                Button {
                    Task { await toggleRecording() }
                } label: {
                    Label(ZTAIServiceLocalizer.localized("btn_try_again"), systemImage: "mic.fill")
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.accentColor, in: Capsule())
                }
                if let onTypeInstead {
                    Button(action: onTypeInstead) {
                        Label(ZTAIServiceLocalizer.localized("btn_type_instead"), systemImage: "keyboard")
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .overlay(Capsule().stroke(Color(.separator), lineWidth: 1))
                            .contentShape(Capsule())
                    }
                }
            }
            .font(statusFont)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .buttonStyle(.plain)
        .padding(4)
    }

    private var recordingRow: some View {
        HStack(spacing: headerSpacing) {
            MicStatusOrb(
                isListening: isListening,
                isTranscribing: isTranscribing,
                level: micLevel
            )

            ZStack(alignment: .leading) {
                if isListening {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(formatDuration(seconds: displayedRecordingSeconds))
                            .font(.title2.monospacedDigit().weight(.bold))
                            .foregroundStyle(.red)
                        if isTooNoisy {
                            Text(ZTAIServiceLocalizer.localized("msg_too_noisy_move_closer"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Self.noiseColor)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if !hasLoggedFirstLiveText {
                            Text(ZTAIServiceLocalizer.localized("lbl_listening"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if isTranscribing || ((isAutoStartingRecording || isStoppingRecording) && showDeferredTransitionStatus) {
                    HStack(spacing: 8) {
                        Text(statusText)
                            .font(statusFont)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        if isTranscribing || isStoppingRecording {
                            Text(formattedRecordingDuration)
                                .font(timeFont)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                } else if isAutoStartingRecording || isStoppingRecording {
                    Text(" ")
                        .font(statusFont)
                } else {
                    idlePromptText
                        .font(statusFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
            }
            // Instant switch — no cross-fade between states so two labels
            // never appear simultaneously during the recording→processing transition.
            .transaction { $0.animation = nil }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: isPad ? 32 : 28, alignment: .leading)

            Spacer(minLength: isPad ? 8 : 4)

            if ZTAIModelBadgeKind.isAppleSpeechAnalyzerAvailable {
                ZTAIModelBadge(kind: .appleSpeechAnalyzer)
            }

            Button(action: {
                if isListening {
                    handleStopTapped()
                } else {
                    Task { await toggleRecording() }
                }
            }) {
                HStack(spacing: 6) {
                    if isTranscribing || isAutoStartingRecording || isStoppingRecording {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Color.accentColor)
                            .scaleEffect(1.2)
                            .frame(width: 20, height: 20)
                        Text(
                            isTranscribing
                            ? ZTAIServiceLocalizer.localized("lbl_processing")
                            : (isStoppingRecording ? ZTAIServiceLocalizer.localized("lbl_stopping") : ZTAIServiceLocalizer.localized("lbl_starting"))
                        )
                            .font(statusFont)
                            .lineLimit(1)
                    } else {
                        Image(systemName: isListening ? "stop.fill" : "play.fill")
                            .font(.system(size: 13, weight: .semibold))
                        Text(isListening ? ZTAIServiceLocalizer.localized("btn_stop") : ZTAIServiceLocalizer.localized("btn_speak_now"))
                            .font(statusFont)
                            .lineLimit(1)
                    }
                }
                .foregroundColor((isTranscribing || isAutoStartingRecording || isStoppingRecording) ? .secondary : .white)
                .padding(.horizontal, actionButtonHorizontalPadding)
                .padding(.vertical, actionButtonVerticalPadding)
                .background(
                    (isTranscribing || isAutoStartingRecording || isStoppingRecording)
                        ? Color.accentColor.opacity(0.18)
                        : (isListening ? Color.red : Color.accentColor),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .stroke(
                            (isTranscribing || isAutoStartingRecording || isStoppingRecording) ? Color.accentColor.opacity(0.45) : Color.clear,
                            lineWidth: 1
                        )
                )
            }
            .allowsHitTesting(
                !(isTranscribing || isAutoStartingRecording || isStoppingRecording)
                    && !isRecordingTransitionInFlight
                    && !stopTapCoolingDown
            )
            .animation(phaseAnimation, value: uiPhase)
            .animation(phaseAnimation, value: showDeferredTransitionStatus)

            if shouldShowInlineCloseButton {
                Button(action: requestClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Color.secondary.opacity(0.85))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(ZTAIServiceLocalizer.localized("btn_cancel")))
                .padding(.leading, 2)
            }
        }
        .padding(.horizontal, isPad ? 2 : 0)
    }

    private var isListening: Bool { uiPhase == .recording }
    private var isTranscribing: Bool { uiPhase == .transcribing }
    private var isAutoStartingRecording: Bool { uiPhase == .starting }
    private var isStoppingRecording: Bool { uiPhase == .finishing }
    private var phaseAnimation: Animation {
        .interactiveSpring(response: 0.28, dampingFraction: 0.88, blendDuration: 0.12)
    }

    private var statusText: String {
        if isAutoStartingRecording { return ZTAIServiceLocalizer.localized("lbl_getting_ready") }
        if isStoppingRecording { return ZTAIServiceLocalizer.localized("lbl_wrapping_up") }
        if isTranscribing { return ZTAIServiceLocalizer.localized("lbl_finalizing_text") }
        return ZTAIServiceLocalizer.localized("msg_tap_speak_now_start_dictation")
    }

    private var isSpeakNowState: Bool {
        !isListening && !isTranscribing && !isAutoStartingRecording && !isStoppingRecording
    }

    private var shouldShowInlineCloseButton: Bool {
        errorMessage != nil && isSpeakNowState
    }

    private var idlePromptText: Text {
        return Text(ZTAIServiceLocalizer.localized("msg_tap_speak_now_start_dictation"))
    }

    private var formattedRecordingDuration: String {
        formatDuration(seconds: Int(lastRecordingDuration))
    }

    @MainActor
    private func requestClose() {
        stopLiveTranscription()
        manager.stopListening()
        uiPhase = .idle
        isRecordingTransitionInFlight = false
        showDeferredTransitionStatus = false
        onCloseRequested?()
    }

    private var panelFillColor: Color {
        if colorScheme == .dark {
            return Color(.secondarySystemBackground).opacity(0.92)
        }
        return Color(.systemBackground).opacity(0.97)
    }

    private var panelBorderColor: Color {
        if colorScheme == .dark {
            return Color.white.opacity(isTranscribing ? 0.18 : 0.12)
        }
        return Color.black.opacity(isTranscribing ? 0.14 : 0.09)
    }

    private var panelShadowColor: Color {
        if colorScheme == .dark {
            return Color.black.opacity(0.35)
        }
        return Color.black.opacity(0.14)
    }

    private func formatDuration(seconds: Int) -> String {
        let safeSeconds = max(0, seconds)
        let minutes = safeSeconds / 60
        let remainingSeconds = safeSeconds % 60
        return String(format: "%02d:%02d", minutes, remainingSeconds)
    }

    @MainActor
    private func syncDeferredTransitionStatus(for phase: RecordingUIPhase) {
        deferredTransitionStatusTask?.cancel()
        deferredTransitionStatusTask = nil
        showDeferredTransitionStatus = false
        guard phase == .starting || phase == .finishing else { return }
        deferredTransitionStatusTask = Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard uiPhase == phase else { return }
                showDeferredTransitionStatus = true
            }
        }
    }

    @MainActor
    private func toggleRecording() async {
        errorMessage = nil
        showsTooNoisyResult = false

        if isListening {
            handleStopTapped()
            return
        }

        guard !isRecordingTransitionInFlight else {
            return
        }
        isRecordingTransitionInFlight = true
        defer { isRecordingTransitionInFlight = false }

        guard await manager.gateFeatureUsage() else {
            errorMessage = ZTAIServiceLocalizer.localized("err_model_not_ready")
            if isAutoStartingRecording {
                uiPhase = .idle
            }
            return
        }

        uiPhase = .starting
        let granted = await manager.requestMicPermission()
        guard granted else {
            errorMessage = ZTAIServiceLocalizer.localized("err_mic_access_off")
            uiPhase = .idle
            return
        }

        transcript = ""
        bestLiveTranscriptForSession = ""
        lastRecordingDuration = 0
        hasLoggedFirstLiveText = false
        hasFinishedFirstLiveDecodeAttempt = false
        lastForwardedLiveText = ""
        lastForwardedLiveAt = .distantPast
        maxMicLevelDuringSession = 0
        isTooNoisy = false
        wasTooNoisy = false
        activeSessionID = UUID()
        // Ensure no stale live loop is still running before a fresh start.
        stopLiveTranscription()
        let startError: Error? = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    self.manager.stopListening()
                    try self.manager.startListening(
                        preferredLanguage: self.preferredLanguage,
                        autoStopOnSilence: false,
                        silenceDuration: 1.0,
                        silenceThreshold: 0.003
                    )
                    continuation.resume(returning: nil)
                } catch {
                    continuation.resume(returning: error)
                }
            }
        }

        if let startError {
            uiPhase = .idle
            recordingStartedAt = nil
            errorMessage = startError.localizedDescription
            return
        }

        // Keep "Starting" until sound really arrives, so nobody speaks before the microphone is on.
        guard await manager.waitForFirstAudio() else {
            uiPhase = .idle
            recordingStartedAt = nil
            errorMessage = SpeechToTextManager.STTError.audioSessionFailure.localizedDescription
            return
        }

        recordingStartedAt = Date()
        displayedRecordingSeconds = 0
        startRecordingUITimer()
        uiPhase = .recording
        startLiveTranscriptionIfNeeded()
    }

    @MainActor
    private func handleStopTapped() {
        guard !stopTapCoolingDown else { return }
        stopTapCoolingDown = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            stopTapCoolingDown = false
        }
        let currentDuration = recordingStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        if currentDuration < minimumRecordingDuration {
            return
        }
        uiPhase = .finishing
        finalizeRecordingSessionMetadata()
        guard lastRecordingDuration >= minimumRecordingDuration else {
            errorMessage = ZTAIServiceLocalizer.localized("err_recording_too_short")
            uiPhase = .idle
            return
        }
        let shouldUseLiveFinalization = isLiveTranscriptionEnabled
        Task { @MainActor in
            await stopManagerListeningAsync()
            await transcribeCurrentRecording(isLive: shouldUseLiveFinalization)
        }
    }

    @MainActor
    private func finalizeRecordingSessionMetadata() {
        stopLiveTranscription()
        if let recordingStartedAt {
            lastRecordingDuration = max(0, Date().timeIntervalSince(recordingStartedAt))
        }
        recordingStartedAt = nil
        stopRecordingUITimer()
    }

    @MainActor
    private func startRecordingUITimer() {
        stopRecordingUITimer()
        recordingUITimerTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard isListening else { return }
                    displayedRecordingSeconds += 1
                }
            }
        }
    }

    @MainActor
    private func stopRecordingUITimer() {
        recordingUITimerTask?.cancel()
        recordingUITimerTask = nil
    }

    private func stopManagerListeningAsync() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                self.manager.stopListening()
                continuation.resume()
            }
        }
    }

    /// Always ends with text or a message, never with a panel that just closes.
    @MainActor
    private func transcribeCurrentRecording(isLive: Bool) async {
        // Live dictation already shows the text, so it stays on "Wrapping up".
        if !isLive { uiPhase = .transcribing }
        defer { uiPhase = .idle }
        do {
            let result = try await transcribeWithTimeout(seconds: 90)
            let final = cleanedTranscript(result.text)
            let cleaned = final.isEmpty ? liveTranscriptFallback : final
            guard !cleaned.isEmpty else {
                if wasTooNoisy {
                    showsTooNoisyResult = true
                } else {
                    errorMessage = noSpeechMessage
                }
                return
            }
            transcript = cleaned
            bestLiveTranscriptForSession = cleaned
            onTranscriptReady?(activeSessionID, cleaned)
            onProcessingCompleted?()
        } catch {
            let message = error.localizedDescription
            let fallback = liveTranscriptFallback
            if !fallback.isEmpty {
                onTranscriptReady?(activeSessionID, fallback)
                onProcessingCompleted?()
            }
            if message.localizedCaseInsensitiveContains("no audio was captured") {
                errorMessage = "No audio was captured for this recording."
            } else if message.localizedCaseInsensitiveContains("timed out") {
                errorMessage = "Final transcription took too long. Kept the live transcript."
            } else {
                errorMessage = message
            }
        }
    }

    private var liveTranscriptFallback: String {
        cleanedTranscript(bestLiveTranscriptForSession.isEmpty ? transcript : bestLiveTranscriptForSession)
    }

    private var noSpeechMessage: String {
        ZTAIServiceLocalizer.localized(maxMicLevelDuringSession < 0.04 ? "err_no_speech_detected" : "err_no_clear_speech")
    }

    private actor TimeoutGate {
        private var didResolve = false

        func resolveIfNeeded() -> Bool {
            guard !didResolve else { return false }
            didResolve = true
            return true
        }
    }

    private func transcribeWithTimeout(seconds: UInt64) async throws -> (text: String, language: SupportedLanguage) {
        let gate = TimeoutGate()
        let timeoutError = NSError(
            domain: "SpeechToText",
            code: -1001,
            userInfo: [NSLocalizedDescriptionKey: "Final transcription timed out."]
        )

        let decodeTask = Task(priority: .userInitiated) { [manager, preferredLanguage] in
            try await manager.transcribe(preferredLanguage: preferredLanguage)
        }

        return try await withCheckedThrowingContinuation { continuation in
            Task {
                do {
                    let result = try await decodeTask.value
                    if await gate.resolveIfNeeded() {
                        continuation.resume(returning: result)
                    }
                } catch {
                    if await gate.resolveIfNeeded() {
                        continuation.resume(throwing: error)
                    }
                }
            }

            Task {
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                guard await gate.resolveIfNeeded() else { return }
                decodeTask.cancel()
                continuation.resume(throwing: timeoutError)
            }
        }
    }

    @MainActor
    private func handleManagerAutoStop() async {
        guard isListening else { return }
        uiPhase = .finishing
        finalizeRecordingSessionMetadata()
        guard lastRecordingDuration >= minimumRecordingDuration else {
            errorMessage = ZTAIServiceLocalizer.localized("err_recording_too_short")
            uiPhase = .idle
            return
        }
        await stopManagerListeningAsync()
        await transcribeCurrentRecording(isLive: isLiveTranscriptionEnabled)
    }

    @MainActor
    private func startLiveTranscriptionIfNeeded() {
        guard isLiveTranscriptionEnabled, isListening, !isTranscribing else { return }
        if liveTranscriptionTask != nil {
            stopLiveTranscription()
        }
        liveTaskGeneration += 1
        let generation = liveTaskGeneration

        liveTranscriptionTask = Task {
            await MainActor.run {
                guard generation == liveTaskGeneration else { return }
                liveTickCounter = 0
                hasFinishedFirstLiveDecodeAttempt = false
                liveRecentDecodeLatencyMs = nil
            }
            while !Task.isCancelled {
                let shouldContinue = await MainActor.run {
                    generation == liveTaskGeneration
                        && isListening
                        && isLiveTranscriptionEnabled
                        && !isTranscribing
                }
                guard shouldContinue else { break }

                let effectivePollingInterval = await MainActor.run {
                    if !hasLoggedFirstLiveText, isListening {
                        // Keep first-pass cadence responsive, but avoid busy-loop churn.
                        return UInt64(220_000_000)
                    }
                    // Back off while mostly silent to reduce battery/CPU pressure.
                    let baseInterval = micLevel < 0.05
                        ? min(UInt64(Double(livePollingIntervalNanoseconds) * 2.0), 1_600_000_000)
                        : livePollingIntervalNanoseconds
                    // Use recent decode latency as a conservative backpressure signal.
                    // This avoids issuing new work faster than the decoder can settle.
                    let decodeBackpressureInterval: UInt64
                    if let liveRecentDecodeLatencyMs {
                        decodeBackpressureInterval = UInt64(
                            min(
                                max(liveRecentDecodeLatencyMs * 1_300_000.0, 220_000_000),
                                1_400_000_000
                            )
                        )
                    } else {
                        decodeBackpressureInterval = 0
                    }
                    return max(baseInterval, decodeBackpressureInterval)
                }

                if !(await MainActor.run { hasFinishedFirstLiveDecodeAttempt }) {
                    let bufferedSeconds = manager.currentBufferedAudioSeconds()
                    if bufferedSeconds < 1.00 {
                        try? await Task.sleep(nanoseconds: effectivePollingInterval)
                        continue
                    }
                }

                do {
                    let decodeStartedAt = Date()
                    if let partial = try await manager.transcribePartialCurrentBuffer(
                        preferredLanguage: preferredLanguage,
                        maxAudioSeconds: livePartialMaxAudioSeconds,
                        minimumAudioSeconds: hasLoggedFirstLiveText
                            ? livePartialMinimumAudioSeconds
                            : max(1.00, livePartialMinimumAudioSeconds)
                    ) {
                        await MainActor.run {
                            guard generation == liveTaskGeneration,
                                  isListening,
                                  isLiveTranscriptionEnabled,
                                  !isTranscribing else {
                                return
                            }
                            liveTickCounter += 1
                            let decodeLatencyMs = Double(Int(Date().timeIntervalSince(decodeStartedAt) * 1000))
                            if let liveRecentDecodeLatencyMs {
                                self.liveRecentDecodeLatencyMs = (liveRecentDecodeLatencyMs * 0.7) + (decodeLatencyMs * 0.3)
                            } else {
                                self.liveRecentDecodeLatencyMs = decodeLatencyMs
                            }
                            let cleaned = cleanedTranscript(partial.text)
                            guard !cleaned.isEmpty else {
                                return
                            }
                            if !hasLoggedFirstLiveText, !isMeaningfulFirstLivePartial(cleaned) {
                                return
                            }
                            if !hasLoggedFirstLiveText {
                                hasLoggedFirstLiveText = true
                            }
                            transcript = cleaned
                            if cleaned.count > bestLiveTranscriptForSession.count {
                                bestLiveTranscriptForSession = cleaned
                            }
                            if isLiveTranscriptionEnabled, isListening {
                                var cleanedSegments = partial.segments.compactMap { segment -> LiveTranscriptSegment? in
                                    let cleanedSegmentText = cleanedTranscript(segment.text)
                                    guard !cleanedSegmentText.isEmpty else { return nil }
                                    return LiveTranscriptSegment(
                                        startTime: segment.startTime,
                                        endTime: segment.endTime,
                                        text: cleanedSegmentText
                                    )
                                }
                                if cleanedSegments.isEmpty {
                                    cleanedSegments = [
                                        LiveTranscriptSegment(
                                            startTime: partial.windowStartTime,
                                            endTime: partial.windowEndTime,
                                            text: cleaned
                                        )
                                    ]
                                }
                                let now = Date()
                                let minimumForwardInterval: TimeInterval = 0.35
                                guard shouldForwardLivePartial(cleaned, at: now, minimumInterval: minimumForwardInterval) else {
                                    return
                                }
                                lastForwardedLiveText = cleaned
                                lastForwardedLiveAt = now
                                onLiveTranscriptChanged?(
                                    LiveTranscriptPartial(
                                        sessionID: activeSessionID,
                                        windowStartTime: partial.windowStartTime,
                                        windowEndTime: partial.windowEndTime,
                                        segments: cleanedSegments,
                                        committedText: partial.committedText,
                                        volatileText: partial.volatileText
                                    )
                                )
                            }
                        }
                    }
                    await MainActor.run {
                        if !hasFinishedFirstLiveDecodeAttempt {
                            hasFinishedFirstLiveDecodeAttempt = true
                        }
                    }
                } catch {
                    // Ignore intermittent live decode errors; final decode still runs on stop.
                    await MainActor.run {
                        let isCancellation = (error is CancellationError)
                            || error.localizedDescription.localizedCaseInsensitiveContains("cancellationerror")
                        if !isCancellation {
                        }
                        if !hasFinishedFirstLiveDecodeAttempt {
                            hasFinishedFirstLiveDecodeAttempt = true
                        }
                    }
                }

                try? await Task.sleep(nanoseconds: effectivePollingInterval)
            }

            await MainActor.run {
                guard generation == liveTaskGeneration else { return }
                liveTranscriptionTask = nil
            }
        }
    }

    @MainActor
    private func stopLiveTranscription() {
        liveTaskGeneration += 1
        liveTranscriptionTask?.cancel()
        liveTranscriptionTask = nil
    }

    private func shouldForwardLivePartial(
        _ text: String,
        at now: Date,
        minimumInterval: TimeInterval
    ) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let previous = lastForwardedLiveText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == previous { return false }

        if !previous.isEmpty {
            let elapsed = now.timeIntervalSince(lastForwardedLiveAt)

            if elapsed < minimumInterval {
                let absoluteDelta = abs(trimmed.count - previous.count)
                if absoluteDelta < 4 {
                    return false
                }
            }
        }

        return true
    }

    private func isMeaningfulFirstLivePartial(_ text: String) -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace)
        if words.count >= 3 { return true }
        if words.count == 2 { return text.count >= 7 }
        if words.count == 1 { return text.count >= 6 && text.last.map({ ".!?".contains($0) }) == true }
        return false
    }

    private func cleanedTranscript(_ text: String) -> String {
        if invalidTranscriptMarkers.contains(where: { text.contains($0) }) {
            return ""
        }
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let withoutBlankAudio = blankAudioRegex.stringByReplacingMatches(in: text, options: [], range: fullRange, withTemplate: "")
        let rangeAfterBlank = NSRange(location: 0, length: (withoutBlankAudio as NSString).length)
        let withoutControlTokens = controlTokenRegex.stringByReplacingMatches(
            in: withoutBlankAudio,
            options: [],
            range: rangeAfterBlank,
            withTemplate: ""
        )
        let rangeAfterControlTokens = NSRange(location: 0, length: (withoutControlTokens as NSString).length)
        let withoutNonSpeechTags = nonSpeechAnnotationRegex.stringByReplacingMatches(
            in: withoutControlTokens,
            options: [],
            range: rangeAfterControlTokens,
            withTemplate: ""
        )
        let rangeAfterTags = NSRange(location: 0, length: (withoutNonSpeechTags as NSString).length)
        let withoutParentheticalNonSpeech = parentheticalNonSpeechRegex.stringByReplacingMatches(
            in: withoutNonSpeechTags,
            options: [],
            range: rangeAfterTags,
            withTemplate: ""
        )
        let rangeAfterParenthetical = NSRange(location: 0, length: (withoutParentheticalNonSpeech as NSString).length)
        let withoutDialogDash = dialogDashRegex.stringByReplacingMatches(
            in: withoutParentheticalNonSpeech,
            options: [],
            range: rangeAfterParenthetical,
            withTemplate: " "
        )
        let rangeAfterDialogDash = NSRange(location: 0, length: (withoutDialogDash as NSString).length)
        let withoutDialogChevron = dialogChevronRegex.stringByReplacingMatches(
            in: withoutDialogDash,
            options: [],
            range: rangeAfterDialogDash,
            withTemplate: " "
        )
        let rangeAfterDialogChevron = NSRange(location: 0, length: (withoutDialogChevron as NSString).length)
        let normalizedWhitespace = multiWhitespaceRegex.stringByReplacingMatches(
            in: withoutDialogChevron,
            options: [],
            range: rangeAfterDialogChevron,
            withTemplate: " "
        )
        let normalizedQuotes = normalizedWhitespace
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "ʼ", with: "'")
            .replacingOccurrences(of: "`", with: "'")
            .replacingOccurrences(of: "´", with: "'")
        guard preferredLanguage == .english else {
            return normalizedQuotes.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let rangeAfterQuoteNormalization = NSRange(location: 0, length: (normalizedQuotes as NSString).length)
        let normalizedCommonContractions = accentedNtRegex.stringByReplacingMatches(
            in: normalizedQuotes,
            options: [],
            range: rangeAfterQuoteNormalization,
            withTemplate: "$1n't"
        )
        return normalizedCommonContractions.trimmingCharacters(in: .whitespacesAndNewlines)
    }

}

private struct MicStatusOrb: View {
    let isListening: Bool
    let isTranscribing: Bool
    let level: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let clampedLevel = max(0, min(1, level))
            let energy = pow(clampedLevel, 0.7)
            let speakingActive = isListening && clampedLevel > 0.08
            let time = context.date.timeIntervalSinceReferenceDate
            let cycle = 1.35
            let reactiveBoost = speakingActive ? (0.22 + (energy * 0.8)) : 0
            let coreColor: Color = isListening ? .red : Color(.tertiarySystemFill)
            let iconColor: Color = isListening ? .white : .secondary
            let coreSize: CGFloat = isListening ? 25 : 40
            let orbSize: CGFloat = isListening ? 50 : 52
            let baseRingSize: CGFloat = coreSize + 2

            ZStack {
                if speakingActive {
                    ForEach(0..<3, id: \.self) { index in
                        let shifted = (time + (Double(index) * (cycle / 3.0))).truncatingRemainder(dividingBy: cycle)
                        let progress = shifted / cycle
                        let scale = 1.0 + (progress * (0.65 + (reactiveBoost * 0.35)))
                        let alpha = max(0, (1.0 - progress)) * (0.34 - (Double(index) * 0.08))

                        Circle()
                            .stroke(Color.red.opacity(alpha), lineWidth: 1.6 - (CGFloat(index) * 0.25))
                            .frame(width: baseRingSize, height: baseRingSize)
                            .scaleEffect(scale)
                            .blur(radius: 0.1 + (CGFloat(index) * 0.18))
                    }
                }

                if isListening {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color.red.opacity(0.26),
                                    Color.red.opacity(0.08),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 2,
                                endRadius: 24
                            )
                        )
                        .frame(width: coreSize + 18, height: coreSize + 18)
                }

                Circle()
                    .fill(coreColor)
                    .frame(width: coreSize, height: coreSize)

                Image(systemName: isTranscribing ? "waveform" : "mic.fill")
                    .font(.system(size: isListening ? 14 : 17, weight: .bold))
                    .foregroundStyle(iconColor)
            }
            .frame(width: orbSize, height: orbSize)
        }
        .frame(width: isListening ? 46 : 52, height: isListening ? 46 : 52)
        .animation(.easeOut(duration: 0.14), value: isListening)
        .animation(.easeInOut(duration: 0.16), value: isTranscribing)
    }
}

private struct ListeningWaveformView: View {
    let isListening: Bool
    let isTranscribing: Bool
    let level: CGFloat
    let recordingColor: Color

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let width = max(proxy.size.width, 1)
                let barWidth: CGFloat = 3.5
                let spacing: CGFloat = 2.5
                let barCount = max(Int((width + spacing) / (barWidth + spacing)), 16)

                let time = context.date.timeIntervalSinceReferenceDate
                let activeLevel = max(0, min(1, level))
                let speakingLevel = max(0, (activeLevel - 0.08) / 0.92)
                HStack(alignment: .center, spacing: spacing) {
                    ForEach(0..<barCount, id: \.self) { index in
                        let phase = time * 7 + Double(index) * 0.65
                        let pulse = (sin(phase) + 1) * 0.5
                        let envelope = (sin((Double(index) * 0.9) + (time * 2.2)) + 1) * 0.5
                        let speakingBase = 0.72 + (pulse * 0.62) + (envelope * 0.38)
                let speakingBoost = isListening ? Double(speakingLevel) * speakingBase : 0
                let processingBoost = isTranscribing ? (0.18 + 0.2 * pulse) : 0
                let boost = speakingBoost + processingBoost
                let barHeight = min(24, 6 + (boost * 16))
                let neutralOpacity = isTranscribing ? (0.25 + (0.2 * pulse)) : 0.3
                let barColor = isListening
                    ? recordingColor
                    : (isTranscribing
                        ? Color.secondary.opacity(0.22 + (0.14 * pulse))
                        : Color.secondary.opacity(neutralOpacity))

                        Capsule()
                            .fill(barColor)
                            .frame(width: barWidth, height: barHeight)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 30)
                .clipped()
            }
        }
        .frame(height: 30)
    }
}

#Preview {
    RecordScreen()
}
