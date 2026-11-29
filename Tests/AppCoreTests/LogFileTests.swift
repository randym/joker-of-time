import XCTest
@testable import AppCore

/// The log is written from several threads at once (the queue's, the driver's, the credential store's, main): every
/// line lands whole and none is lost. Written unserialised, two lines land at the same end, one over the other, and
/// the log the user sends with a bug report is missing the lines that would explain it.
final class LogFileTests: XCTestCase {
    func testLinesWrittenFromEightThreadsAtOnceAllLandWhole() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("test.log")
        let log = LogFile(url: url)
        let (threads, linesEach) = (8, 25)
        let filler = String(repeating: "x", count: 40)

        DispatchQueue.concurrentPerform(iterations: threads) { thread in
            for line in 0..<linesEach {
                log.write("thread \(thread) line \(line) \(filler)", loggedAt: Date())
            }
        }

        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, threads * linesEach)
        var written = Set<String>()
        for line in lines {
            let words = line.split(separator: " ").map(String.init)
            guard words.count == 6, words[1] == "thread", words[3] == "line", words[5] == filler else {
                return XCTFail("a line not whole: \(line)")
            }
            written.insert("\(words[2]) \(words[4])")
        }
        XCTAssertEqual(written.count, threads * linesEach, "each line once")
    }
}
