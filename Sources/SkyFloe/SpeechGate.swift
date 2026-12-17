import AVFoundation

enum VoicePickup: String, CaseIterable {
    case close = "Close"
    case nearby = "Nearby"
    case quiet = "Quiet voice"

    /// Minimum RMS relative to full scale. Proximity is inferred from level,
    /// not from the identity of the speaker.
    var threshold: Float {
        switch self {
        case .close: 0.025
        case .nearby: 0.012
        case .quiet: 0.004
        }
    }
}

/// Serial audio-tap state. A short lookahead preserves the start of words.
/// Emit silence at the original rate while closed, so recognition still
/// observes pauses and its time-indexed segments keep a continuous clock.
final class SpeechGate {
    private struct Block {
        let audio: AVAudioPCMBuffer
        let seconds: Double
        var audible: Bool
    }

    private let pickup: VoicePickup
    private var floor: Float = 0.001
    private var attack: Double = 0
    private var hold: Double = 0
    private var backlog = [Block]()
    private var buffered: Double = 0
    private(set) var isOpen = false

    init(_ pickup: VoicePickup) { self.pickup = pickup }

    func append(_ audio: AVAudioPCMBuffer, rms: Float, send: (AVAudioPCMBuffer) -> Void) {
        let seconds = Double(audio.frameLength) / audio.format.sampleRate
        guard seconds.isFinite, seconds > 0 else { return }
        let value = rms.isFinite ? max(0, rms) : 0
        let threshold = max(pickup.threshold, 3.2 * floor)
        if value < threshold {
            let time = value < floor ? 0.18 : 1.6
            floor += (value - floor) * Float(1 - exp(-seconds / time))
        }
        if !isOpen {
            // Require sustained energy, so one keyboard tap cannot open the mic.
            attack = value >= threshold ? attack + min(seconds, 0.035) : max(0, attack - 2 * seconds)
            if attack >= 0.045 {
                isOpen = true
                hold = 0.27
                for index in backlog.indices { backlog[index].audible = true }
            }
        } else {
            hold = value >= threshold * 0.63 ? 0.27 : hold - seconds
            if hold <= 0 {
                isOpen = false
                attack = 0
            }
        }
        backlog.append(Block(audio: audio, seconds: seconds, audible: isOpen))
        buffered += seconds
        while let first = backlog.first, buffered - first.seconds >= 0.11 || backlog.count > 16 {
            backlog.removeFirst()
            buffered -= first.seconds
            if !first.audible {
                for buffer in UnsafeMutableAudioBufferListPointer(first.audio.mutableAudioBufferList) {
                    if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
                }
            }
            send(first.audio)
        }
    }
}
