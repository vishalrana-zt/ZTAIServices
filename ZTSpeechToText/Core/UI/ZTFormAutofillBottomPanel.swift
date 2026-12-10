import SwiftUI
import PhotosUI
import UIKit
import ZTAIServices
// MARK: - Localized strings

private enum ZTAutofillStrings {
    private static func localized(_ key: String, fallback: String) -> String {
        let v = ZTAIServiceLocalizer.localized(key)
        return v == key ? fallback : v
    }

    static var pickerDescription: String { localized("lbl_autofill_picker_description", fallback: "Take a photo with Camera or choose one from Photo Library. The text is extracted, matched to the fields, and shown for review before anything is filled.") }
    static var pickerDescriptionSpeechOnly: String { localized("lbl_autofill_picker_description_speech_only", fallback: "Describe this section out loud — we'll match what you say to its fields and show it to you for review before anything is saved.") }
    static var reviewAlternativesCaption: String { localized("lbl_autofill_review_alternatives_caption", fallback: "No exact match. Pick the option you meant.") }
    static func inputTruncatedNotice(isSpeech: Bool) -> String {
        isSpeech
            ? localized("lbl_autofill_input_truncated", fallback: "Only the first part was read. Check for anything missing, or dictate the rest again.")
            : localized("lbl_autofill_input_truncated_photo", fallback: "Only the first part was read. Check for anything missing, or scan the rest again.")
    }
    static func reviewCheckMatch(isSpeech: Bool) -> String {
        isSpeech
            ? localized("lbl_autofill_review_check_match", fallback: "Best guess from what you said. Review it.")
            : localized("lbl_autofill_review_check_match_photo", fallback: "Best guess from the photo. Review it.")
    }
    static var scanPhoto: String       { localized("lbl_autofill_scan_photo",           fallback: "Photo") }
    static var camera: String          { localized("btn_camera",                        fallback: "Camera") }
    static var photoLibrary: String    { localized("btn_photo_library",                 fallback: "Photo Library") }
    static var speak: String           { localized("lbl_autofill_speak",                 fallback: "Speak") }
    static var speakSub: String        { localized("lbl_autofill_speak_subtitle",         fallback: "Say the details in any order") }
    static var tagScanMode: String     { localized("lbl_autofill_tag_scan_mode",          fallback: "Inspection tag has hole-punched grid") }
    static var readingPhoto: String    { localized("lbl_autofill_reading_photo",          fallback: "Reading the photo…") }
    static var pullingDetails: String  { localized("lbl_autofill_pulling_details",        fallback: "Finding text in the image") }
    static var extracting: String      { localized("lbl_autofill_extracting_details",     fallback: "Extracting details…") }
    static var matchingFields: String  { localized("lbl_autofill_matching_fields",        fallback: "Matching to form fields") }
    static var cancel: String          { localized("lbl_autofill_cancel",                 fallback: "Cancel") }
    static var discard: String         { localized("lbl_autofill_discard",                fallback: "Discard") }
    static var tryAgain: String        { localized("lbl_autofill_try_again",              fallback: "Try again") }
    static var missingFields: String   { localized("lbl_autofill_missing_fields",         fallback: "Fill in any fields we couldn't find.") }
    static var reviewSubtitle: String  { localized("lbl_autofill_review_subtitle",        fallback: "Uncheck anything you don't want — nothing is added to the form until you tap Fill.") }
    static var fillNothing: String     { localized("lbl_autofill_fill_nothing",           fallback: "Fill nothing") }
    static var extractionAlertTitle: String { localized("lbl_autofill_extraction_alert_title", fallback: "Extraction in progress") }
    static var extractionAlertMessage: String { localized("lbl_autofill_extraction_alert_message", fallback: "Details are still being extracted. Do you want to stop and discard this autofill?") }
    static var extractionAlertContinue: String { localized("lbl_autofill_extraction_alert_continue", fallback: "Continue") }
    static var extractionAlertStopDiscard: String { localized("lbl_autofill_extraction_alert_stop_discard", fallback: "Stop & Discard") }
    static func foundDetails(_ n: Int) -> String {
        if n == 1 { return localized("lbl_autofill_found_detail_one", fallback: "Found 1 detail") }
        return String(format: localized("lbl_autofill_found_details", fallback: "Found %d details"), n)
    }
    static func foundChanges(_ n: Int) -> String {
        if n == 1 { return localized("lbl_autofill_found_change_one", fallback: "Found 1 change") }
        return String(format: localized("lbl_autofill_found_changes", fallback: "Found %d changes"), n)
    }
    static func alreadyMatch(_ n: Int) -> String {
        if n == 1 { return localized("lbl_autofill_already_match_one", fallback: "1 detail already matches and isn't shown.") }
        return String(format: localized("lbl_autofill_already_match", fallback: "%d details already match and aren't shown."), n)
    }
    static func replaces(_ value: String) -> String {
        String(format: localized("lbl_autofill_replaces", fallback: "Replaces: %@"), value)
    }
    static func fillFields(_ n: Int) -> String {
        guard n > 0 else { return fillNothing }
        if n == 1 { return localized("lbl_autofill_fill_field_one", fallback: "Fill 1 field") }
        return String(format: localized("lbl_autofill_fill_fields", fallback: "Fill %d fields"), n)
    }
}

private struct ZTAutofillSheetBackgroundModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationBackground(.white)
        } else {
            content.background(Color.white)
        }
    }
}

private struct ZTAutofillSheetSizingModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            if #available(iOS 18.0, *) {
                content.presentationSizing(.page)
            } else {
                content
            }
        } else {
            content
        }
    }
}

private struct ZTTopSheetCornersShape: Shape {
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: [.topLeft, .topRight],
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(path.cgPath)
    }
}

private struct ZTSheetDismissInterceptor: UIViewControllerRepresentable {
    let isDismissDisabled: Bool
    let onAttemptToDismiss: () -> Void

    func makeUIViewController(context: Context) -> DismissAwareViewController {
        let viewController = DismissAwareViewController()
        viewController.onAttemptToDismiss = onAttemptToDismiss
        viewController.isDismissDisabled = isDismissDisabled
        return viewController
    }

    func updateUIViewController(_ uiViewController: DismissAwareViewController, context: Context) {
        uiViewController.onAttemptToDismiss = onAttemptToDismiss
        uiViewController.isDismissDisabled = isDismissDisabled
        uiViewController.updatePresentationDelegate()
    }

    final class DismissAwareViewController: UIViewController, UIAdaptivePresentationControllerDelegate {
        var onAttemptToDismiss: (() -> Void)?
        var isDismissDisabled = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            updatePresentationDelegate()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            updatePresentationDelegate()
        }

        func updatePresentationDelegate() {
            parent?.presentationController?.delegate = self
            parent?.sheetPresentationController?.prefersGrabberVisible = false
        }

        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
            !isDismissDisabled
        }

        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            guard isDismissDisabled else { return }
            onAttemptToDismiss?()
        }
    }
}

// MARK: - Sheet host view (transparent overlay that drives the .sheet)

public struct ZTFormAutofillSheetHostView: View {
    @ObservedObject public var coordinator: ZTFormAutofillCoordinator
    public let panelTitle: String

    public init(coordinator: ZTFormAutofillCoordinator, panelTitle: String = "Autofill details") {
        self.coordinator = coordinator
        self.panelTitle = panelTitle
    }

    /// Form/row autofill: once the user taps Speak, only the recording controls are shown —
    /// the picker, the dim, and the white panel all step aside so the form behind is visible.
    private var hidesChromeWhileRecording: Bool {
        coordinator.allowsBackgroundScroll && coordinator.isSpeechSheetShowing
    }

    public var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .overlay {
                if coordinator.isSheetPresented {
                    ZStack(alignment: .bottom) {
                        // Same dim as every other autofill sheet; it only disappears while
                        // recording on a caller that allows background scroll.
                        Color.black.opacity(hidesChromeWhileRecording ? 0 : 0.28)
                            .ignoresSafeArea()
                            .allowsHitTesting(true)
                            .onTapGesture { }

                        ZTFormAutofillBottomPanel(coordinator: coordinator, title: panelTitle)
                            .frame(maxWidth: .infinity, alignment: .bottom)
                            .background(hidesChromeWhileRecording ? Color.clear : Color.white)
                            .clipShape(ZTTopSheetCornersShape(radius: 34))
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(true)
                }
            }
            .animation(.interactiveSpring(response: 0.30, dampingFraction: 0.90, blendDuration: 0.10), value: coordinator.isSheetPresented)
    }
}

// MARK: - Bottom Panel (sheet content — no navigation bar)

public struct ZTFormAutofillBottomPanel: View {
    @ObservedObject public var coordinator: ZTFormAutofillCoordinator
    public let title: String

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showCameraPicker = false
    @State private var showPhotoSourceDialog = false
    @State private var showPhotoLibraryPicker = false
    @State private var showExtractionDismissAlert = false
    @State private var showSpeechSheet = false
    @State private var showPickerInfo = false
    @State private var pickerInfoDismissTask: Task<Void, Never>?


    public init(coordinator: ZTFormAutofillCoordinator, title: String = "Autofill details") {
        self.coordinator = coordinator
        self.title = title
    }

    public var body: some View {
        Group {
            switch coordinator.step {
            case .idle, .applied:
                EmptyView()
            case .picking:
                pickerView
                    .frame(height: pickerPanelHeight, alignment: .top)
            case .scanningPhoto:
                scanningPhotoView
                    .frame(height: UIDevice.current.userInterfaceIdiom == .pad ? 200 : 220, alignment: .top)
            case .extracting, .listening:
                extractingView
                    .frame(height: UIDevice.current.userInterfaceIdiom == .pad ? 200 : 220, alignment: .top)
            case .review:
                reviewView
                    .frame(height: reviewPanelHeight, alignment: .top)
            case .error(let message):
                errorView(message)
                    .frame(height: errorPanelContentHeight(for: message), alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .blur(radius: showSpeechSheet && !coordinator.allowsBackgroundScroll ? 4 : 0)
        .opacity(showSpeechSheet && coordinator.allowsBackgroundScroll ? 0 : 1)
        .allowsHitTesting(!showSpeechSheet)
        .onChange(of: showSpeechSheet) { isShowing in
            coordinator.isSpeechSheetShowing = isShowing
        }
        .presentationDetents(detentsForStep(coordinator.step))
        .presentationDragIndicator(.hidden)
        .modifier(ZTAutofillSheetSizingModifier())
        .modifier(ZTAutofillSheetBackgroundModifier())
        .interactiveDismissDisabled(isExtractionInProgress)
        .background(
            ZTSheetDismissInterceptor(isDismissDisabled: isExtractionInProgress) {
                showExtractionDismissAlert = true
            }
        )
        .alert(ZTAutofillStrings.extractionAlertTitle, isPresented: $showExtractionDismissAlert) {
            Button(ZTAutofillStrings.extractionAlertContinue, role: .cancel) {}
            Button(ZTAutofillStrings.extractionAlertStopDiscard, role: .destructive) {
                coordinator.dismiss()
            }
        } message: {
            Text(ZTAutofillStrings.extractionAlertMessage)
        }
        .confirmationDialog("", isPresented: $showPhotoSourceDialog, titleVisibility: .hidden) {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button(ZTAutofillStrings.camera) { showCameraPicker = true }
            }
            Button(ZTAutofillStrings.photoLibrary) { showPhotoLibraryPicker = true }
            Button(ZTAutofillStrings.discard, role: .cancel) {}
        }
        .sheet(isPresented: $showCameraPicker) {
            ZTInlineCameraPickerView(
                hint: coordinator.cameraHint
            ) { image in
                coordinator.handleSelectedImage(image, source: .camera)
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showPhotoLibraryPicker, selection: $selectedPhotoItem, matching: .images)
        .onChange(of: selectedPhotoItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    coordinator.handleSelectedImage(image, source: .library)
                }
                selectedPhotoItem = nil
            }
        }
        .speechToTextSheet(
            isPresented: $showSpeechSheet,
            configuration: SpeechToTextSheetConfiguration(
                preferredLanguage: coordinator.preferredLanguageForSpeechSheet(),
                operationMode: .postRecording,
                showsModelProviderSelector: false,
                showsLiveTranscriptionToggle: false,
                contextualStrings: coordinator.speechVocabulary
            ),
            onTextReady: { _, text in
                coordinator.handleSpokenText(text)
            }
        )
    }

    private var isExtractionInProgress: Bool {
        switch coordinator.step {
        case .scanningPhoto, .extracting:
            return true
        default:
            return false
        }
    }

    private var pickerHeaderBadge: ZTAIModelBadgeKind? {
        let supportsPhoto = ZTAIModelBadgeKind.isAppleVisionOCRAvailable
        let supportsSpeech = ZTAIModelBadgeKind.isAppleSpeechAnalyzerAvailable
        return (supportsPhoto && supportsSpeech) ? .appleFoundationModels : nil
    }

    private var photoRowBadge: ZTAIModelBadgeKind? {
        let supportsPhoto = ZTAIModelBadgeKind.isAppleVisionOCRAvailable
        let supportsSpeech = ZTAIModelBadgeKind.isAppleSpeechAnalyzerAvailable
        return (supportsPhoto && !supportsSpeech) ? .appleVisionOCR : nil
    }

    private var speechRowBadge: ZTAIModelBadgeKind? {
        let supportsPhoto = ZTAIModelBadgeKind.isAppleVisionOCRAvailable
        let supportsSpeech = ZTAIModelBadgeKind.isAppleSpeechAnalyzerAvailable
        return (!supportsPhoto && supportsSpeech) ? .appleSpeechAnalyzer : nil
    }

    // MARK: - Picker

    private var pickerView: some View {
        VStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.headline)
                        .foregroundStyle(Color(hex: "#0B6BEF"))
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(Color(hex: "#10121A"))
                    if coordinator.pickerInfoMessage != nil {
                        Button { togglePickerInfoToast() } label: {
                            Image(systemName: "info.circle")
                                .font(.subheadline)
                                .foregroundStyle(Color(hex: "#7a8090"))
                                .padding(6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(coordinator.pickerInfoTitle ?? title)
                    }
                    Spacer()
                    if let headerBadge = pickerHeaderBadge {
                        ZTAIModelBadge(kind: headerBadge)
                    }
                }
                Text(coordinator.allowsPhotoCapture ? ZTAutofillStrings.pickerDescription : (coordinator.speechOnlyPickerDescription ?? ZTAutofillStrings.pickerDescriptionSpeechOnly))
                    .font(.footnote)
                    .foregroundStyle(Color(hex: "#5a6070"))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)

            if coordinator.allowsPhotoCapture {
                photoPickerCard
            }

            Button { showSpeechSheet = true } label: {
                pickerRow(
                    icon: "mic",
                    title: ZTAutofillStrings.speak,
                    subtitle: ZTAutofillStrings.speakSub,
                    trailingBadge: speechRowBadge
                )
                .frame(height: coordinator.allowsPhotoCapture ? nil : 60)
            }
            .buttonStyle(.plain)

            cancelButton
        }
        .padding([.horizontal, .top], 16)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .top)
        .background(Color.white)
        .overlay(alignment: .center) {
            if showPickerInfo, let message = coordinator.pickerInfoMessage {
                pickerInfoToast(title: coordinator.pickerInfoTitle, message: message)
                    .padding(.horizontal, 12)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .onTapGesture { dismissPickerInfoToast() }
            }
        }
        .onDisappear {
            pickerInfoDismissTask?.cancel()
            showPickerInfo = false
        }
    }

    /// A transient in-sheet toast (not an alert): shows what voice autofill covers, then
    /// fades after 5 seconds. Tapping the icon opens it when closed and closes it when open;
    /// tapping the toast closes it too.
    private func togglePickerInfoToast() {
        if showPickerInfo {
            dismissPickerInfoToast()
            return
        }
        pickerInfoDismissTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) { showPickerInfo = true }
        pickerInfoDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            dismissPickerInfoToast()
        }
    }

    private func dismissPickerInfoToast() {
        pickerInfoDismissTask?.cancel()
        withAnimation(.easeIn(duration: 0.2)) { showPickerInfo = false }
    }

    private func pickerInfoToast(title: String?, message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title, !title.isEmpty {
                Text(title)
                    .font(.footnote.weight(.semibold))
            }
            Text(message)
                .font(.footnote)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Color.white)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: "#1F2430").opacity(0.96))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: Color.black.opacity(0.18), radius: 10, y: 4)
        .accessibilityElement(children: .combine)
    }
    private var photoPickerCard: some View {
        VStack(spacing: 0) {
            // Photo action row — full row is tappable
            Button { showPhotoSourceDialog = true } label: {
                pickerRowContent(
                    icon: "camera",
                    title: ZTAutofillStrings.scanPhoto,
                    subtitle: coordinator.photoActionSubtitle,
                    trailingBadge: photoRowBadge
                )
                .padding(10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if coordinator.supportsTagScan {
                Divider()
                    .overlay(Color.black.opacity(0.08))
                    .padding(.horizontal, 10)

                // Toggle row — tapping icon/text area also triggers photo action.
                // Toggle absorbs its own touch (UIKit control) — does not trigger the photo action.
                HStack(spacing: 6) {
                    Image(systemName: coordinator.tagScanModeEnabled ? "tag.fill" : "tag")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(coordinator.tagScanModeEnabled ? Color(hex: "#0B6BEF") : Color(hex: "#8a8f9e"))
                    Text(ZTAutofillStrings.tagScanMode)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color(hex: "#5a6070"))
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Toggle("", isOn: $coordinator.tagScanModeEnabled)
                        .labelsHidden()
                        .tint(Color(hex: "#0B6BEF"))
                        .scaleEffect(0.8)
                }
                .padding(.all, 10)
                .contentShape(Rectangle())
                .onTapGesture { showPhotoSourceDialog = true }
            }
        }
        .background(Color(hex: "#f5f7fb"))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
        )
    }

    private func pickerRow(icon: String, title: String, subtitle: String, trailingBadge: ZTAIModelBadgeKind? = nil) -> some View {
        pickerRowContent(icon: icon, title: title, subtitle: subtitle, trailingBadge: trailingBadge)
            .padding(10)
            .background(Color(hex: "#f5f7fb"))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
            )
    }

    private func pickerRowContent(icon: String, title: String, subtitle: String, trailingBadge: ZTAIModelBadgeKind? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color(hex: "#0B6BEF"))
                .frame(width: 38, height: 38)
                .background(Color(hex: "#e8f1ff"))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .frame(maxHeight: .infinity, alignment: .center)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Color(hex: "#10121A"))
                Text(subtitle)
                    .font(.footnote)
                    .multilineTextAlignment(.leading)
                    .lineLimit(trailingBadge == nil ? 1 : 2)
                    .minimumScaleFactor(trailingBadge == nil ? 0.90 : 1.0)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(Color(hex: "#6c7079"))
            }
            .layoutPriority(1)
            .frame(maxWidth: .infinity, alignment: .leading)

            if let trailingBadge {
                Spacer(minLength: 8)
                ZTAIModelBadge(kind: trailingBadge)
            }
        }
    }

    // MARK: - Scanning photo

    private var scanningPhotoView: some View {
        VStack(spacing: 16) {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    scanningThumb
                    VStack(alignment: .leading, spacing: 6) {
                        Text(ZTAutofillStrings.readingPhoto)
                            .font(.headline)
                            .foregroundStyle(Color(hex: "#10121A"))
                        Text(ZTAutofillStrings.pullingDetails)
                            .font(.footnote)
                            .foregroundStyle(Color(hex: "#5a6070"))
                        ZTAutofillShimmerBar()
                    }
                    Spacer()
                    if ZTAIModelBadgeKind.isAppleVisionOCRAvailable {
                        ZTAIModelBadge(kind: .appleVisionOCR)
                    }
                }
            }
            .padding(10)
            .background(
                LinearGradient(
                    colors: [Color(hex: "#f5f9ff"), Color(hex: "#eef5ff")],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color(hex: "#d5e4fb"), lineWidth: 1)
            )

            cancelButton
        }
        .padding(.horizontal, panelHorizontalPadding)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private var scanningThumb: some View {
        ZStack {
            if let img = coordinator.selectedImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 74, height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#dfe6f0"), Color(hex: "#eef2f7")],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 74, height: 74)
            }
            ZTScanSweepOverlay()
                .frame(width: 74, height: 74)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            ZTScanCornerBrackets()
                .frame(width: 74, height: 74)
        }
        .frame(width: 74, height: 74)
    }

    // MARK: - Extracting

    private var extractingView: some View {
        VStack(spacing: 16) {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    ZTSparklesIcon()
                        .frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ZTAutofillStrings.extracting)
                            .font(.headline)
                            .foregroundStyle(Color(hex: "#10121A"))
                        Text(ZTAutofillStrings.matchingFields)
                            .font(.footnote)
                            .foregroundStyle(Color(hex: "#5a6070"))
                    }
                    Spacer()
                    if let badge = coordinator.activeModelBadge {
                        ZTAIModelBadge(kind: badge)
                    }
                }
                ZTAutofillShimmerBar()
            }
            .padding(10)
            .background(
                LinearGradient(
                    colors: [Color(hex: "#f5f9ff"), Color(hex: "#eef5ff")],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color(hex: "#d5e4fb"), lineWidth: 1)
            )

            cancelButton
        }
        .padding(.horizontal, panelHorizontalPadding)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    // MARK: - Review

    private var reviewView: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(coordinator.unchangedCount > 0
                     ? ZTAutofillStrings.foundChanges(coordinator.candidates.count)
                     : ZTAutofillStrings.foundDetails(coordinator.candidates.count))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color(hex: "#10121A"))
                Text([coordinator.sourceLabel,
                      coordinator.unchangedCount > 0 ? ZTAutofillStrings.alreadyMatch(coordinator.unchangedCount) : nil,
                      ZTAutofillStrings.reviewSubtitle].compactMap { $0 }.joined(separator: " "))
                    .font(.footnote)
                    .foregroundStyle(Color(hex: "#5a6070"))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                if coordinator.inputWasTruncated {
                    Label(ZTAutofillStrings.inputTruncatedNotice(isSpeech: coordinator.inputWasSpeech), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Color(hex: "#C77700"))
                        .padding(.top, 4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 32)
            .padding(.bottom, 10)

            Divider()

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(coordinator.candidates.indices), id: \.self) { idx in
                        Button { coordinator.toggleCandidate(id: coordinator.candidates[idx].id) } label: {
                            reviewRow(coordinator.candidates[idx])
                        }
                        .buttonStyle(.plain)

                        if idx < coordinator.candidates.count - 1 {
                            Divider().padding(.leading, 52)
                        }
                    }

                    HStack(spacing: 12) {
                        Circle()
                            .strokeBorder(
                                Color(hex: "#c6c6cc").opacity(0.8),
                                style: StrokeStyle(lineWidth: 1.6, dash: [4, 3])
                            )
                            .frame(width: 22, height: 22)
                        Text(ZTAutofillStrings.missingFields)
                            .font(.footnote)
                            .foregroundStyle(Color(hex: "#7a8090"))
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }

            Divider()

            HStack(spacing: 10) {
                Button { coordinator.dismiss() } label: {
                    Text(ZTAutofillStrings.discard)
                        .font(.headline)
                        .foregroundStyle(Color(hex: "#3a3d45"))
                        .frame(height: 48)
                        .padding(.horizontal, 16)
                        .background(Color(hex: "#f2f2f7"))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)

                Button { coordinator.applySelected() } label: {
                    let count = coordinator.candidates.filter { $0.isSelected }.count
                    Text(ZTAutofillStrings.fillFields(count))
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color(hex: "#0B6BEF"))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .padding(.bottom, 8)
        }
    }

    private func reviewRow(_ candidate: ZTAutofillCandidate) -> some View {
        HStack(alignment: .top, spacing: 12) {
            checkmarkCircle(isOn: candidate.isSelected)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.label)
                        .font(.caption)
                        .foregroundStyle(Color(hex: "#7a8090"))
                    Text(candidate.displayValue ?? candidate.value)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color(hex: "#10121A"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .multilineTextAlignment(.leading)
                    // What filling overwrites, so replacing a value is a seen choice.
                    if let previous = candidate.previousDisplayValue {
                        Label(ZTAutofillStrings.replaces(previous), systemImage: "arrow.uturn.backward")
                            .font(.caption)
                            .foregroundStyle(Color(hex: "#7a8090"))
                            .multilineTextAlignment(.leading)
                            .padding(.top, 2)
                    }
                }

                if let warning = candidate.warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(Color(hex: "#C77700"))
                        .multilineTextAlignment(.leading)
                }

                // A match made by meaning (e.g. spoken in another language than the option
                // list) is filled but flagged. Rows with their own "did you mean" picker below
                // already say so, so this only covers the single-suggestion case.
                if candidate.needsCheck, (candidate.alternatives?.count ?? 0) <= 1 {
                    Label(ZTAutofillStrings.reviewCheckMatch(isSpeech: coordinator.inputWasSpeech), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(Color(hex: "#C77700"))
                }

                // A near-match (not exact) for an option field shows its close matches as
                // a "did you mean" chip picker, so a fuzzy guess is one tap to correct
                // instead of a re-record or a trip to the field itself. The caption above
                // it says why the chips exist at all — without it, a plain-text row that
                // suddenly grows a row of pills reads as unexplained UI, not a prompt.
                if let alternatives = candidate.alternatives, alternatives.count > 1 {
                    Text(ZTAutofillStrings.reviewAlternativesCaption)
                        .font(.caption2)
                        .foregroundStyle(Color(hex: "#9a9fac"))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(alternatives) { alt in
                                let isPicked = alt.id == candidate.value
                                Button {
                                    coordinator.selectAlternative(candidateId: candidate.id, alternative: alt)
                                } label: {
                                    Text(alt.label)
                                        .font(.footnote.weight(isPicked ? .semibold : .regular))
                                        .foregroundStyle(isPicked ? Color.white : Color(hex: "#10121A"))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(isPicked ? Color(hex: "#0B6BEF") : Color(hex: "#f0f1f5"))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            Spacer(minLength: 4)

        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Error

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 0) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(Color(hex: "#E0364C"))
                .padding(.top, 28)

            Text(message)
                .font(.subheadline)
                .foregroundStyle(Color(hex: "#5a6070"))
                .multilineTextAlignment(.center)
                .lineLimit(6)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 16)

            HStack(spacing: 12) {
                Button(ZTAutofillStrings.tryAgain) { coordinator.retryFromPicker() }
                    .font(.headline)
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Color(hex: "#0B6BEF"))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                Button(ZTAutofillStrings.cancel) { coordinator.dismiss() }
                    .font(.headline)
                    .foregroundStyle(Color(hex: "#3a3d45"))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Color(hex: "#f2f2f7"))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 24)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Helpers

    private func checkmarkCircle(isOn: Bool) -> some View {
        ZStack {
            Circle().fill(isOn ? Color(hex: "#0B6BEF") : Color.white)
            Circle().strokeBorder(isOn ? Color(hex: "#0B6BEF") : Color(hex: "#c6c6cc"), lineWidth: 1.6)
            if isOn {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 22, height: 22)
        .animation(.easeInOut(duration: 0.15), value: isOn)
    }

    private var cancelButton: some View {
        Button(ZTAutofillStrings.cancel) { coordinator.dismiss() }
            .font(.headline)
            .foregroundStyle(Color(hex: "#3a3d45"))
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(Color(hex: "#f2f2f7"))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .buttonStyle(.plain)
    }

    private var panelHorizontalPadding: CGFloat { 16 }

    private func errorPanelContentHeight(for message: String) -> CGFloat {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let baseHeight: CGFloat = 240
        let charsPerLine: CGFloat = isPad ? 95 : 42
        let estimatedLines = max(1, ceil(CGFloat(message.count) / charsPerLine))
        let extraHeight = max(0, estimatedLines - 3) * 18
        let maxHeight: CGFloat = 300
        return min(baseHeight + extraHeight, maxHeight)
    }

    private func errorPanelDetentHeight(for message: String) -> CGFloat {
        errorPanelContentHeight(for: message) + 40
    }

    private var pickerPanelHeight: CGFloat {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        // Speech-only callers (allowsPhotoCapture == false) never show photoPickerCard, so
        // the panel only holds the header + one "Speak" row + cancel button — the fixed
        // heights below assume the full Camera+Speak layout and leave a large empty gap
        // otherwise.
        if !coordinator.allowsPhotoCapture {
            // Header (icon+title row + up to 3 lines of description) + one pickerRow + the
            // 48pt cancel button + VStack/outer padding adds up closer to ~270-290pt than the
            // 230 first tried here — that clipped/hid the cancel button below the sheet.
            return ZTFormAutofillCoordinator.speechOnlyPanelHeight
        }
        if coordinator.supportsTagScan {
            return isPad ? 380 : 420
        }
        return isPad ? 348 : 400
    }

    private var reviewPanelHeight: CGFloat {
        (presentedPopoverHeight() ?? UIScreen.main.bounds.height) * 0.7
    }

    private func presentedPopoverHeight() -> CGFloat? {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return nil }
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let keyWindow = scene.windows.first(where: { $0.isKeyWindow }),
              let topController = keyWindow.rootViewController?.ztTopMostPresentedController else {
            return nil
        }

        let isPopover = topController.modalPresentationStyle == .popover || topController.popoverPresentationController != nil
        guard isPopover else { return nil }

        let preferredHeight = topController.preferredContentSize.height
        if preferredHeight > 0 {
            return preferredHeight
        }

        let renderedHeight = topController.view.bounds.height
        return renderedHeight > 0 ? renderedHeight : nil
    }

    private func detentsForStep(_ step: ZTFormAutofillCoordinator.Step) -> Set<PresentationDetent> {
        let progressDetent: PresentationDetent = .height(UIDevice.current.userInterfaceIdiom == .pad ? 200 : 220)
        switch step {
        case .picking:                     return [.height(pickerPanelHeight)]
        case .review:                      return [.medium, .large]
        case .scanningPhoto:               return [progressDetent]
        case .extracting, .listening:      return [progressDetent]
        case .error(let message):          return [.height(errorPanelDetentHeight(for: message))]
        default:                           return [.medium]
        }
    }
}

private extension UIViewController {
    var ztTopMostPresentedController: UIViewController {
        presentedViewController?.ztTopMostPresentedController ?? self
    }
}

// MARK: - Applied feedback capsule

public struct ZTFormAutofillAppliedBannerView: View {
    @ObservedObject private var coordinator: ZTFormAutofillCoordinator

    public init(coordinator: ZTFormAutofillCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        Group {
            if coordinator.appliedToastKind == .restored {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.subheadline).fontWeight(.bold)
                        .foregroundStyle(Color(red: 0.227, green: 0.239, blue: 0.271))
                    SwiftUI.Text(coordinator.feedbackToastState?.title ?? "")
                        .font(.subheadline).fontWeight(.medium)
                        .foregroundStyle(Color(red: 0.227, green: 0.239, blue: 0.271))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
                .background(Capsule().fill(Color.white.opacity(0.94)))
                .overlay(Capsule().stroke(Color.black.opacity(0.08), lineWidth: 0.5))
                .shadow(color: Color.black.opacity(0.08), radius: 4, x: 0, y: 2)
            } else if let feedbackToast = coordinator.feedbackToastState {
                let canUndo: Bool = {
                    if case .filled(_, true)? = coordinator.appliedToastKind { return true }
                    return false
                }()
                ZTAIFeedbackCapsuleView(
                    title: feedbackToast.title,
                    undoTitle: canUndo ? ZTAIServiceLocalizer.localized("lbl_autofill_undo") : nil,
                    onUndoTap: canUndo ? { coordinator.undoLastApply() } : nil,
                    onFeedbackTap: { liked in
                        coordinator.onAnalyticsEvent?(ZTAIAnalyticsEvent.feedbackSubmitted.rawValue, [
                            "action": feedbackToast.feedbackAction ?? "autofill",
                            "rating": liked ? "liked" : "disliked"
                        ])
                        // Keep the toast up while Undo is still on offer; its timer takes it away.
                        if !canUndo { coordinator.clearFeedbackToast() }
                    }
                )
            }
        }
    }
}

// MARK: - Shimmer animation bar

public struct ZTAutofillShimmerBar: View {
    @State private var phase: CGFloat = -1

    public init() {}

    public var body: some View {
        GeometryReader { _ in
            LinearGradient(
                stops: [
                    .init(color: Color(hex: "#cfe0fb"), location: 0),
                    .init(color: Color(hex: "#0B6BEF").opacity(0.8), location: 0.45),
                    .init(color: Color(hex: "#cfe0fb"), location: 0.9),
                ],
                startPoint: UnitPoint(x: phase, y: 0.5),
                endPoint: UnitPoint(x: phase + 1, y: 0.5)
            )
        }
        .frame(height: 4)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .onAppear {
            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                phase = 1
            }
        }
    }
}

// MARK: - Recording pulse (mic waveform)

public struct ZTRecordingPulseView: View {
    @State private var pulse = false

    public init() {}

    public var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Color(hex: "#E0364C").opacity(0.45), lineWidth: 2)
                .scaleEffect(pulse ? 1.5 : 0.85)
                .opacity(pulse ? 0 : 0.9)
                .animation(.easeOut(duration: 1.4).repeatForever(autoreverses: false), value: pulse)
            Circle().fill(Color(hex: "#E0364C"))
            HStack(spacing: 3) {
                ForEach(0..<4, id: \.self) { i in
                    ZTWaveBarView(delay: Double(i) * 0.12)
                }
            }
        }
        .onAppear { pulse = true }
    }
}

struct ZTWaveBarView: View {
    let delay: Double
    @State private var animate = false

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Color.white)
            .frame(width: 3, height: animate ? 14 : 4)
            .animation(
                .easeInOut(duration: 0.85).repeatForever(autoreverses: true).delay(delay),
                value: animate
            )
            .onAppear { animate = true }
    }
}

// MARK: - Camera picker (UIKit bridge)

struct ZTInlineCameraPickerView: UIViewControllerRepresentable {
    let hint: String?   // nil = no framing overlay
    let onImagePicked: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        if let hint {
            let overlay = CameraTagFramingOverlay(hint: hint)
            overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            picker.cameraOverlayView = overlay
        }
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: ZTInlineCameraPickerView
        init(_ parent: ZTInlineCameraPickerView) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImagePicked(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
// MARK: - Camera framing guide overlay

private final class CameraTagFramingOverlay: UIView {
    private let hint: String

    init(hint: String) {
        self.hint = hint
        super.init(frame: .zero)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        let hInset: CGFloat = 40
        let vInset: CGFloat = 120
        let bracketLen: CGFloat = 28
        let lineWidth: CGFloat = 3
        let guideRect = rect.insetBy(dx: hInset, dy: 0)
            .inset(by: UIEdgeInsets(top: vInset, left: 0, bottom: vInset + 80, right: 0))

        UIColor.white.withAlphaComponent(0.8).setStroke()
        let path = UIBezierPath()
        path.lineWidth = lineWidth
        path.lineCapStyle = .round

        // Top-left
        path.move(to: CGPoint(x: guideRect.minX, y: guideRect.minY + bracketLen))
        path.addLine(to: CGPoint(x: guideRect.minX, y: guideRect.minY))
        path.addLine(to: CGPoint(x: guideRect.minX + bracketLen, y: guideRect.minY))
        // Top-right
        path.move(to: CGPoint(x: guideRect.maxX - bracketLen, y: guideRect.minY))
        path.addLine(to: CGPoint(x: guideRect.maxX, y: guideRect.minY))
        path.addLine(to: CGPoint(x: guideRect.maxX, y: guideRect.minY + bracketLen))
        // Bottom-right
        path.move(to: CGPoint(x: guideRect.maxX, y: guideRect.maxY - bracketLen))
        path.addLine(to: CGPoint(x: guideRect.maxX, y: guideRect.maxY))
        path.addLine(to: CGPoint(x: guideRect.maxX - bracketLen, y: guideRect.maxY))
        // Bottom-left
        path.move(to: CGPoint(x: guideRect.minX + bracketLen, y: guideRect.maxY))
        path.addLine(to: CGPoint(x: guideRect.minX, y: guideRect.maxY))
        path.addLine(to: CGPoint(x: guideRect.minX, y: guideRect.maxY - bracketLen))
        path.stroke()

        let label = hint as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: UIColor.white.withAlphaComponent(0.85)
        ]
        let labelSize = label.size(withAttributes: attrs)
        let labelOrigin = CGPoint(x: guideRect.midX - labelSize.width / 2, y: guideRect.maxY + 10)
        label.draw(at: labelOrigin, withAttributes: attrs)
    }
}

// MARK: - Scan sweep overlay (animated line)

struct ZTScanSweepOverlay: View {
    @State private var offsetY: CGFloat = -34

    var body: some View {
        LinearGradient(
            colors: [
                Color(hex: "#0b6bef").opacity(0),
                Color(hex: "#0b6bef").opacity(0.28),
                Color(hex: "#0b6bef")
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 34)
        .offset(y: offsetY)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: false)) {
                offsetY = 74
            }
        }
    }
}

// MARK: - Scan corner brackets

struct ZTScanCornerBrackets: View {
    var body: some View {
        Canvas { ctx, size in
            let l: CGFloat = 14
            let t: CGFloat = 1.5
            let color = GraphicsContext.Shading.color(Color(hex: "#0b6bef").opacity(0.55))
            let corners: [(CGPoint, (CGFloat, CGFloat), (CGFloat, CGFloat))] = [
                (CGPoint(x: 5, y: 5),   (l, 0),   (0, l)),
                (CGPoint(x: size.width - 5, y: 5),  (-l, 0), (0, l)),
                (CGPoint(x: 5, y: size.height - 5), (l, 0),  (0, -l)),
                (CGPoint(x: size.width - 5, y: size.height - 5), (-l, 0), (0, -l))
            ]
            for (origin, h, v) in corners {
                var p = Path()
                p.move(to: CGPoint(x: origin.x + h.0, y: origin.y + h.1))
                p.addLine(to: origin)
                p.addLine(to: CGPoint(x: origin.x + v.0, y: origin.y + v.1))
                ctx.stroke(p, with: color, style: StrokeStyle(lineWidth: t, lineCap: .round))
            }
        }
    }
}

// MARK: - Sparkles icon

struct ZTSparklesIcon: View {
    @State private var pulse = false
    @State private var animateWhole = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(hex: "#0b6bef"))

            Image(systemName: "sparkles")
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(.white)
                .scaleEffect(pulse ? 0.74 : 1.06, anchor: .center)
                .opacity(pulse ? 0.3 : 1.0)
                .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: pulse)

            Image(systemName: "sparkle")
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(.white)
                .offset(x: 7, y: -6)
                .scaleEffect(pulse ? 1.02 : 0.75, anchor: .center)
                .opacity(pulse ? 1.0 : 0.3)
                .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true).delay(0.55), value: pulse)
        }
        .scaleEffect(animateWhole ? 1.12 : 1.0)
        .rotationEffect(.degrees(animateWhole ? 9 : 0))
        .animation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true), value: animateWhole)
        .onAppear {
            animateWhole = true
            pulse = true
        }
    }
}

#if DEBUG
@MainActor
private func makeAutofillPickerPreviewCoordinator() -> ZTFormAutofillCoordinator {
    let coordinator = ZTFormAutofillCoordinator(documentType: .fireEquipment, fieldMapper: { _ in [] })
    coordinator.openSheet()
    return coordinator
}

@MainActor
private func makeAutofillReadingPreviewCoordinator() -> ZTFormAutofillCoordinator {
    let coordinator = ZTFormAutofillCoordinator(documentType: .customer, fieldMapper: { _ in [] })
    coordinator.openSheet()
    coordinator.debugSetState(
        step: .scanningPhoto,
        selectedImage: UIImage(systemName: "doc.text.viewfinder")
    )
    return coordinator
}

@MainActor
private func makeAutofillExtractingPreviewCoordinator() -> ZTFormAutofillCoordinator {
    let coordinator = ZTFormAutofillCoordinator(documentType: .fireEquipment, fieldMapper: { _ in [] })
    coordinator.openSheet()
    coordinator.debugSetState(step: .extracting)
    return coordinator
}

#Preview("Autofill Picker") {
    ZTFormAutofillBottomPanel(
        coordinator: makeAutofillPickerPreviewCoordinator(),
        title: "Autofill customer details"
    )
}

#Preview("Autofill Reading") {
    ZTFormAutofillBottomPanel(
        coordinator: makeAutofillReadingPreviewCoordinator(),
        title: "Autofill customer details"
    )
}

#Preview("Autofill Extracting") {
    ZTFormAutofillBottomPanel(
        coordinator: makeAutofillExtractingPreviewCoordinator(),
        title: "Autofill customer details"
    )
}
#endif
