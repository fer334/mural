import Foundation
import XCTest
@testable import MuralCore

final class LocalReviewAudioTests: XCTestCase {
    func testCapsAtSixtySecondsWithoutRetainingLaterPackets() {
        var window = LocalReviewAudio()
        window.append(Data([0, 1, 2]))
        XCTAssertTrue(window.pcm.isEmpty)
        window.append(Data(repeating: 0, count: LocalReviewAudio.maxBytes - 2))
        window.append(Data([1, 2, 3, 4]))
        XCTAssertEqual(window.pcm.count, LocalReviewAudio.maxBytes)
        XCTAssertTrue(window.reachedLimit)
        XCTAssertEqual(Array(window.pcm.suffix(2)), [1, 2])
        window.append(Data([5, 6]))
        XCTAssertEqual(Array(window.pcm.suffix(2)), [1, 2])
    }

    func testPCM16ConversionUsesLittleEndianSignedSamples() {
        var bytes = Data([0, 0x80, 0, 0x40, 0xff, 0xff])
        bytes.append(Data(repeating: 0, count: LocalReviewAudio.minimumBytes - bytes.count))
        let floats = LocalReviewAudio.floats(bytes)
        XCTAssertEqual(Array(floats.prefix(3)), [-1, 0.5, -1 / 32_768.0])
        XCTAssertTrue(LocalReviewAudio.floats(Data([0, 0])).isEmpty)
    }
}
