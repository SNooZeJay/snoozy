import AVFoundation
import Foundation

/// Ten-band EQ for AVPlayer streams. AVPlayerNode does not exist in the
/// current SDK, so streamed items cannot enter the engine graph; instead
/// an MTAudioProcessingTap runs the same biquad EQ (same bands, gains, and
/// preamp as the local-file graph) on the decoded stream samples.
final class StreamEQProcessor: @unchecked Sendable {
    struct Coefficients {
        var b0: Float = 1
        var b1: Float = 0
        var b2: Float = 0
        var a1: Float = 0
        var a2: Float = 0
    }

    private struct BandState {
        var x1: Float = 0
        var x2: Float = 0
        var y1: Float = 0
        var y2: Float = 0
    }

    private let lock = NSLock()
    private var isEnabled = false
    private var gainsDb: [Double] = EqualizerLogic.sanitizedGains([])
    private var preampDb: Double = 0
    private var sampleRate: Double = 48_000
    private var coefficients: [Coefficients] = []
    private var preampLinear: Float = 1
    // Filter history per channel (stereo at most from a tap), per band.
    private var states: [[BandState]] = [[], []]

    init() {
        coefficients = Self.makeCoefficients(gainsDb: gainsDb, sampleRate: sampleRate)
    }

    func update(enabled: Bool, gainsDb newGains: [Double], preampDb newPreamp: Double) {
        lock.lock()
        isEnabled = enabled
        gainsDb = EqualizerLogic.sanitizedGains(newGains)
        preampDb = EqualizerLogic.effectivePreampDb(userPreampDb: newPreamp, gainsDb: gainsDb)
        coefficients = Self.makeCoefficients(gainsDb: gainsDb, sampleRate: sampleRate)
        preampLinear = Float(pow(10.0, preampDb / 20.0))
        lock.unlock()
    }

    func prepare(sampleRate newRate: Double) {
        lock.lock()
        if newRate > 0, abs(newRate - sampleRate) > 0.5 {
            sampleRate = newRate
            coefficients = Self.makeCoefficients(gainsDb: gainsDb, sampleRate: sampleRate)
        }
        resetStatesLocked()
        lock.unlock()
    }

    func reset() {
        lock.lock()
        resetStatesLocked()
        lock.unlock()
    }

    private func resetStatesLocked() {
        states = [
            Array(repeating: BandState(), count: EqualizerBands.count),
            Array(repeating: BandState(), count: EqualizerBands.count),
        ]
    }

    /// Runs in the tap process callback. Takes only a short lock to copy the
    /// coefficient set, then processes with preallocated state.
    func process(bufferList: UnsafeMutablePointer<AudioBufferList>, frameCount: Int) {
        lock.lock()
        let enabled = isEnabled
        let coeffs = coefficients
        let preamp = preampLinear
        lock.unlock()
        guard enabled, !coeffs.isEmpty, frameCount > 0 else { return }

        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        let channelCount = buffers.count
        guard channelCount > 0 else { return }

        if channelCount == 1 {
            // Interleaved or mono: stride comes from the buffer byte size.
            let buffer = buffers[0]
            guard let data = buffer.mData else { return }
            let bytesPerFrame = max(UInt32(1), buffer.mDataByteSize / UInt32(frameCount))
            let stride = Int(bytesPerFrame) / MemoryLayout<Float>.size
            guard stride >= 1 else { return }
            let samples = data.assumingMemoryBound(to: Float.self)
            processInterleaved(samples, frameCount: frameCount, stride: stride, channel: 0, coeffs: coeffs, preamp: preamp)
            return
        }

        for channel in 0..<min(2, channelCount) {
            guard let data = buffers[channel].mData else { continue }
            let samples = data.assumingMemoryBound(to: Float.self)
            processInterleaved(samples, frameCount: frameCount, stride: 1, channel: channel, coeffs: coeffs, preamp: preamp)
        }
    }

    private func processInterleaved(
        _ samples: UnsafeMutablePointer<Float>,
        frameCount: Int,
        stride: Int,
        channel: Int,
        coeffs: [Coefficients],
        preamp: Float
    ) {
        lock.lock()
        if states[channel].count != EqualizerBands.count {
            states[channel] = Array(repeating: BandState(), count: EqualizerBands.count)
        }
        var channelStates = states[channel]
        lock.unlock()

        for frame in 0..<frameCount {
            var value = samples[frame * stride]
            for band in coeffs.indices {
                let c = coeffs[band]
                var s = channelStates[band]
                let y = c.b0 * value + c.b1 * s.x1 + c.b2 * s.x2 - c.a1 * s.y1 - c.a2 * s.y2
                s.x2 = s.x1
                s.x1 = value
                s.y2 = s.y1
                s.y1 = y
                channelStates[band] = s
                value = y
            }
            samples[frame * stride] = value * preamp
        }

        lock.lock()
        states[channel] = channelStates
        lock.unlock()
    }

    private static func makeCoefficients(gainsDb: [Double], sampleRate: Double) -> [Coefficients] {
        let gains = EqualizerLogic.sanitizedGains(gainsDb)
        let rate = sampleRate > 0 ? sampleRate : 48_000
        return EqualizerBands.frequencies.enumerated().map { index, frequency in
            let gainDb = gains.indices.contains(index) ? gains[index] : 0
            guard abs(gainDb) > 0.001 else { return Coefficients() }
            // RBJ peaking EQ, Q for a one-octave band (matches the engine EQ
            // bandwidth of 1.0 octave).
            let a = pow(10.0, gainDb / 40.0)
            let w0 = 2.0 * Double.pi * min(frequency, rate * 0.49) / rate
            let alpha = sin(w0) / (2.0 * 1.4142)
            let cosW0 = cos(w0)
            let b0 = 1.0 + alpha * a
            let b1 = -2.0 * cosW0
            let b2 = 1.0 - alpha * a
            let a0 = 1.0 + alpha / a
            let a1 = -2.0 * cosW0
            let a2 = 1.0 - alpha / a
            return Coefficients(
                b0: Float(b0 / a0),
                b1: Float(b1 / a0),
                b2: Float(b2 / a0),
                a1: Float(a1 / a0),
                a2: Float(a2 / a0)
            )
        }
    }

    /// Tap storage holds the `StreamEQProcessor` pointer itself (see
    /// `streamEQInit`); cast it back directly instead of dereferencing the
    /// object's first word.
    static func processor(fromStorage storage: UnsafeMutableRawPointer) -> StreamEQProcessor {
        Unmanaged<StreamEQProcessor>.fromOpaque(storage).takeUnretainedValue()
    }

    func makeTap() -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passUnretained(self).toOpaque(),
            init: streamEQInit,
            finalize: { _ in },
            prepare: streamEQPrepare,
            unprepare: { _ in },
            process: streamEQProcess
        )
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects,
            &tap
        )
        guard status == noErr else { return nil }
        return tap
    }
}

private func streamEQProcessor(from tap: MTAudioProcessingTap) -> StreamEQProcessor? {
    let storage = MTAudioProcessingTapGetStorage(tap)
    return StreamEQProcessor.processor(fromStorage: storage)
}

private func streamEQInit(
    tap: MTAudioProcessingTap,
    clientInfo: UnsafeMutableRawPointer?,
    tapStorageOut: UnsafeMutablePointer<UnsafeMutableRawPointer?>
) {
    tapStorageOut.pointee = clientInfo
}

private func streamEQPrepare(
    tap: MTAudioProcessingTap,
    maxFrames: CMItemCount,
    format: UnsafePointer<AudioStreamBasicDescription>
) {
    guard let processor = streamEQProcessor(from: tap) else { return }
    processor.prepare(sampleRate: format.pointee.mSampleRate)
}

private func streamEQProcess(
    tap: MTAudioProcessingTap,
    numberFrames: CMItemCount,
    flags: MTAudioProcessingTapFlags,
    bufferListInOut: UnsafeMutablePointer<AudioBufferList>,
    numberFramesOut: UnsafeMutablePointer<CMItemCount>,
    flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>
) {
    let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut, flagsOut, nil, numberFramesOut)
    guard status == noErr else {
        numberFramesOut.pointee = 0
        return
    }
    guard let processor = streamEQProcessor(from: tap) else { return }
    if flagsOut.pointee & kMTAudioProcessingTapFlag_StartOfStream != 0 {
        processor.reset()
    }
    processor.process(bufferList: bufferListInOut, frameCount: numberFramesOut.pointee)
}
