import AVFoundation
import Accelerate
import CoreAudio

/// Audio device IDs can change on reconnect. Save only the persistent UID.
struct Microphone: Identifiable, Equatable {
    let id: String
    let name: String
    let device: AudioDeviceID
    let channels: Int

    var defaultChannel: Int {
        // Focusrite's first two channels are a call mix. Channels 7+ may
        // contain loopback audio, which must not become voice commands.
        let vocaster = name.localizedCaseInsensitiveContains("Vocaster One")
            || name.localizedCaseInsensitiveContains("Vocaster Two")
        return vocaster && channels >= 5 ? 5 : 1
    }

    static var systemDefault: AudioDeviceID {
        var address = property(kAudioHardwarePropertyDefaultInputDevice)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return device
    }

    static func available() -> [Microphone] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var devices = property(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &devices, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.stride)
        guard AudioObjectGetPropertyData(system, &devices, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { device -> Microphone? in
            var streams = property(kAudioDevicePropertyStreamConfiguration, scope: kAudioDevicePropertyScopeInput)
            var bytes: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &bytes) == noErr, bytes > 0 else { return nil }
            let buffers = AudioBufferList.allocate(maximumBuffers: Int(bytes) / MemoryLayout<AudioBuffer>.stride + 1)
            defer { free(buffers.unsafeMutablePointer) }
            guard AudioObjectGetPropertyData(device, &streams, 0, nil, &bytes, buffers.unsafeMutablePointer) == noErr else { return nil }
            let channels = buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
            guard channels > 0, let uid = string(device, kAudioDevicePropertyDeviceUID),
                  let name = string(device, kAudioObjectPropertyName) else { return nil }
            return Microphone(id: uid, name: name, device: device, channels: channels)
        }
    }

    private static func property(_ selector: AudioObjectPropertySelector,
                                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = property(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    func select(on input: AVAudioInputNode) throws {
        guard let unit = input.audioUnit else { throw SkyFloeError.voiceUnavailable("Microphone unavailable.") }
        var chosen = device
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                          &chosen, UInt32(MemoryLayout.size(ofValue: chosen)))
        guard status == noErr else {
            throw SkyFloeError.voiceUnavailable("Couldn’t open \(name). Choose a microphone in Settings.")
        }
    }
}

/// Used only from the serial input tap. Extract exactly one microphone channel,
/// then convert it to the format requested by the on-device recognizer.
final class SpeechAudio {
    let channel: Int
    private let mono: AVAudioFormat
    private let output: AVAudioFormat
    private let converter: AVAudioConverter

    init(input: AVAudioFormat, channel: Int, output: AVAudioFormat) throws {
        guard input.commonFormat == .pcmFormatFloat32, input.sampleRate > 0,
              channel > 0, channel <= input.channelCount, output.channelCount == 1,
              let mono = AVAudioFormat(standardFormatWithSampleRate: input.sampleRate, channels: 1),
              let converter = AVAudioConverter(from: mono, to: output) else {
            throw SkyFloeError.voiceUnavailable("Unsupported microphone format. Check the input and channel in Settings.")
        }
        self.channel = channel
        self.mono = mono
        self.output = output
        self.converter = converter
        converter.primeMethod = .none
    }

    func convert(_ buffer: AVAudioPCMBuffer) throws -> (audio: AVAudioPCMBuffer, rms: Float)? {
        let frames = buffer.frameLength
        guard frames > 0 else { return nil }
        guard let channels = buffer.floatChannelData, buffer.format.sampleRate == mono.sampleRate,
              channel <= buffer.format.channelCount,
              let source = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: frames),
              let samples = source.floatChannelData?[0] else { throw ConversionError.invalidInput }
        source.frameLength = frames
        if buffer.format.isInterleaved {
            let stride = Int(buffer.format.channelCount)
            for i in 0..<Int(frames) { samples[i] = channels[0][i * stride + channel - 1] }
        } else {
            samples.update(from: channels[channel - 1], count: Int(frames))
        }
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(frames))
        let count = AVAudioFrameCount(ceil(Double(frames) * output.sampleRate / mono.sampleRate)) + 32
        guard let target = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: count) else {
            throw ConversionError.invalidInput
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: target, error: &error) { _, flag in
            if supplied {
                flag.pointee = .noDataNow
                return nil
            }
            supplied = true
            flag.pointee = .haveData
            return source
        }
        if let error { throw error }
        guard status != .error else { throw ConversionError.invalidInput }
        return target.frameLength == 0 ? nil : (target, rms)
    }

    private enum ConversionError: Error { case invalidInput }
}
