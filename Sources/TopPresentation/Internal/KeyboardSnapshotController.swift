import UIKit

/// Observes the keyboard before a source is tapped. No private framework, window
/// enumeration selector, subclass replacement, or modal presentation is needed.
@MainActor
final class KeyboardSnapshotController {
    static let shared = KeyboardSnapshotController()

    private let windows = NSHashTable<UIWindow>.weakObjects()
    private var observers: [NSObjectProtocol] = []
    private var leases: [UUID: Lease] = [:]
    private var sources: [ObjectIdentifier: SourceState] = [:]
    private var captures: [ObjectIdentifier: Capture] = [:]
    private var isUpdating = false
    private var keyboardIsHiding = false
    private var retryWorkItem: DispatchWorkItem?
    private var captureRetries: [ObjectIdentifier: Int] = [:]

    private struct Lease {
        weak var source: UIWindow?
        weak var overlay: UIView?
        weak var host: PresentationHostViewController?
        let onFailure: @MainActor () -> Void
    }

    private struct SourceState {
        weak var view: UIView?
        let accessibilityHidden: Bool
    }

    @MainActor
    private struct Capture {
        let keyboard: UIWindow
        weak var source: UIWindow?
        let cover: UIView
        let liveContent: SourceState?

        func restore() {
            if let liveContent {
                liveContent.view?.accessibilityElementsHidden = liveContent.accessibilityHidden
            } else {
                keyboard.isHidden = false
            }
            cover.removeFromSuperview()
        }
    }

    var remoteKeyboardWindows: [UIWindow] {
        windows.allObjects
    }

    func startObserving() {
        guard observers.isEmpty else { return }
        observe(UIWindow.didBecomeVisibleNotification) { [weak self] window in
            guard let self, let window else { return }
            self.remember(window)
            self.updateSnapshots()
        }
        observe(UIResponder.keyboardWillShowNotification) { [weak self] _ in
            self?.keyboardIsHiding = false
            self?.updateSnapshots()
        }
        for name in [UIResponder.keyboardDidShowNotification, UIResponder.keyboardDidChangeFrameNotification] {
            observe(name) { [weak self] _ in
                self?.updateSnapshots(refresh: true)
            }
        }
        observe(UIResponder.keyboardWillHideNotification) { [weak self] _ in
            guard let self, !self.isUpdating else { return }
            self.keyboardIsHiding = true
            self.restoreCaptures()
        }
        discoverWindows()
    }

    func acquire(
        in source: UIWindow, below overlay: UIView, host: PresentationHostViewController,
        onFailure: @escaping @MainActor () -> Void
    ) -> UUID {
        startObserving()
        let id = UUID()
        let sourceID = ObjectIdentifier(source)
        if sources[sourceID] == nil, let view = source.rootViewController?.viewIfLoaded {
            sources[sourceID] = SourceState(view: view, accessibilityHidden: view.accessibilityElementsHidden)
            view.accessibilityElementsHidden = true
        }
        leases[id] = Lease(source: source, overlay: overlay, host: host, onFailure: onFailure)
        updateSnapshots()
        return id
    }

    func release(_ id: UUID) {
        guard let lease = leases.removeValue(forKey: id) else { return }
        if leases.isEmpty {
            retryWorkItem?.cancel()
            retryWorkItem = nil
            captureRetries.removeAll()
        }
        if let source = lease.source, !leases.values.contains(where: { $0.source === source }) {
            // Reveal the live keyboard before removing its visual replacement.
            // Keep the guard set: isHidden posts didBecomeVisible synchronously.
            let wasUpdating = isUpdating
            isUpdating = true
            for (key, capture) in Array(captures) where capture.source === source {
                capture.restore()
                captures.removeValue(forKey: key)
            }
            isUpdating = wasUpdating
            if let state = sources.removeValue(forKey: ObjectIdentifier(source)) {
                state.view?.accessibilityElementsHidden = state.accessibilityHidden
            }
        }
    }

    private func observe(_ name: Notification.Name, handler: @escaping @MainActor (UIWindow?) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { notification in
            // Notification can contain non-Sendable userInfo. Only transfer the
            // main-actor-isolated window, keeping delivery synchronous on .main.
            let window = notification.object as? UIWindow
            MainActor.assumeIsolated { handler(window) }
        })
    }

    private func remember(_ window: UIWindow) {
        // This class-name check is the only dependency on UIKit's undocumented
        // keyboard implementation. The returned snapshot is treated as a UIView.
        guard let keyboardClass = NSClassFromString("UIRemoteKeyboardWindow"),
              window.isKind(of: keyboardClass)
        else { return }
        windows.add(window)
    }

    private func discoverWindows() {
        // Covers a source created after the keyboard appeared when UIKit exposes
        // that window through a scene. Notifications also cover remote scenes.
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            scene.windows.forEach(remember)
        }
    }

    // A clear backdrop above a docked keyboard needs only to intercept taps. Keeping the
    // remote surface in place avoids a screen capture and a window visibility swap.
    private func shieldFrame(for lease: Lease, in keyboard: UIWindow) -> CGRect? {
        guard let source = lease.source, let root = source.rootViewController?.viewIfLoaded,
              let host = lease.host, host.canShieldLiveKeyboard,
              keyboard.frame == source.frame, keyboard.bounds == source.bounds
        else { return nil }
        let frame = root.convert(root.keyboardLayoutGuide.layoutFrame, to: source)
        guard frame.isRenderableTransitionFrame,
              frame.height > source.safeAreaInsets.bottom,
              frame.minY >= host.transitionBounds.maxY,
              frame.width >= source.bounds.width - 1,
              abs(frame.maxY - source.bounds.maxY) < 1
        else { return nil }
        return frame
    }

    func recheckLiveKeyboard(in source: UIWindow) {
        if captures.values.contains(where: { $0.source === source && $0.liveContent != nil }) {
            updateSnapshots()
        }
    }

    private func keepKeyboardLive(
        _ keyboard: UIWindow, for lease: Lease, previous: Capture?
    ) -> Bool {
        guard !keyboard.isHidden, previous == nil || previous?.liveContent != nil,
              let frame = shieldFrame(for: lease, in: keyboard),
              let content = keyboard.subviews.first, let host = lease.host
        else { return false }
        if let previous, previous.source === lease.source, previous.liveContent?.view === content,
           previous.cover.superview === keyboard
        {
            if previous.cover.frame != frame { previous.cover.frame = frame }
            return true
        }

        previous?.restore()
        let shield = UIControl(frame: frame)
        shield.accessibilityElementsHidden = true
        shield.accessibilityIdentifier = "TopPresentation.keyboardShield"
        shield.addAction(UIAction { [weak host] _ in host?.keyboardShieldTapped() }, for: .touchUpInside)
        let state = SourceState(view: content, accessibilityHidden: content.accessibilityElementsHidden)
        content.accessibilityElementsHidden = true
        keyboard.addSubview(shield)
        let key = ObjectIdentifier(keyboard)
        captures[key] = Capture(keyboard: keyboard, source: lease.source, cover: shield, liveContent: state)
        captureRetries.removeValue(forKey: key)
        return true
    }

    private func updateSnapshots(refresh: Bool = false) {
        guard !isUpdating, !leases.isEmpty, !keyboardIsHiding else { return }
        isUpdating = true
        defer { isUpdating = false }
        discoverWindows()
        for keyboard in windows.allObjects {
            let key = ObjectIdentifier(keyboard)
            var previous = captures[key]
            guard !keyboard.isHidden || previous != nil, keyboard.alpha > 0 else { continue }
            let candidates = leases.values.filter {
                $0.source?.isKeyWindow == true && $0.source?.windowScene?.activationState == .foregroundActive
                    && $0.overlay?.window === $0.source
            }
            // UIKit may use a separate keyboard scene. Accept an unmatched scene
            // only when the source window is unambiguous.
            let matched = candidates.first { $0.source?.windowScene === keyboard.windowScene }
            let sourceIDs = Set(candidates.compactMap { $0.source.map(ObjectIdentifier.init) })
            guard let lease = matched ?? (sourceIDs.count == 1 ? candidates.first : nil),
                  let source = lease.source,
                  let overlay = source.subviews.first(where: { view in
                      leases.values.contains { $0.source === source && $0.overlay === view }
                  })
            else { continue }
            if candidates.count == 1, keepKeyboardLive(keyboard, for: lease, previous: previous) {
                continue
            }
            // Stacking or changed geometry can move a panel over the keyboard.
            if let live = previous, live.liveContent != nil {
                live.restore()
                captures.removeValue(forKey: key)
                previous = nil
            }
            if let previous, !refresh, previous.source === source {
                keyboard.isHidden = true
                continue
            }
            // A completed keyboard animation or frame change needs a fresh image.
            // Unhide and replace it in the same transaction, without yielding a frame.
            keyboard.isHidden = false
            guard let keyboardContent = keyboard.subviews.first,
                  let frame = snapshotFrame(for: keyboardContent, in: keyboard, relativeTo: source),
                  let snapshot = keyboardContent.snapshotView(
                      afterScreenUpdates: refresh || keyboardContent.layer.presentation() == nil
                  )
            else {
                if previous != nil {
                    keyboard.isHidden = true
                }
                // On the first keyboard appearance UIKit can announce the window
                // before installing/rendering its content. Let that commit finish.
                let attempts = captureRetries[key, default: 0] + 1
                captureRetries[key] = attempts
                if attempts <= 30 {
                    scheduleRetry()
                    continue
                }
                presentationLog.log(.error, .diagnostic, "Keyboard snapshot could not be created", category: .windowOverlay)
                for (id, failedLease) in leases where failedLease.source === source {
                    DispatchQueue.main.async { [weak self] in
                        guard self?.leases[id] != nil else { return }
                        failedLease.onFailure()
                    }
                }
                continue
            }
            captureRetries.removeValue(forKey: key)
            snapshot.frame = frame
            snapshot.isUserInteractionEnabled = false
            snapshot.isAccessibilityElement = false
            snapshot.accessibilityElementsHidden = true
            snapshot.accessibilityIdentifier = "TopPresentation.keyboardSnapshot"
            source.insertSubview(snapshot, belowSubview: overlay)
            captures[key] = Capture(keyboard: keyboard, source: source, cover: snapshot, liveContent: nil)
            keyboard.isHidden = true
            previous?.cover.removeFromSuperview()
        }
    }

    // A remote keyboard can have a separate scene and screen. UIKit then
    // returns CGRect.null for cross-window conversions, even on one phone.
    // Only use local coordinates when both windows share the same geometry.
    private func snapshotFrame(for content: UIView, in keyboard: UIWindow, relativeTo source: UIWindow) -> CGRect? {
        var frame = content.convert(content.bounds, to: source)
        if frame.isNull, keyboard.frame == source.frame, keyboard.bounds == source.bounds {
            frame = content.convert(content.bounds, to: keyboard)
        }
        guard frame.isRenderableTransitionFrame, frame.intersects(source.bounds) else { return nil }
        return frame
    }

    private func scheduleRetry() {
        guard retryWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.retryWorkItem = nil
            self?.updateSnapshots(refresh: true)
        }
        retryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60.0, execute: work)
    }

    private func restoreCaptures() {
        retryWorkItem?.cancel()
        retryWorkItem = nil
        captureRetries.removeAll()
        let wasUpdating = isUpdating
        isUpdating = true
        let previous = captures
        captures.removeAll()
        for capture in previous.values {
            capture.restore()
        }
        isUpdating = wasUpdating
    }
}
