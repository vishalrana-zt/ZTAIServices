import Foundation
import SwiftUI
import UIKit
import ZTAIServices
import Combine

// MARK: - Candidate model

/// A close-but-not-exact alternative for an ambiguous option-field match, offered as a
/// quick "did you mean" pick in review instead of forcing a re-record. `id` is the value
/// that would actually be written to the field if chosen (matching the field's own
/// storage format); `label` is what's shown to the user.
public struct ZTAutofillAlternative: Identifiable, Equatable {
    public let id: String
    public let label: String

    public init(value: String, label: String) {
        self.id = value
        self.label = label
    }
}

public struct ZTAutofillCandidate: Identifiable {
    public let id: String
    public let label: String
    public var value: String
    public let needsCheck: Bool
    public var isSelected: Bool
    /// Human-readable text for the review row, when it differs from `value` — e.g. a
    /// caller whose `value` is an internal storage format (a JSON-encoded multi-select
    /// dict, an option's raw key rather than its display label) sets this to what should
    /// actually be shown to the user. Defaults to nil, in which case review falls back to
    /// showing `value` directly (existing behavior, unchanged for callers that don't set it).
    public var displayValue: String?
    /// The full ranked set of close options (current pick included) for an option-based
    /// field whose extracted answer wasn't a clean exact match — shown as a "did you mean"
    /// chip picker in review; tapping one calls `selectAlternative`. One of these should
    /// always equal `(value, displayValue)` — whichever is currently selected. Nil/empty
    /// for a plain text field or a confident exact match (existing plain-text review row,
    /// unchanged for callers that don't set this).
    public var alternatives: [ZTAutofillAlternative]?
    /// What the field holds now, as the form shows it, when filling would replace it with
    /// something different — shown in review as "Replaces: …". Nil for an empty field.
    public var previousDisplayValue: String?
    /// The field already holds this exact value: the row is left out of review (nothing to
    /// change) and only counted, so the sheet shows what would actually change.
    public var matchesCurrentValue: Bool
    /// A caller-written caution shown under the row, e.g. what else a change clears.
    public var warning: String?

    public init(id: String, label: String, value: String, needsCheck: Bool = false, isSelected: Bool = true, displayValue: String? = nil, alternatives: [ZTAutofillAlternative]? = nil, previousDisplayValue: String? = nil, matchesCurrentValue: Bool = false, warning: String? = nil) {
        self.id = id
        self.label = label
        self.value = value
        self.needsCheck = needsCheck
        self.isSelected = isSelected
        self.displayValue = displayValue
        self.alternatives = alternatives
        self.previousDisplayValue = previousDisplayValue
        self.matchesCurrentValue = matchesCurrentValue
        self.warning = warning
    }
}

public enum ZTAutofillImageSource { case camera, library }

// MARK: - Coordinator

@MainActor
public final class ZTFormAutofillCoordinator: ObservableObject {

    public enum Step: Equatable {
        case idle, picking, scanningPhoto, listening, extracting, review, applied, error(String)

        public static func == (lhs: Step, rhs: Step) -> Bool {
            switch (lhs, rhs) {
            case (.idle, .idle), (.picking, .picking), (.scanningPhoto, .scanningPhoto),
                 (.listening, .listening), (.extracting, .extracting),
                 (.review, .review), (.applied, .applied): return true
            case (.error(let a), .error(let b)): return a == b
            default: return false
            }
        }
    }

    @Published public private(set) var step: Step = .idle {
        didSet {
            guard CloudAPIConfiguration.isLoggingEnabled else { return }
            ZTAutofillLogBuffer.log("[AUTOFILL] step \(Self.describe(oldValue)) -> \(Self.describe(step))")
            if case .review = step { logReviewSnapshot() }
        }
    }

    /// What the review sheet is about to show, row by row.
    private func logReviewSnapshot() {
        let rows = candidates.map { c -> String in
            let shown = c.displayValue ?? c.value
            let replaces = c.previousDisplayValue.map { " | replaces=\"\($0)\"" } ?? ""
            return "  - \(c.label) = \"\(shown)\" | ticked=\(c.isSelected) | check=\(c.needsCheck) | choices=\(c.alternatives?.count ?? 0)\(replaces)"
        }
        ZTAutofillLogBuffer.log("[AUTOFILL] review shown: \(candidates.count) row(s), \(unchangedCount) already match\n" + rows.joined(separator: "\n"))
    }

    private static func describe(_ step: Step) -> String {
        if case .error(let message) = step { return "error(\(message))" }
        return String(describing: step)
    }
    @Published public var isSheetPresented = false {
        // The recording flag can't outlive the sheet, however the sheet was closed.
        didSet { if !isSheetPresented { isSpeechSheetShowing = false } }
    }
    @Published public private(set) var candidates: [ZTAutofillCandidate] = []
    /// Details found that the form already holds, left out of `candidates`.
    @Published public private(set) var unchangedCount = 0
    @Published public private(set) var sourceLabel = ""
    @Published public private(set) var liveTranscript = ""
    /// True when the captured text was longer than the model is given (see
    /// `structuredInputLimits`), so the review sheet can tell the user the tail was not read.
    @Published public private(set) var inputWasTruncated = false
    /// Whether the input being reviewed came from dictation (vs a photo), so notices can say
    /// "dictate the rest" / "from what you said" or "scan the rest" / "from the photo".
    @Published public private(set) var inputWasSpeech = false
    @Published public private(set) var selectedImage: UIImage? = nil
    @Published public private(set) var ocrText: String = ""
    @Published public private(set) var previewCandidates: [ZTAutofillCandidate] = []
    @Published public var activeModelBadge: ZTAIModelBadgeKind? = nil
    @Published public var feedbackToastState: ZTAIToastState?
    /// What the post-fill toast shows: "N fields filled" (with Undo when the screen can restore the
    /// form) or, after Undo, "Autofill undone". Nil when no toast is up.
    @Published public private(set) var appliedToastKind: ZTAutofillAppliedToastKind?
    /// When true, perspective correction is applied before OCR and the camera shows a
    /// framing guide overlay. Only relevant for fireEquipment document type. Default: false.
    @Published public var tagScanModeEnabled: Bool = false

    /// True when this coordinator supports tag-scan mode (fire equipment and inspection assets —
    /// both read fire inspection tags).
    public var supportsTagScan: Bool { documentType == .fireEquipment || documentType == .inspectAsset }

    public var onApply: (([ZTAutofillCandidate]) -> Void)?
    public var onUndo: (() -> Void)?
    public var onAnalyticsEvent: ((String, [String: Any]) -> Void)?

    /// Called once per voice autofill attempt, after extraction finishes (or fails), with what was
    /// spoken and how it went: transcript, language, document type, outcome, labels the model
    /// answered, duration. Kept apart from `onAnalyticsEvent` on purpose, because hosts forward
    /// that one to analytics and a transcript must not go there. Speech input only; the host adds
    /// its screen name.
    public var onSpeechLog: (([String: Any]) -> Void)?

    // Telemetry for the current speech attempt, reported through `onSpeechLog`.
    private var lastSTTSeconds: Double?
    private var lastProviderName: String?
    private var lastExtractSeconds: Double?
    private var lastAttemptCount = 0
    private var speechChangedCount = 0

    /// Extra context threaded into the extraction prompt's `<context>` block for the
    /// SPEECH path (`selectSpeak`/`stopListening` and `handleSpokenText`). The OCR/photo
    /// path builds its own supplemental context internally and ignores this property —
    /// except for `.inspectAsset`, whose field list is needed for photos too (it is sent
    /// ahead of any tag-scan punch context).
    /// Callers with a runtime-defined field set (e.g. FPForm's `.fpFormSection`) set this
    /// before starting a capture, describing the labels/options currently in scope; nil by
    /// default, so existing Customer/Asset/Equipment callers are unaffected.
    public var supplementalFieldContext: String?

    /// When false, the picker step (`ZTFormAutofillBottomPanel.pickerView`) hides the
    /// Camera/Photo Library option and shows only "Speak" — for callers with no photo/OCR
    /// path at all (e.g. FPForm section autofill). Default true preserves the existing
    /// Customer/Asset/Equipment picker exactly as-is.
    @Published public var allowsPhotoCapture: Bool = true

    /// Overrides the picker's speech-only description text (shown when
    /// `allowsPhotoCapture == false`) — the shared "Describe this section out loud..."
    /// wording is wrong for a caller whose scope isn't a "section" (e.g. FPForm's row/table
    /// autofill, where it should say "row"/"columns"). Defaults to nil, which keeps the
    /// existing shared wording.
    @Published public var speechOnlyPickerDescription: String?

    /// When true (FPForm section/row autofill), the screen behind the sheet can be scrolled
    /// ONLY while the recording controls are up — the picker, dim and white panel step aside
    /// then. At every other step the screen behind stays blocked. Off by default:
    /// Customer/Asset/Equipment keep the dimmed, fully blocked background throughout.
    @Published public var allowsBackgroundScroll: Bool = false

    /// Words the speech recognizer should expect while recording (a form's field and option
    /// names). Empty by default, so Customer/Asset/Equipment record exactly as before.
    public var speechVocabulary: [String] = []

    /// Height of the speech-only sheet (the picker panel, which the recording controls also
    /// occupy).
    public static var speechOnlyPanelHeight: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 240 : 290
    }

    /// True while the recording screen is up. With `allowsBackgroundScroll` the sheet then
    /// shows only the recording controls (no picker, dim, or white panel), so the caller's
    /// screen stays visible behind it.
    @Published public internal(set) var isSpeechSheetShowing: Bool = false

    /// When both are set, the picker header shows an info icon that opens a short toast
    /// listing what this autofill covers (e.g. which field types voice autofill fills). Nil
    /// keeps the picker exactly as it is for Customer/Asset/Equipment.
    @Published public var pickerInfoTitle: String?
    @Published public var pickerInfoMessage: String?

    private let documentType: StructuredDocumentType
    private let fieldMapper: @Sendable (String) -> [ZTAutofillCandidate]
    private let ocrEngine = ImageOCREngine()
    private let textAIService = TextAIService()
    private let speechBridge = SpeechToTextFlowBridge()
    private var extractionTask: Task<Void, Never>?
    private var feedbackDismissTask: Task<Void, Never>?
    private var lastEmptyCandidateReason: String?
    public init(
        documentType: StructuredDocumentType = .customer,
        fieldMapper: @escaping @Sendable (String) -> [ZTAutofillCandidate],
        onApply: (([ZTAutofillCandidate]) -> Void)? = nil,
        onUndo: (() -> Void)? = nil
    ) {
        self.documentType = documentType
        self.fieldMapper = fieldMapper
        self.onApply = onApply
        self.onUndo = onUndo
    }

    // MARK: - Public actions

    /// Localized hint shown in the camera framing overlay when tag scan mode is active.
    public var cameraGuidanceHint: String {
        switch documentType {
        case .fireEquipment, .inspectAsset:
            return Self.localizedLabel("lbl_camera_guide_fire_tag",      fallback: "Fill frame with tag")
        case .customer:
            return Self.localizedLabel("lbl_camera_guide_business_card", fallback: "Fill frame with card")
        case .bill, .fpFormSection:
            return Self.localizedLabel("lbl_camera_guide_document",      fallback: "Fill frame with document")
        }
    }

    /// Hint always shown on the camera overlay — message depends on document type and scan mode.
    /// Never nil: the camera frame overlay is shown for every scan to guide the user.
    public var cameraHint: String {
        switch documentType {
        case .customer:
            return Self.localizedLabel("lbl_camera_guide_business_card", fallback: "Fill frame with card")
        case .bill, .fpFormSection:
            return Self.localizedLabel("lbl_camera_guide_document", fallback: "Fill frame with document")
        case .fireEquipment, .inspectAsset:
            if tagScanModeEnabled {
                return Self.localizedLabel("lbl_camera_guide_fire_tag", fallback: "Fill frame with tag")
            } else {
                return Self.localizedLabel("lbl_camera_guide_fire_nameplate", fallback: "Fill frame with equipment nameplate")
            }
        }
    }

    /// Localized subtitle shown under the photo action in the picker. Varies by document type.
    public var photoActionSubtitle: String {
        switch documentType {
        case .fireEquipment, .inspectAsset:
            return Self.localizedLabel("lbl_autofill_scan_photo_subtitle_fire_equipment", fallback: "Fire inspection tag, equipment label, or nameplate")
        case .customer:
            return Self.localizedLabel("lbl_autofill_scan_photo_subtitle_customer", fallback: "Business card, work order, or label")
        case .bill, .fpFormSection:
            return Self.localizedLabel("lbl_autofill_scan_photo_subtitle_bill", fallback: "Invoice, work order, or receipt")
        }
    }

    public func openSheet(preferCloudForStructuredExtraction: Bool = false) {
        CloudAPIConfiguration.preferCloudForStructuredExtraction = preferCloudForStructuredExtraction
        clearFeedbackToast()
        isSpeechSheetShowing = false
        candidates = []
        unchangedCount = 0
        previewCandidates = []
        liveTranscript = ""
        sourceLabel = ""
        selectedImage = nil
        ocrText = ""
        activeModelBadge = nil
        step = .picking
        isSheetPresented = true
    }

    public func dismiss() {
        if CloudAPIConfiguration.isLoggingEnabled {
            ZTAutofillLogBuffer.log("[AUTOFILL] dismissed at step \(Self.describe(step))")
        }
        extractionTask?.cancel()
        extractionTask = nil
        speechBridge.cancel()
        isSheetPresented = false
        isSpeechSheetShowing = false
        candidates = []
        unchangedCount = 0
        previewCandidates = []
        liveTranscript = ""
        sourceLabel = ""
        selectedImage = nil
        ocrText = ""
        activeModelBadge = nil
        clearFeedbackToast()
        step = .idle
    }

    public func handleSelectedImage(_ image: UIImage, source: ZTAutofillImageSource = .library) {
        selectedImage = image
        ocrText = ""
        activeModelBadge = .appleVisionOCR
        extractionTask?.cancel()
        sourceLabel = Self.localizedLabel("lbl_autofill_source_photo", fallback: "Read from the photo.")
        step = .scanningPhoto
        extractionTask = Task { [weak self] in
            guard let self else { return }
            do {
                #if DEBUG
                let ocrStart = Date()
                #endif
                let text: String
                let supplementalContext: String?
                if self.documentType == .fireEquipment || self.documentType == .inspectAsset {
                    let workImage: UIImage
                    // Perspective correction only applies to camera shots (angled captures).
                    // Library photos are already composed by the user — skip the correction.
                    if self.tagScanModeEnabled && source == .camera {
                        #if DEBUG
                        let perspStart = Date()
                        #endif
                        workImage = await self.ocrEngine.perspectiveCorrected(image)
                        #if DEBUG
                        if CloudAPIConfiguration.isLoggingEnabled {
                            ZTAutofillLogBuffer.log("[AUTOFILL_TIMING] PerspectiveCorrection: \(String(format: "%.2f", Date().timeIntervalSince(perspStart)))s input=\(Int(image.size.width))x\(Int(image.size.height)) output=\(Int(workImage.size.width))x\(Int(workImage.size.height))")
                        }
                        #endif
                    } else {
                        workImage = image
                    }
                    let ocrResult = try await self.ocrEngine.recognizeDetailedText(in: workImage, languageHints: [])
                    text = ocrResult.fullText

                    // Punch-hole detection and visual-selection context are only meaningful
                    // when tag-scan mode is on — the user has confirmed they're scanning
                    // an inspection tag with a hole-punch date/type grid. For regular
                    // equipment photos (labels, nameplates) the pixel analysis produces
                    // unreliable results and the supplemental context is omitted.
                    if self.tagScanModeEnabled {
                        #if DEBUG
                        let punchStart = Date()
                        #endif
                        let punchDetections = await Task.detached(priority: .userInitiated) {
                            PunchHoleDetector().detectSelections(in: workImage, ocrResult: ocrResult)
                        }.value
                        #if DEBUG
                        if CloudAPIConfiguration.isLoggingEnabled {
                            ZTAutofillLogBuffer.log("[AUTOFILL_TIMING] PunchDetection: \(String(format: "%.2f", Date().timeIntervalSince(punchStart)))s, selections=\(punchDetections.count)")
                            let allSelected = punchDetections.filter { $0.selected }
                            let gridSelected = allSelected.filter { $0.strategy == .gridCell }
                            let optionSelected = allSelected.filter { $0.strategy == .optionList }
                            ZTAutofillLogBuffer.log("[AUTOFILL_PUNCH] selected=\(allSelected.count)/\(punchDetections.count) gridCell=[\(gridSelected.map { "\($0.lineText)@\(String(format: "%.2f", $0.confidence))" }.joined(separator: ", "))] optionList=[\(optionSelected.map { $0.lineText }.joined(separator: ", "))]")
                            ZTAutofillLogBuffer.log("[AUTOFILL_OCR] lines=\(ocrResult.lines.count) text=\(text.prefix(800).replacingOccurrences(of: "\n", with: " | "))")
                        }
                        #endif
                        let supplementalCtx = self.buildStructuredOCRContext(punchDetections: punchDetections)
                        #if DEBUG
                        if CloudAPIConfiguration.isLoggingEnabled {
                            ZTAutofillLogBuffer.log("[AUTOFILL_PUNCH] supplementalContext=\(supplementalCtx ?? "nil")")
                        }
                        #endif
                        supplementalContext = supplementalCtx
                    } else {
                        #if DEBUG
                        if CloudAPIConfiguration.isLoggingEnabled {
                            ZTAutofillLogBuffer.log("[AUTOFILL_OCR] lines=\(ocrResult.lines.count) text=\(text.prefix(800).replacingOccurrences(of: "\n", with: " | "))")
                        }
                        #endif
                        supplementalContext = nil
                    }
                } else {
                    text = try await self.ocrEngine.recognizeText(in: image, languageHints: [])
                    supplementalContext = nil
                    #if DEBUG
                    if CloudAPIConfiguration.isLoggingEnabled {
                        let lineCount = text.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
                        ZTAutofillLogBuffer.log("[AUTOFILL_OCR] docType=\(self.documentType.rawValue) lines=\(lineCount) text=\(text.prefix(800).replacingOccurrences(of: "\n", with: " | "))")
                    }
                    #endif
                }
                #if DEBUG
                if CloudAPIConfiguration.isLoggingEnabled {
                    ZTAutofillLogBuffer.log("[AUTOFILL_TIMING] OCR: \(String(format: "%.2f", Date().timeIntervalSince(ocrStart)))s")
                }
                #endif
                if Task.isCancelled { return }
                await MainActor.run {
                    self.ocrText = text
                    self.previewCandidates = self.mapNonEmptyCandidates(from: text, fallbackText: text)
                }
                if Task.isCancelled { return }
                let photoContext = await MainActor.run { self.photoSupplementalContext(punchContext: supplementalContext) }
                await self.runExtraction(from: text, supplementalContext: photoContext)
            } catch {
                if Task.isCancelled { return }
                let msg = (error as? ImageOCRError)?.localizedDescription ?? error.localizedDescription
                step = .error(msg)
            }
        }
    }

    public func selectSpeak() {
        extractionTask?.cancel()
        activeModelBadge = .appleSpeechAnalyzer
        sourceLabel = Self.localizedLabel("lbl_autofill_source_voice", fallback: "Heard from your dictation.")
        liveTranscript = ""
        previewCandidates = []
        step = .listening

        speechBridge.onPartialText = { [weak self] partial in
            self?.liveTranscript = partial
        }

        Task { [weak self] in
            guard let self else { return }
            let ok = await self.speechBridge.requestPermissionAndPrepare()
            guard ok else {
                step = .error("Microphone permission is required to use voice input.")
                return
            }
            do {
                try await self.speechBridge.start(configuration: .init(preferredLanguage: self.resolvedLanguage(), mode: .postRecording))
            } catch {
                step = .error(error.localizedDescription)
            }
        }
    }

    public func stopListening() {
        step = .extracting
        extractionTask?.cancel()
        let fallback = liveTranscript
        extractionTask = Task { [weak self] in
            guard let self else { return }
            var text = fallback
            let sttStart = Date()
            defer { self.lastSTTSeconds = (Date().timeIntervalSince(sttStart) * 100).rounded() / 100 }
            if let final = try? await self.speechBridge.stop(),
               !final.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                text = final
            }
            await self.runExtraction(from: text, supplementalContext: self.supplementalFieldContext, isSpeechInput: true)
        }
    }

    public func preferredLanguageForSpeechSheet() -> SupportedLanguage {
        resolvedLanguage()
    }

    public func handleSpokenText(_ text: String) {
        lastSTTSeconds = nil
        extractionTask?.cancel()
        speechBridge.cancel()
        sourceLabel = Self.localizedLabel("lbl_autofill_source_voice", fallback: "Heard from your dictation.")
        activeModelBadge = .appleSpeechAnalyzer
        liveTranscript = text
        previewCandidates = mapNonEmptyCandidates(from: text, fallbackText: text)
        extractionTask = Task { [weak self] in
            guard let self else { return }
            await self.runExtraction(from: text, supplementalContext: self.supplementalFieldContext, isSpeechInput: true)
        }
    }

    public func toggleCandidate(id: String) {
        guard let idx = candidates.firstIndex(where: { $0.id == id }) else { return }
        candidates[idx].isSelected.toggle()
        ZTAutofillLogBuffer.log("[AUTOFILL] review: \(candidates[idx].label) \(candidates[idx].isSelected ? "ticked" : "unticked")")
    }

    /// Switches a candidate to one of its `alternatives` — the "did you mean" picker in
    /// review calls this when the user taps a different option than the initial guess.
    public func selectAlternative(candidateId: String, alternative: ZTAutofillAlternative) {
        guard let idx = candidates.firstIndex(where: { $0.id == candidateId }) else { return }
        candidates[idx].value = alternative.id
        candidates[idx].displayValue = alternative.label
        candidates[idx].isSelected = true
        speechChangedCount += 1
        ZTAutofillLogBuffer.log("[AUTOFILL] review: \(candidates[idx].label) changed to \"\(alternative.label)\"")
    }

    public func applySelected() {
        let selected = candidates.filter { $0.isSelected }
        if CloudAPIConfiguration.isLoggingEnabled {
            let declined = candidates.filter { !$0.isSelected }.map { $0.label }
            ZTAutofillLogBuffer.log("[AUTOFILL] review: applied \(selected.count) of \(candidates.count) | declined \(declined)")
        }
        if inputWasSpeech, let onSpeechLog {
            onSpeechLog([
                "event": "autofill_applied",
                "documentType": documentType.rawValue,
                "language": resolvedLanguage().rawValue,
                "outcome": "applied",
                "suggestedCount": candidates.count,
                "appliedCount": selected.count,
                "declinedLabels": candidates.filter { !$0.isSelected }.map { $0.label }.joined(separator: " | "),
                "changedCount": speechChangedCount
            ])
        }
        onApply?(selected)
        candidates = []
        unchangedCount = 0
        previewCandidates = []
        selectedImage = nil
        ocrText = ""
        liveTranscript = ""
        sourceLabel = ""
        activeModelBadge = nil
        step = .idle
        isSheetPresented = false
        presentFeedbackToast(action: "autofill", filledCount: selected.count)
    }

    /// Puts the form back as it was before the last Fill (the screen's `onUndo` does the restoring),
    /// then briefly shows "Autofill undone". Does nothing once the toast is gone or without `onUndo`.
    public func undoLastApply() {
        guard case .filled(let count, true)? = appliedToastKind, let onUndo else { return }
        ZTAutofillLogBuffer.log("[AUTOFILL] undo: restored the form after \(count) filled field(s)")
        onUndo()
        onAnalyticsEvent?(ZTAIAnalyticsEvent.autofillUndone.rawValue, ["candidateCount": count])
        clearFeedbackToast()
        // Screens show the toast area while feedbackToastState is set, so keep one up (no thumbs)
        // for the "Autofill undone" message too.
        feedbackToastState = ZTAIToastState(
            title: Self.localizedLabel("lbl_autofill_form_restored", fallback: "Autofill undone"),
            badge: nil, style: .success, feedbackAction: nil)
        appliedToastKind = .restored
        feedbackDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.feedbackToastState = nil
                self?.appliedToastKind = nil
            }
        }
    }

    public func retryFromPicker() {
        extractionTask?.cancel()
        extractionTask = nil
        speechBridge.cancel()
        candidates = []
        unchangedCount = 0
        liveTranscript = ""
        previewCandidates = []
        sourceLabel = ""
        selectedImage = nil
        ocrText = ""
        activeModelBadge = nil
        clearFeedbackToast()
        step = .picking
    }

    // MARK: - Private

    private func runExtraction(from text: String, supplementalContext: String? = nil, isSpeechInput: Bool = false) async {
        step = .extracting
        lastEmptyCandidateReason = nil
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let speechLogStart = Date()
        lastProviderName = nil
        lastExtractSeconds = nil
        lastAttemptCount = 0
        speechChangedCount = 0
        func logSpeech(_ outcome: String, answered: [String] = [], error: String? = nil) {
            guard isSpeechInput, let onSpeechLog else { return }
            var info: [String: Any] = [
                "transcript": trimmed,
                "transcriptChars": trimmed.count,
                "language": resolvedLanguage().rawValue,
                "documentType": documentType.rawValue,
                "answeredCount": answered.count,
                "answeredLabels": answered.joined(separator: " | "),
                "durationSeconds": (Date().timeIntervalSince(speechLogStart) * 100).rounded() / 100,
                "outcome": outcome
            ]
            if let lastSTTSeconds { info["sttSeconds"] = lastSTTSeconds }
            if let lastProviderName { info["provider"] = lastProviderName }
            if let lastExtractSeconds { info["extractSeconds"] = lastExtractSeconds }
            if lastAttemptCount > 0 { info["attempts"] = lastAttemptCount }
            if outcome == "no_text" { info["reason"] = "empty_transcript" }
            if outcome == "no_fields_found" { info["reason"] = "no_matching_field" }
            if let error, !error.isEmpty { info["error"] = error }
            onSpeechLog(info)
        }
        ZTAutofillLogBuffer.log("[AUTOFILL] extraction input: source=\(isSpeechInput ? "speech" : "photo") chars=\(trimmed.count) text=\"\(trimmed)\"")
        inputWasTruncated = structuredInputExceedsLimits(trimmed, documentType: documentType, inputSource: isSpeechInput ? .speech : .ocr)
        inputWasSpeech = isSpeechInput
        previewCandidates = mapNonEmptyCandidates(from: trimmed, fallbackText: trimmed)
        // Punctuation-only transcripts (e.g. ".") carry nothing to extract: skip the AI call.
        guard trimmed.contains(where: { $0.isLetter || $0.isNumber }) else {
            logSpeech("no_text")
            step = .error("No text was captured. Please try again.")
            return
        }

        do {
            #if DEBUG
            let extractStart = Date()
            #endif
            let nonEmpty = try await extractCandidates(from: trimmed, supplementalContext: supplementalContext, isSpeechInput: isSpeechInput, allowsRetry: true, attempt: 1)
            #if DEBUG
            if CloudAPIConfiguration.isLoggingEnabled {
                ZTAutofillLogBuffer.log("[AUTOFILL_TIMING] Extraction: \(String(format: "%.2f", Date().timeIntervalSince(extractStart)))s, \(nonEmpty.count) candidates")
            }
            #endif
            if Task.isCancelled { return }

            let changed = nonEmpty.filter { !$0.matchesCurrentValue }
            if nonEmpty.isEmpty {
                logSpeech("no_fields_found")
                step = .error(emptyCandidateMessage())
            } else if changed.isEmpty {
                logSpeech("all_match", answered: nonEmpty.map { $0.label })
                step = .error(Self.localizedLabel(
                    "err_autofill_all_match",
                    fallback: "Everything found already matches the form. Nothing to fill."
                ))
            } else {
                logSpeech("review", answered: changed.map { $0.label })
                unchangedCount = nonEmpty.count - changed.count
                candidates = changed
                previewCandidates = changed
                step = .review
            }
        } catch {
            if Task.isCancelled { return }
            if isOffline(error) {
                logSpeech("offline", error: error.localizedDescription)
                let changedPreview = previewCandidates.filter { !$0.matchesCurrentValue }
                if !changedPreview.isEmpty {
                    unchangedCount = previewCandidates.count - changedPreview.count
                    candidates = changedPreview
                    step = .review
                } else {
                    step = .error(Self.localizedLabel(
                        "err_autofill_no_internet",
                        fallback: "No internet connection. Connect to the internet and try again."
                    ))
                }
                return
            }

            if let reason = lastEmptyCandidateReason, !reason.isEmpty {
                logSpeech("no_fields_found", error: reason)
                step = .error(emptyCandidateMessage())
                return
            }

            let msg = (error as? TextAIError)?.localizedDescription ?? error.localizedDescription
            logSpeech("error", error: msg)
            step = .error(msg)
        }
    }

    private func extractCandidates(from text: String, supplementalContext: String?, isSpeechInput: Bool, allowsRetry: Bool, attempt: Int) async throws -> [ZTAutofillCandidate] {
        if CloudAPIConfiguration.preferCloudForStructuredExtraction {
            activeModelBadge = nil
        } else if ZTAIModelBadgeKind.isAppleFoundationModelsAvailable {
            activeModelBadge = .appleFoundationModels
        } else {
            activeModelBadge = nil
        }
        #if DEBUG
        let requestStart = Date()
        #endif
        ZTAutofillLogBuffer.log("[AUTOFILL] extraction request: attempt=\(attempt) doc=\(documentType.rawValue) source=\(isSpeechInput ? "speech" : "ocr") context_chars=\(supplementalContext?.count ?? 0) language=\(resolvedLanguage().rawValue)")
        let attemptStart = Date()
        lastAttemptCount = attempt
        let result: TextAIExecutionResult
        do {
            result = try await textAIService.structuredExtract(
            text: text,
            preferredLanguage: resolvedLanguage(),
            documentType: documentType,
            supplementalContext: supplementalContext,
            isSpeechInput: isSpeechInput
            )
        } catch {
            lastExtractSeconds = (Date().timeIntervalSince(attemptStart) * 100).rounded() / 100
            throw error
        }
        lastProviderName = result.provider.rawValue
        lastExtractSeconds = (Date().timeIntervalSince(attemptStart) * 100).rounded() / 100
        #if DEBUG
        if CloudAPIConfiguration.isLoggingEnabled {
            ZTAutofillLogBuffer.log("[AUTOFILL_TIMING] structuredExtract attempt=\(attempt) provider=\(result.provider.rawValue) duration=\(String(format: "%.2f", Date().timeIntervalSince(requestStart)))s")
        }
        #endif
        activeModelBadge = ZTAIModelBadgeKind(provider: result.provider)
        if Task.isCancelled { return [] }

        var nonEmpty = mapNonEmptyCandidates(from: result.outputText, fallbackText: text)
        if documentType == .customer {
            nonEmpty = Self.restoringFullPhoneNumbers(in: nonEmpty, source: text)
        }
        if nonEmpty.isEmpty {
            lastEmptyCandidateReason = buildEmptyCandidateReason(from: result.outputText)
        } else {
            lastEmptyCandidateReason = nil
        }
        #if DEBUG
        if CloudAPIConfiguration.isLoggingEnabled {
            ZTAutofillLogBuffer.log("[AUTOFILL] provider=\(result.provider.rawValue) candidates=\(nonEmpty.count) output=\(result.outputText)")
            if let lastEmptyCandidateReason {
                ZTAutofillLogBuffer.log("[AUTOFILL] emptyCandidateReason=\(lastEmptyCandidateReason)")
            }
        }
        #endif

        // Structured extraction can occasionally return an unmappable payload on the first attempt.
        // Retry once automatically before surfacing an error state to the user.
        if nonEmpty.isEmpty, allowsRetry {
            #if DEBUG
            if CloudAPIConfiguration.isLoggingEnabled {
                ZTAutofillLogBuffer.log("[AUTOFILL_TIMING] structuredExtract retry triggered after attempt=\(attempt) dueTo=empty_candidates")
            }
            #endif
            if Task.isCancelled { return [] }
            return try await extractCandidates(from: text, supplementalContext: supplementalContext, isSpeechInput: isSpeechInput, allowsRetry: false, attempt: attempt + 1)
        }

        return nonEmpty
    }


    /// The model sometimes drops a phone's area or country code ("(702) 555-0148" -> "555-0148").
    /// When a phone-like value is the tail of a longer number in the source text, use the number
    /// as written there instead. Numbers don't run across line breaks.
    static func restoringFullPhoneNumbers(in candidates: [ZTAutofillCandidate], source: String) -> [ZTAutofillCandidate] {
        let phoneCharacters = CharacterSet(charactersIn: "0123456789 ()-+.")
        guard let regex = try? NSRegularExpression(pattern: #"\+?\(?\d[\d ().-]{5,}\d"#) else { return candidates }
        let sourceNumbers = regex.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap {
            Range($0.range, in: source).map { String(source[$0]).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return candidates.map { candidate in
            let value = candidate.value.trimmingCharacters(in: .whitespacesAndNewlines)
            let digits = value.filter(\.isNumber)
            guard digits.count >= 7, value.unicodeScalars.allSatisfy(phoneCharacters.contains) else { return candidate }
            guard let full = sourceNumbers.first(where: {
                let sourceDigits = $0.filter(\.isNumber)
                return sourceDigits.count > digits.count && sourceDigits.count <= 15 && sourceDigits.hasSuffix(digits)
            }) else { return candidate }
            var restored = candidate
            restored.value = full
            if restored.displayValue == candidate.value { restored.displayValue = full }
            return restored
        }
    }

    private func mapNonEmptyCandidates(from extractedText: String, fallbackText: String) -> [ZTAutofillCandidate] {
        var mapped = fieldMapper(extractedText)
        var nonEmpty = mapped.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        // Fallback to raw OCR/transcript text if structured output could not be mapped,
        // or if fire-equipment output only produced a generic note.
        let isOnlyNote = !nonEmpty.isEmpty && nonEmpty.allSatisfy { ["note", "notes"].contains($0.id.lowercased()) }
        if (nonEmpty.isEmpty || (documentType == .fireEquipment && isOnlyNote)), extractedText != fallbackText {
            mapped = fieldMapper(fallbackText)
            let fallbackNonEmpty = mapped.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if !fallbackNonEmpty.isEmpty {
                nonEmpty = fallbackNonEmpty
            }
        }

        return nonEmpty
    }

    private struct StructuredVisualSelection: Encodable {
        let label: String
        let selected: Bool
        let confidence: Float
    }

    // Ordered canonical 3-letter prefixes. hasPrefix matching handles all OCR variants:
    // "JAN"/"JANUARY", "JUN"/"JUNE", "JUL"/"JULY", "SEP"/"SEPT"/"SEPTEMBER", etc.
    private static let canonicalMonthPrefixes = [
        "JAN","FEB","MAR","APR","MAY","JUN","JUL","AUG","SEP","OCT","NOV","DEC"
    ]

    /// Returns the canonical 3-letter month abbreviation for an OCR line text, or nil if not a month.
    private static func canonicalMonth(for text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespaces).uppercased()
        return canonicalMonthPrefixes.first { t.range(of: $0, options: [.caseInsensitive, .anchored]) != nil }
    }

    /// The `<context>` sent with a photo. Only `.inspectAsset` adds the caller's field list
    /// (`supplementalFieldContext`); every other type keeps sending just the tag-scan punch JSON.
    private func photoSupplementalContext(punchContext: String?) -> String? {
        guard documentType == .inspectAsset else { return punchContext }
        let fieldContext = supplementalFieldContext?.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = [fieldContext, punchContext.map { "Tag scan visual selections: \($0)" }]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    private func buildStructuredOCRContext(punchDetections: [PunchHoleDetectionResult]) -> String? {
        let gridSelected = punchDetections.filter { $0.selected && $0.strategy == .gridCell }

        // Include the single best optionList selection only when exactly one item passes
        // and it is clearly dominant (confidence ≥ 0.80). When multiple items are selected
        // the detection is ambiguous and we send nothing — wrong agent type misleads the AI
        // more than silence. Only affects punch-tag scans.
        let optionSelected = punchDetections.filter { $0.selected && $0.strategy == .optionList }
        let topOptionHint: PunchHoleDetectionResult? = {
            guard optionSelected.count == 1, let top = optionSelected.first, top.confidence >= 0.80 else { return nil }
            return top
        }()

        let selectedYears = gridSelected.filter { t in
            let s = t.lineText.trimmingCharacters(in: .whitespaces)
            return s.count == 4 && Int(s).map { $0 >= 1990 && $0 <= 2040 } == true
        }
        let selectedMonths = gridSelected.filter {
            Self.canonicalMonth(for: $0.lineText) != nil
        }

        // Months completely absent from OCR may have been punched through — the hole
        // destroys the printed text making it unreadable. Surfacing these to the AI lets
        // it infer the likely punched month from the gap in the sequence.
        let ocrMonthsPresent = Set(punchDetections.compactMap { Self.canonicalMonth(for: $0.lineText) })
        let monthsAbsentFromOCR = Set(Self.canonicalMonthPrefixes).subtracting(ocrMonthsPresent).sorted()

        guard !gridSelected.isEmpty || !monthsAbsentFromOCR.isEmpty || topOptionHint != nil else { return nil }

        var payload: [String: Any] = [:]

        var allSelections = gridSelected.map {
            ["label": $0.lineText, "selected": true, "confidence": $0.confidence] as [String: Any]
        }
        if let hint = topOptionHint {
            allSelections.append(["label": hint.lineText, "selected": true, "confidence": hint.confidence, "hint": "lowConfidence"] as [String: Any])
        }
        if !allSelections.isEmpty {
            payload["visualSelections"] = allSelections
        }

        // Only derive a date when exactly 1 year and 1 month are unambiguously detected.
        // When multiple years or months compete, omit derivedServiceDate and let the AI
        // use context clues — a wrong derivedServiceDate misleads the AI more than silence.
        if selectedYears.count == 1, selectedMonths.count == 1,
           let y = selectedYears.first, let m = selectedMonths.first {
            let canonMonth = Self.canonicalMonth(for: m.lineText) ?? m.lineText
            payload["derivedServiceDate"] = "\(canonMonth) \(y.lineText)"
        }

        if !monthsAbsentFromOCR.isEmpty {
            payload["possiblyPunchedAbsentFromOCR"] = monthsAbsentFromOCR
        }

        guard !payload.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return json
    }

    private func presentFeedbackToast(action: String, filledCount: Int) {
        clearFeedbackToast()
        let title = filledCount == 1
            ? Self.localizedLabel("lbl_autofill_fields_filled_one", fallback: "1 field filled")
            : String(format: Self.localizedLabel("lbl_autofill_fields_filled", fallback: "%d fields filled"), filledCount)
        feedbackToastState = ZTAIToastState(title: title, badge: nil, style: .success, feedbackAction: action)
        appliedToastKind = .filled(count: filledCount, canUndo: onUndo != nil)
        feedbackDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.feedbackToastState = nil
                self?.appliedToastKind = nil
            }
        }
    }

    public func clearFeedbackToast() {
        feedbackDismissTask?.cancel()
        feedbackDismissTask = nil
        feedbackToastState = nil
        appliedToastKind = nil
    }

    private static func localizedLabel(_ key: String, fallback: String) -> String {
        let v = ZTAIServiceLocalizer.localized(key)
        return v == key ? fallback : v
    }

    private func resolvedLanguage() -> SupportedLanguage {
        ZTAIServiceLocalizer.resolvedSupportedLanguage()
    }

    private func emptyCandidateMessage() -> String {
        if let reason = lastEmptyCandidateReason, !reason.isEmpty {
            return reason
        }
        return Self.localizedLabel(
            "err_autofill_no_details_extracted",
            fallback: "No matching form fields were found. Try saying the field name and value, e.g. \"Comments: valve is open\"."
        )
    }

    private func buildEmptyCandidateReason(from outputText: String) -> String? {
        let formatReason: (_ key: String, _ fallback: String, _ value: String) -> String = { key, fallback, value in
            let template = Self.localizedLabel(key, fallback: fallback)
            return String(format: template, value)
        }

        guard let data = outputText.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: []),
              let json = object as? [String: Any] else {
            return nil
        }

        var reasons: [String] = []

        // The checks below are specific to the fire-equipment tag-extraction flow (document type
        // mismatch, equipment array emptiness, notice-type heuristics, tag scan mode) and do not
        // apply to other forms (e.g. Customer), which have no `equipment`/`noticeType` concepts of
        // their own — running them unconditionally produced misleading messages like "Detected
        // document type 'customer' instead of fire equipment details" on the Customer form.
        if documentType == .fireEquipment {
            let detectedDocumentType = (json["documentType"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let noticeType = (json["noticeType"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let equipmentCount = (json["equipment"] as? [Any])?.count ?? 0

            if let detectedDocumentType, !detectedDocumentType.isEmpty, detectedDocumentType.caseInsensitiveCompare("fireEquipment") != .orderedSame {
                reasons.append(formatReason(
                    "err_autofill_reason_doc_type_mismatch",
                    "Detected document type '%@' instead of fire equipment details.",
                    detectedDocumentType
                ))
            }

            if equipmentCount == 0 {
                reasons.append(Self.localizedLabel(
                    "err_autofill_reason_equipment_empty",
                    fallback: "Extracted output did not include equipment field values to map into this form."
                ))
            }

            if let noticeType, ["nonCompliance", "recharge"].contains(where: { $0.caseInsensitiveCompare(noticeType) == .orderedSame }) {
                reasons.append(formatReason(
                    "err_autofill_reason_notice_type",
                    "This looks like a '%@' inspection tag, which usually contains status/compliance data rather than editable asset fields.",
                    noticeType
                ))
            }

            // Tag Scan only changes how a photo is read, so the hint means nothing after dictation.
            if supportsTagScan && !tagScanModeEnabled && !inputWasSpeech {
                reasons.append(Self.localizedLabel(
                    "err_autofill_reason_enable_tag_scan",
                    fallback: "If this is a punched inspection tag, enable Tag Scan mode for better extraction."
                ))
            }
        }

        if reasons.isEmpty {
            // Falls through to the generic `err_autofill_no_details_extracted` message in
            // emptyCandidateMessage() — accurate for non-fire-equipment forms (e.g. Customer),
            // where none of the document-specific heuristics above apply.
            return nil
        }

        return reasons.joined(separator: " ")
    }

    private func isOffline(_ error: Error) -> Bool {
        if case let TextAIError.providerUnavailable(reason) = error {
            let value = reason.lowercased()
            if value.contains("internet") || value.contains("network") || value.contains("offline") {
                return true
            }
        }

        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return false }
        let offlineCodes: Set<Int> = [
            NSURLErrorNotConnectedToInternet,
            NSURLErrorNetworkConnectionLost,
            NSURLErrorCannotConnectToHost,
            NSURLErrorCannotFindHost,
            NSURLErrorDNSLookupFailed
        ]
        return offlineCodes.contains(nsError.code)
    }
}

#if DEBUG
@MainActor
extension ZTFormAutofillCoordinator {
    func debugSetState(
        step: Step,
        selectedImage: UIImage? = nil,
        ocrText: String = "",
        liveTranscript: String = "",
        candidates: [ZTAutofillCandidate] = []
    ) {
        self.selectedImage = selectedImage
        self.ocrText = ocrText
        self.liveTranscript = liveTranscript
        self.candidates = candidates
        self.previewCandidates = candidates
        self.step = step
        self.isSheetPresented = true
    }
}
#endif

/// The post-fill toast's content.
public enum ZTAutofillAppliedToastKind: Equatable {
    /// "N fields filled", with an Undo button when the screen passed `onUndo`.
    case filled(count: Int, canUndo: Bool)
    /// Shown briefly after Undo put the form back.
    case restored
}
