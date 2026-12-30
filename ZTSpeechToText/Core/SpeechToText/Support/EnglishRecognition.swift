import Foundation
import Speech

/// Picks the English used for voice. Phones set to Canada use Canadian English, but only when Apple's speech
/// files for it are ready for this app: without them every recording goes to the cloud. Until then they use US
/// English, and the Canadian files are requested in the background. Every other phone uses US English, which kept sentence endings that Indian English cut.
final class EnglishRecognition: @unchecked Sendable {
    static let shared = EnglishRecognition()

    static let us = Locale(identifier: "en-US")
    static let canada = Locale(identifier: "en-CA")

    private let lock = NSLock()
    private var canadianStatus = "not_checked"
    private var canadianFailed = false
    private var downloadResult = "not_requested"

    var locale: Locale {
        lock.withLock {
            Self.choose(region: Locale.current.region?.identifier, canadianReady: canadianStatus == "installed" && !canadianFailed)
        }
    }

    /// For the voice log: not_checked, unsupported, supported, downloading, installed or failed.
    var canadianFiles: String {
        lock.withLock { canadianFailed ? "failed" : canadianStatus }
    }

    /// For the voice log: not_requested, running, finished, or why iOS refused.
    var canadianDownload: String { lock.withLock { downloadResult } }

    static func choose(region: String?, canadianReady: Bool) -> Locale {
        region == "CA" && canadianReady ? canada : us
    }

    /// Asks iOS whether the Canadian files are ready, and requests them when they aren't. Nobody waits for the
    /// download, and iOS decides when it really runs.
    @available(iOS 26.0, *)
    func refresh() async {
        guard let transcriber = await checkCanadianFiles() else { return }
        await BackgroundDownloads.speechFiles.start(Self.canada.identifier) { [self] in
            setDownloadResult("running")
            do {
                try await AssetInventory.assetInstallationRequest(supporting: [transcriber])?.downloadAndInstall()
                setDownloadResult("finished")
            } catch {
                setDownloadResult(error.localizedDescription)
            }
            _ = await checkCanadianFiles()
        }
    }

    private func setDownloadResult(_ result: String) {
        lock.withLock { downloadResult = result }
    }

    /// Returns the recognizer whose files are missing, or nil when there is nothing to download.
    @available(iOS 26.0, *)
    private func checkCanadianFiles() async -> DictationTranscriber? {
        guard Locale.current.region?.identifier == "CA" else { return nil }
        // The app releases a language after each recording, and iOS then calls its files "supported" although
        // they are still on the phone. Once they were ready, they stay ready until the app restarts.
        guard lock.withLock({ canadianStatus != "installed" }) else { return nil }
        var status = "unsupported"
        var missing: DictationTranscriber?
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: Self.canada),
           locale.region?.identifier == "CA" {
            let transcriber = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
            switch await AssetInventory.status(forModules: [transcriber]) {
            case .installed: status = "installed"
            case .downloading: status = "downloading"
            case .supported:
                status = "supported"
                missing = transcriber
            default: status = "unsupported"
            }
        }
        lock.withLock { canadianStatus = status }
        return missing
    }

    /// Canadian English didn't start although iOS said it was ready: use US English until the app restarts.
    func recognizerFailed(locale: Locale?) {
        guard locale?.region?.identifier == "CA", locale?.language.languageCode?.identifier == "en" else { return }
        lock.withLock { canadianFailed = true }
    }
}
