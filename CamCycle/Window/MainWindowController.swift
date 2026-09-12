import AppKit
import Combine
import SwiftUI

/// Hosts the one main window.
///
/// Owning the `NSWindow` is what makes the shell behaviours plain: the same
/// window is reopened rather than a second one created, appearance is set
/// per window so the system menus keep the system look, and the preview is
/// switched off from the window's own occlusion and miniaturisation events
/// rather than guessed from SwiftUI's view lifecycle.
final class MainWindowController: NSWindowController, NSWindowDelegate {

    private static let frameAutosaveName = "CamCycleMainWindow"
    private static let minimumContentSize = NSSize(width: 920, height: 620)
    private static let defaultContentSize = NSSize(width: 1100, height: 760)

    private let model: AppModel
    private let windowState: WindowState
    private var cancellables: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []

    init(model: AppModel, windowState: WindowState) {
        self.model = model
        self.windowState = windowState

        let hosting = NSHostingController(rootView: MainWindowView(model: model, windowState: windowState))
        // The window, not the SwiftUI content, decides the size; otherwise the
        // content's intrinsic size fights the user's resizing.
        hosting.sizingOptions = []

        let window = NSWindow(contentViewController: hosting)
        window.title = "CamCycle"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentMinSize = Self.minimumContentSize
        window.setContentSize(Self.defaultContentSize)
        window.center()
        // A new name on purpose: the 1.x settings frame is 520 pt wide and
        // would violate the new minimum.
        window.setFrameAutosaveName(Self.frameAutosaveName)

        super.init(window: window)
        window.delegate = self

        applyAppearance(followsSystem: model.followsSystemAppearance)
        model.$followsSystemAppearance
            .dropFirst()
            .sink { [weak self] follows in self?.applyAppearance(followsSystem: follows) }
            .store(in: &cancellables)

        // `@Published` emits before the property changes, so the new value is
        // taken from the publisher rather than read back.
        windowState.$previewCollapsed
            .dropFirst()
            .sink { [weak self] collapsed in self?.updatePreviewActivity(previewCollapsed: collapsed) }
            .store(in: &cancellables)

        let center = NotificationCenter.default
        for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
            observers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.updatePreviewActivity()
                })
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MainWindowController is created in code")
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: Showing

    /// Brings the window to the front, activating the app first: from the
    /// status item or the Dock, CamCycle is not the active app.
    func show(section: AppSection? = nil) {
        if let section {
            windowState.section = section
        }
        NSApp.activate()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        updatePreviewActivity()
    }

    /// Window-level, not app-level, so the status item menu, the Dock menu
    /// and system dialogs keep the system look.
    func applyAppearance(followsSystem: Bool) {
        window?.appearance = followsSystem ? nil : NSAppearance(named: .darkAqua)
    }

    // MARK: Preview activity

    /// The preview costs the pipeline a wrapper and an enqueue per frame, so
    /// it runs only while someone could be looking at it.
    private func updatePreviewActivity(previewCollapsed: Bool? = nil) {
        guard let window else { return }
        let collapsed = previewCollapsed ?? windowState.previewCollapsed
        let active =
            window.isVisible
            && window.occlusionState.contains(.visible)
            && !window.isMiniaturized
            && !NSApp.isHidden
            && !collapsed
        model.setPreviewActive(active)
    }

    // MARK: NSWindowDelegate

    /// The user may have just come back from System Settings.
    func windowDidBecomeKey(_ notification: Notification) {
        model.refreshEnvironment()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        updatePreviewActivity()
    }

    func windowWillMiniaturize(_ notification: Notification) {
        model.setPreviewActive(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        updatePreviewActivity()
    }

    /// Still visible at this point; the state is read once the close has
    /// gone through.
    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in self?.updatePreviewActivity() }
    }
}
