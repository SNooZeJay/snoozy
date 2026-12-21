import AVFoundation
import XCTest
@testable import Snoozy

final class StreamEQTapTests: XCTestCase {
    func testTapStorageResolvesDirectlyToProcessor() {
        let processor = StreamEQProcessor()
        let storage = Unmanaged.passUnretained(processor).toOpaque()
        XCTAssertTrue(StreamEQProcessor.processor(fromStorage: storage) === processor)
    }

    func testProcessorAppliesPreampToSingleBufferFloatSamples() {
        let frameCount = 32
        let samples = UnsafeMutablePointer<Float>.allocate(capacity: frameCount)
        defer { samples.deallocate() }
        samples.initialize(repeating: 0.5, count: frameCount)

        let bufferList = AudioBufferList.allocate(maximumBuffers: 1)
        defer { free(bufferList.unsafeMutablePointer) }
        bufferList[0] = AudioBuffer(
            mNumberChannels: 1,
            mDataByteSize: UInt32(frameCount * MemoryLayout<Float>.size),
            mData: UnsafeMutableRawPointer(samples)
        )

        let processor = StreamEQProcessor()
        processor.update(
            enabled: true,
            gainsDb: Array(repeating: 0, count: EqualizerBands.count),
            preampDb: -6
        )
        processor.process(
            bufferList: bufferList.unsafeMutablePointer,
            frameCount: frameCount
        )

        let expected = Float(0.5 * pow(10.0, -6.0 / 20.0))
        XCTAssertEqual(samples[0], expected, accuracy: 0.0001)
        XCTAssertEqual(samples[frameCount - 1], expected, accuracy: 0.0001)
    }
}
