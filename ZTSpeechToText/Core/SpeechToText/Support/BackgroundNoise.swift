import Foundation

/// Tells while recording when the background is about as loud as the voice.
///
/// It compares the quietest and loudest moments of the last three seconds: a voice normally stands far above
/// the pauses between words. With noise 8 dB below the voice most words still came out right (difference
/// about 10 dB); at 2 dB below almost none did (about 5 dB).
struct BackgroundNoise {
    private(set) var isTooLoud = false

    private let samplesPerStep: Int
    private var stepEnergy: Float = 0
    private var stepSamples = 0
    private var levels: [Float] = []

    private static let window = 30
    private static let firstAnswer = 20

    init(sampleRate: Double) {
        samplesPerStep = max(1, Int(sampleRate * 0.1))
    }

    /// Returns the new answer when it changes, otherwise nil.
    mutating func add(_ samples: [Float]) -> Bool? {
        let before = isTooLoud
        for sample in samples {
            stepEnergy += sample * sample
            stepSamples += 1
            guard stepSamples == samplesPerStep else { continue }
            levels.append(10 * log10(max(stepEnergy / Float(stepSamples), 1e-10)))
            if levels.count > Self.window { levels.removeFirst() }
            stepEnergy = 0
            stepSamples = 0
            update()
        }
        return isTooLoud == before ? nil : isTooLoud
    }

    private mutating func update() {
        guard levels.count >= Self.firstAnswer else { return }
        let sorted = levels.sorted()
        let background = sorted[sorted.count / 10]
        let difference = sorted[sorted.count * 9 / 10] - background
        // Speech is about -38 dB on an iPhone. The second pair keeps the message from flickering.
        isTooLoud = isTooLoud
            ? background > -46 && difference < 9
            : background > -44 && difference < 8
    }
}
