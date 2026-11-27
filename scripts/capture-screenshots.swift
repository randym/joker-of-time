#!/usr/bin/env swift

// Captures the READMEs' screenshots, en and ja, from a production build opened in screenshot mode: the app shows each
// screen as a sample and answers with its window's number, which screencapture takes. scripts/README-screenshots.md
// says how to run it.

import AppKit

let bundleIdentifier = "io.github.randym.JokerOfTime"
let captureApp = "dist/JokerOfTime.app"
let screenshotsFolder = "docs/screenshots"
let locales = ["en", "ja"]
/// The screens the READMEs show, captured when none is named.
let readmeScreens = ["settings", "start-work", "stop-work-on-time", "stop-work-late", "stop-work-early"]

/// What the capture's app has said: that its launch is ready, and the window each screen it showed is in.
final class AppReplies: NSObject {
    var isReady = false
    var windowNumbers: [String: Int] = [:]

    func listen() {
        let center = DistributedNotificationCenter.default()
        // Never held back: the capture waits on each of these.
        center.addObserver(
            self, selector: #selector(ready), name: Notification.Name("JokerOfTimeScreenshotReady"), object: nil,
            suspensionBehavior: .deliverImmediately
        )
        center.addObserver(
            self, selector: #selector(shown(_:)), name: Notification.Name("JokerOfTimeScreenshotShown"), object: nil,
            suspensionBehavior: .deliverImmediately
        )
    }

    @objc func ready() {
        isReady = true
    }

    @objc func shown(_ reply: Notification) {
        guard let screen = reply.userInfo?["screen"] as? String,
              let windowNumber = reply.userInfo?["windowNumber"] as? Int else { return }
        windowNumbers[screen] = windowNumber
    }
}

let replies = AppReplies()
/// The user's own Joker of Time, when the capture quit it.
var quitUserApp: URL?
var stopSignalSources: [DispatchSourceSignal] = []

/// Runs the run loop, where the app's replies arrive, until the condition holds or the seconds are up.
func wait(seconds: TimeInterval, until condition: () -> Bool) -> Bool {
    let deadline = Date(timeIntervalSinceNow: seconds)
    while !condition(), Date() < deadline {
        RunLoop.current.run(mode: .default, before: min(deadline, Date(timeIntervalSinceNow: 0.1)))
    }
    return condition()
}

/// Runs a tool, its output on this terminal, and answers its exit status.
@discardableResult
func run(_ tool: String, _ arguments: [String]) -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    do {
        try process.run()
    } catch {
        print("Could not run \(tool): \(error.localizedDescription)")
        return -1
    }
    process.waitUntilExit()
    return process.terminationStatus
}

func post(_ request: String, _ userInfo: [String: String]? = nil) {
    DistributedNotificationCenter.default().post(name: Notification.Name(request), object: nil, userInfo: userInfo)
}

/// Quits every running copy of the app and waits up to 10 s for each to end; answers whether all did, and says when
/// one did not.
func quitRunningCopies() -> Bool {
    let ended = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).map { app in
        let processIdentifier = app.processIdentifier
        app.terminate()
        return wait(seconds: 10) { kill(processIdentifier, 0) != 0 }
    }
    guard !ended.contains(false) else {
        print("Joker of Time did not quit in 10 s.")
        return false
    }
    return true
}

/// The capture's end, finished or stopped: its app quit, and the user's app opened again when the capture quit it;
/// answers whether every copy quit. While one still runs the user's app is not opened: its launch's single-instance
/// check would quit it at once and bring that copy forward in its place.
func endCapture() -> Bool {
    guard quitRunningCopies() else {
        print(quitUserApp == nil
              ? "Quit it from its menu."
              : "Quit it from its menu, then open your Joker of Time again.")
        return false
    }
    guard let userApp = quitUserApp else { return true }
    print("Opening your Joker of Time again.")
    run("/usr/bin/open", [userApp.path])
    return true
}

/// A capture stopped part way ends as a finished one does: its app left running would look like the user's, sync
/// nothing, and quit the user's real app each time it is opened.
func endCaptureOnStopSignals() {
    for stopSignal in [SIGINT, SIGTERM, SIGHUP] {
        signal(stopSignal, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: stopSignal, queue: .main)
        source.setEventHandler {
            print("\nStopped: ending the capture.")
            _ = endCapture()
            exit(128 + stopSignal)
        }
        source.resume()
        stopSignalSources.append(source)
    }
}

/// Shows the screen, waits for its window, captures it and closes it; answers whether its image was saved.
func capture(_ screen: String, into folder: String) -> Bool {
    defer { post("JokerOfTimeScreenshotClose") }
    replies.windowNumbers[screen] = nil
    post("JokerOfTimeScreenshotShow", ["screen": screen])
    guard wait(seconds: 10, until: { replies.windowNumbers[screen] != nil }),
          let windowNumber = replies.windowNumbers[screen] else {
        print("  \(screen): no window in 10 s. Is it a screen the app shows? scripts/README-screenshots.md lists them.")
        return false
    }
    // The window draws its first frame, and Settings scrolls to Language, just after it is shown.
    Thread.sleep(forTimeInterval: 0.5)
    let path = "\(folder)/\(screen).png"
    guard run("/usr/sbin/screencapture", ["-x", "-l\(windowNumber)", path]) == 0 else {
        print("  \(screen): screencapture failed.")
        return false
    }
    print("  \(path)")
    return true
}

/// Opens the app in screenshot mode in the locale and captures each screen, leaving the app for the caller to quit;
/// answers those not captured.
func capture(_ screens: [String], in locale: String) -> [String] {
    print("\n\(locale): opening the app in screenshot mode")
    replies.isReady = false
    let arguments = [captureApp, "--args", "-JokerOfTimeScreenshotMode", "YES", "-AppleLanguages", "(\(locale))"]
    guard run("/usr/bin/open", arguments) == 0, wait(seconds: 30, until: { replies.isReady }) else {
        print("  The app did not say it was ready in 30 s: nothing captured in \(locale).")
        return screens.map { "\(locale)/\($0)" }
    }
    return screens.filter { !capture($0, into: "\(screenshotsFolder)/\(locale)") }.map { "\(locale)/\($0)" }
}

/// The images in the locale's folder this run did not write, by screen name; a locale folder that isn't there holds
/// none.
func screensNotRefreshed(in locale: String, captured: Set<String>) -> [String] {
    let folder = URL(fileURLWithPath: "\(screenshotsFolder)/\(locale)")
    let images = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    return images.filter { $0.pathExtension == "png" }
        .map { $0.deletingPathExtension().lastPathComponent }
        .filter { !captured.contains("\(locale)/\($0)") }
        .sorted()
}

/// Lists, per locale, the images this run did not write, with the command that captures them again: an image an
/// earlier run left looks no different from a new one.
func listImagesNotRefreshed(captured: Set<String>) {
    let notRefreshed = locales.map { locale in
        (locale: locale, screens: screensNotRefreshed(in: locale, captured: captured))
    }.filter { !$0.screens.isEmpty }
    guard !notRefreshed.isEmpty else {
        let folders = locales.map { "\(screenshotsFolder)/\($0)/" }.joined(separator: " and ")
        print("\nEvery image in \(folders) is from this run.")
        return
    }
    print("\nNot refreshed by this run:")
    for (locale, oldScreens) in notRefreshed {
        print("  \(screenshotsFolder)/\(locale)/: \(oldScreens.map { "\($0).png" }.joined(separator: ", "))")
    }
    let screensToRefresh = Set(notRefreshed.flatMap { $0.screens }).sorted()
    print("To refresh them: ./scripts/capture-screenshots.swift \(screensToRefresh.joined(separator: " "))")
}

FileManager.default.changeCurrentDirectoryPath(
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().path
)

let named = Array(CommandLine.arguments.dropFirst())
if named.contains("--help") || named.contains("-h") {
    print("""
        Usage: ./scripts/capture-screenshots.swift [screen ...]
        Captures the screens named, or the READMEs' five (\(readmeScreens.joined(separator: ", "))), in en and ja,
        into \(screenshotsFolder)/<locale>/<screen>.png. scripts/README-screenshots.md lists every screen.
        """)
    exit(0)
}
let screens = named.isEmpty ? readmeScreens : named

guard CGPreflightScreenCaptureAccess() else {
    CGRequestScreenCaptureAccess()
    print("""
        Screen Recording is needed to capture windows: allow it for this terminal app in System Settings > Privacy & \
        Security > Screen & System Audio Recording, quit and reopen the terminal, and run the capture again.
        """)
    exit(1)
}

print("Building the production app...")
guard run("./scripts/build-app.sh", ["production"]) == 0 else {
    print("The build failed: nothing captured.")
    exit(1)
}

replies.listen()
endCaptureOnStopSignals()
// A copy running from this capture's own build was left by a capture that was killed: quit, never opened again.
let captureAppPath = URL(fileURLWithPath: captureApp).resolvingSymlinksInPath().path
quitUserApp = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
    .compactMap(\.bundleURL)
    .first { $0.resolvingSymlinksInPath().path != captureAppPath }
if quitUserApp != nil {
    print("Quitting your Joker of Time for the capture; it opens again at the end.")
}

var notCaptured: [String] = []
var copiesQuit = quitRunningCopies()
for locale in locales {
    // While a copy still runs nothing more is opened: a launch would quit at its single-instance check, and an open
    // of the same build would only bring the running copy forward.
    guard copiesQuit else {
        notCaptured += screens.map { "\(locale)/\($0)" }
        continue
    }
    notCaptured += capture(screens, in: locale)
    copiesQuit = quitRunningCopies()
}
let ended = endCapture()
print(notCaptured.isEmpty
      ? "\nCaptured \(screens.count * locales.count) images into \(screenshotsFolder)/."
      : "\nNot captured: \(notCaptured.joined(separator: ", ")).")
listImagesNotRefreshed(
    captured: Set(locales.flatMap { locale in screens.map { "\(locale)/\($0)" } }).subtracting(notCaptured)
)
guard notCaptured.isEmpty, ended else { exit(1) }
