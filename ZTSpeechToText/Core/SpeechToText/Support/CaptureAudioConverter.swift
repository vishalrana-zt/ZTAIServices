import AVFoundation

/// Converts microphone buffers to the recognizer's format, one after another, as a single stream.
///
/// Each buffer is handed to `AVAudioConverter` exactly once. Handing over the same buffer again when the
/// converter asks for more makes it repeat a piece of sound, which is heard as doubled words.
/// `finish()` returns the last few milliseconds the converter still holds.
final class CaptureAudioConverter {
    private let converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private let lock = NSLock()
    private var isFinished = false

    init?(from inputFormat: AVAudioFormat, to outputFormat: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else { return nil }
        self.converter = converter
        self.outputFormat = outputFormat
    }

    /// Returns nil when there is nothing to pass on yet, the conversion failed, or `finish()` was called.
    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        lock.lock()
        defer { lock.unlock() }
        guard !isFinished, buffer.frameLength > 0 else { return nil }
        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        // Room for this buffer plus whatever the converter held back from the one before.
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1024
        return run(capacity: capacity, input: buffer, whenEmpty: .noDataNow)
    }

    /// Call once, after the last buffer.
    func finish() -> AVAudioPCMBuffer? {
        lock.lock()
        defer { lock.unlock() }
        guard !isFinished else { return nil }
        isFinished = true
        return run(capacity: 4096, input: nil, whenEmpty: .endOfStream)
    }

    private func run(
        capacity: AVAudioFrameCount,
        input: AVAudioPCMBuffer?,
        whenEmpty: AVAudioConverterInputStatus
    ) -> AVAudioPCMBuffer? {
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return nil }
        var pending = input
        var conversionError: NSError?
        converter.convert(to: output, error: &conversionError) { _, status in
            guard let next = pending else {
                status.pointee = whenEmpty
                return nil
            }
            pending = nil
            status.pointee = .haveData
            return next
        }
        guard conversionError == nil, output.frameLength > 0 else { return nil }
        return output
    }
}
