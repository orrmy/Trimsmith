import AppKit
import OSLog

/// Routes Finder/Dock opens to the single editor and coordinates cancellation before quitting.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let lifecycleLog = Logger(subsystem: "org.trimsmith", category: "lifecycle")
    /// Records event ordering without filenames; optional call stacks identify unexpected quit callers.
    static func traceLifecycle(_ event: String, includeStack: Bool = false) {
        lifecycleLog.notice("\(event, privacy: .public)")
        if includeStack {
            let stack = Thread.callStackSymbols.prefix(24).joined(separator: "\n")
            lifecycleLog.notice("\(stack, privacy: .public)")
        }
    }
    weak var editor: EditorModel? {
        didSet {
            if let pendingURLs, editor != nil {
                self.pendingURLs = nil
                openURLs(pendingURLs)
            }
        }
    }
    private var pendingURLs: [URL]?
    private var terminating = false
    private var terminationApproved = false
    var makeEditorWindow: (() -> NSWindowController)?
    private(set) var editorWindowController: NSWindowController?

    /// Creates the AppKit-owned editor after launch, independent of SwiftUI scene routing.
    func applicationDidFinishLaunching(_ notification: Notification) { showEditorWindow() }

    /// Restores the same editor on Dock activation instead of creating another shared-player view.
    func showEditorWindow() {
        if editorWindowController == nil { editorWindowController = makeEditorWindow?() }
        guard let controller = editorWindowController else { return }
        controller.window?.delegate = self
        if controller.window?.isMiniaturized == true { controller.window?.deminiaturize(nil) }
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Handles a Dock click when the existing editor has been hidden or minimized.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showEditorWindow()
        return false
    }

    /// An explicit editor close uses the same save decision as Quit; sheets never trigger Quit.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === editorWindowController?.window else { return true }
        if terminationApproved { return true }
        Self.traceLifecycle("Explicit editor close requested")
        NSApp.terminate(nil)
        return false
    }

    /// Forwards the system’s file-open event to the existing editing session.
    func application(_ application: NSApplication, open urls: [URL]) {
        Self.traceLifecycle("System file-open event: \(urls.count) URL(s)")
        showEditorWindow()
        openURLs(urls)
    }

    /// Queues early launch events until the editor attaches, then opens one source at a time.
    func openURLs(_ urls: [URL]) {
        guard !urls.isEmpty, !terminating, !terminationApproved else { return }
        guard let editor else { pendingURLs = urls; return }
        guard urls.count == 1 else {
            editor.error = "Open one video at a time. Trimsmith keeps segments from a single source file."
            return
        }
        editor.open(urls[0])
    }
    /// Transient window changes during external events must never terminate an editing session.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        Self.traceLifecycle("Last window closed", includeStack: true)
        return false
    }
    /// Keeps AppKit's quit request pending while asynchronous sheets review edits and cleanup runs.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Self.traceLifecycle("Termination requested: approved=\(terminationApproved), pending=\(terminating)", includeStack: true)
        if terminationApproved { return .terminateNow }
        guard !terminating else { return .terminateLater }
        terminating = true
        Task {
            guard await editor?.confirmDiscardChanges() ?? true else {
                Self.traceLifecycle("Termination cancelled by editing session")
                terminating = false
                sender.reply(toApplicationShouldTerminate: false)
                return
            }
            pendingURLs = nil
            await editor?.shutdown()
            terminationApproved = true
            Self.traceLifecycle("Termination approved after cleanup")
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    /// Distinguishes a normal quit from a process crash in local diagnostic logs.
    func applicationWillTerminate(_ notification: Notification) { Self.traceLifecycle("Application will terminate normally") }
}
