import Foundation

/// The cloud service makes up sentences when nobody speaks, such as "Thank you for watching."
enum SilentRecording {
    private static let stepDuration = 0.1

    /// True when nothing in the recording can be speech. When the phone already heard no speech, noise isn't
    /// reason enough to ask the cloud: it takes a clear stretch at speaking level that stands out from the
    /// background. Measured on an iPhone 12: a quiet room is about -72 dB and speech about -38 dB.
    static func isSilent(_ samples: [Float], sampleRate: Double, phoneHeardNothing: Bool = false) -> Bool {
        let levels = levels(samples, sampleRate: sampleRate)
        guard !levels.isEmpty else { return true }
        let threshold: Float
        let speechDuration: Double
        if phoneHeardNothing {
            let background = levels.sorted()[levels.count / 10]
            threshold = max(-50, background + 10)
            speechDuration = 0.5
        } else {
            threshold = -60
            speechDuration = 0.3
        }
        let loudSteps = levels.filter { $0 > threshold }.count
        return Double(loudSteps) * stepDuration < speechDuration - 0.001
    }

    /// True when the whole cloud result is one of its known made-up sentences.
    static func isInvented(_ text: String, phoneHeardNothing: Bool = false) -> Bool {
        let words = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let sentence = words.joined(separator: " ")
        // Video endings and subtitle credits. The cloud words them in many ways, so any short text that
        // ends with one counts, such as "La vidéo se termine, merci d'avoir regardé".
        let endings = [
            "thank you for watching", "thanks for watching",
            "merci d avoir regardé", "merci d avoir regardé cette vidéo", "sous titrage société radio canada",
            "gracias por ver el video", "gracias por ver el vídeo",
            "amara org"
        ]
        if words.count <= 12, endings.contains(where: sentence.hasSuffix) { return true }
        // Someone may really say these, so they only count when the phone heard nothing.
        let likely = phoneHeardNothing ? ["thank you", "the end", "bye", "bye bye"] : []
        return (["you"] + likely).contains(sentence)
    }

    /// True for a long text that mostly repeats itself, such as "take these electro, take these electro, …",
    /// which the cloud makes up from loud noise.
    static func isLooping(_ text: String) -> Bool {
        let words = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        guard words.count >= 20 else { return false }
        let phrases = (0...(words.count - 3)).map { words[$0..<($0 + 3)].joined(separator: " ") }
        return Set(phrases).count * 2 < phrases.count
    }

    /// Loudness in dB of each 0.1 s.
    private static func levels(_ samples: [Float], sampleRate: Double) -> [Float] {
        let step = max(1, Int(sampleRate * stepDuration))
        return stride(from: 0, to: samples.count, by: step).map { start in
            let part = samples[start..<min(start + step, samples.count)]
            let rms = sqrt(part.reduce(Float(0)) { $0 + $1 * $1 } / Float(part.count))
            return 20 * log10(max(rms, 0.00001))
        }
    }
}
