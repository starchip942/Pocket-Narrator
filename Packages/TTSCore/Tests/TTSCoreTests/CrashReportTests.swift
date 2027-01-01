import Foundation
import XCTest
@testable import TTSCore

final class CrashReportTests: XCTestCase {
    /// The shape MetricKit writes: one entry per thread, each frame nested in the one it called.
    private let tree = """
    {"callStackPerThread": true, "callStacks": [
      {"threadAttributed": false, "callStackRootFrames": [{"binaryName": "libsystem_kernel.dylib", "binaryUUID": "AA", "offsetIntoBinaryTextSegment": 1, "address": 11, "sampleCount": 1}]},
      {"threadAttributed": true, "callStackRootFrames": [{"binaryName": "libswiftCore.dylib", "binaryUUID": "BB", "offsetIntoBinaryTextSegment": 20, "address": 12, "sampleCount": 1,
        "subFrames": [{"binaryName": "OfflineVoices", "binaryUUID": "CC", "offsetIntoBinaryTextSegment": 4096, "address": 13, "sampleCount": 1,
          "subFrames": [{"binaryName": "OfflineVoices", "binaryUUID": "CC", "offsetIntoBinaryTextSegment": 8192, "address": 14, "sampleCount": 1}]}]}]}
    ]}
    """

    func testDescribesTheThreadThatCrashed() {
        let text = CrashReport.text(reasons: [("Signal", "5"), ("Termination", nil)], callStackTree: Data(tree.utf8))
        XCTAssertEqual(text, """
        Signal: 5
        Binary: libswiftCore.dylib BB
        Binary: OfflineVoices CC
        0 libswiftCore.dylib + 20
        1 OfflineVoices + 4096
        2 OfflineVoices + 8192
        """)
    }

    func testStillReportsWithoutAReadableStack() {
        XCTAssertEqual(CrashReport.text(reasons: [("Signal", "11")], callStackTree: Data("{".utf8)),
                       "Signal: 11\nNo readable call stack (1 bytes)")
    }

    func testStaysUnderTheServersLimit() {
        let long = CrashReport.text(reasons: [("Termination", String(repeating: "x", count: 20_000))], callStackTree: Data(tree.utf8))
        XCTAssertEqual(long.count, CrashReport.characterLimit)
    }
}
