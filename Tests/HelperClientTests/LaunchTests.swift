import XCTest
@testable import HelperClient

/// Starting the helper (requirement 2, and the design ruling's F): node that can't be run is its own outcome, and the
/// launch can be set after the queue is made.
final class LaunchTests: FakeHelperTestCase {
    /// node missing, or not executable: node not found, not unknown. The user is told to fix the node path
    /// (NodeNotFound) instead of something went wrong.
    func testNodeMissingOrNotExecutableIsNodeNotFound() throws {
        let fake = try writePlan([])
        let folder = plan.deletingLastPathComponent()
        let notExecutable = folder.appendingPathComponent("not-executable-node")
        XCTAssertTrue(FileManager.default.createFile(
            atPath: notExecutable.path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o644]
        ))
        for node in [folder.appendingPathComponent("missing-node"), notExecutable] {
            startQueue(launch: HelperLaunch(node: node, helper: fake.helper, environment: fake.environment))
            let sync = ask(.sync, as: node.lastPathComponent)
            wait(for: [sync], timeout: 5)
            XCTAssertEqual(outcome(node.lastPathComponent), .nodeNotFound, node.lastPathComponent)
        }
    }

    /// A launch set after the queue is made takes effect at the next start, and none set is node not found. The app
    /// keeps one queue for its life and finds node later, or again when the setting changes: a second queue would be
    /// a second helper with no order between the two.
    func testALaunchSetAfterInitTakesEffectAtTheNextStart() throws {
        let fake = try writePlan([ok()])
        startQueue(launch: nil)
        let before = ask(.sync, as: "before a launch is set")
        wait(for: [before], timeout: 5)
        queue.setLaunch(fake)
        let after = ask(.sync, as: "after the launch is set")
        wait(for: [after], timeout: 5)

        XCTAssertEqual(outcome("before a launch is set"), .nodeNotFound)
        XCTAssertEqual(outcome("after the launch is set"), .success(nil))
    }
}
