import Foundation
@preconcurrency import AVFoundation
import MediaToolbox

/// Immutable parameter snapshots are copied once per render buffer. UI work,
/// persistence and audio decoding never run on the audio render thread.
final class EqualizerParameters: @unchecked Sendable {
    static let shared = EqualizerParameters()
    private let lock = NSLock()
    private var enabled = false
    private var gains = [Float](repeating: 0, count: 10)

    func update(enabled: Bool, gains: [Float]) {
        lock.lock()
        self.enabled = enabled
        self.gains = gains.prefix(10).map { $0.isFinite ? max(-12, min(12, $0)) : 0 }
        lock.unlock()
    }

    func snapshot() -> (Bool, [Float])? {
        guard lock.try() else { return nil }
        defer { lock.unlock() }
        return (enabled, gains)
    }
}

final class EqualizerTapContext {
    static let frequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    var format = AudioStreamBasicDescription()
    var filters = [[BiquadFilter]]()
    var previousGains = [Float]()
    private var enabled = false

    func prepare(_ format: AudioStreamBasicDescription) {
        self.format = format
        filters = (0..<Int(format.mChannelsPerFrame)).map { _ in (0..<10).map { _ in BiquadFilter() } }
        previousGains = []
    }

    func process(_ buffers: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        guard format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32 else { return }
        let snapshot = EqualizerParameters.shared.snapshot()
        let gains = snapshot?.1 ?? previousGains
        if let newEnabled = snapshot?.0 { enabled = newEnabled }
        guard enabled, gains.count == 10 else { return }
        if previousGains != gains {
            for channel in filters.indices {
                for band in 0..<10 {
                    filters[channel][band].configurePeaking(frequency: min(Self.frequencies[band], Float(format.mSampleRate) * 0.45), sampleRate: Float(format.mSampleRate), gainDb: gains[band])
                }
            }
            previousGains = gains
        }
        let list = UnsafeMutableAudioBufferListPointer(buffers)
        let nonInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        for (bufferIndex, buffer) in list.enumerated() {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let channels = Int(buffer.mNumberChannels)
            let available = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            for frame in 0..<frames {
                for channel in 0..<channels {
                    let index = frame * channels + channel
                    let filterChannel = nonInterleaved ? bufferIndex : channel
                    guard index < available, filters.indices.contains(filterChannel) else { continue }
                    var sample = data[index]
                    for band in 0..<10 { sample = filters[filterChannel][band].process(sample: sample) }
                    data[index] = sample.isFinite ? max(-1, min(1, sample)) : 0
                }
            }
        }
    }
}

enum EqualizerAudioTap {
    static func makeMix(for track: AVAssetTrack) throws -> AVAudioMix {
        let context = Unmanaged.passRetained(EqualizerTapContext())
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: context.toOpaque(),
            init: { _, info, storage in storage.pointee = info },
            finalize: { tap in Unmanaged<EqualizerTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: { tap, _, format in
                Unmanaged<EqualizerTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().prepare(format.pointee)
            },
            unprepare: { _ in },
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut)
                guard status == noErr else { framesOut.pointee = 0; return }
                Unmanaged<EqualizerTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().process(buffers, frames: Int(framesOut.pointee))
            }
        )
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &tap)
        guard status == noErr, let tap else {
            context.release()
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        let input = AVMutableAudioMixInputParameters(track: track)
        input.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [input]
        return mix
    }
}
