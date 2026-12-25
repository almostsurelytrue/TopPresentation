import QuartzCore
import UIKit

@MainActor
final class WindowOverlayPresentation {
    private enum State {
        case idle
        case presenting
        case presented
        case dismissing
        case finished

        var diagnosticIdentifier: String {
            switch self {
            case .idle:
                "idle"
            case .presenting:
                "presenting"
            case .presented:
                "presented"
            case .dismissing:
                "dismissing"
            case .finished:
                "finished"
            }
        }
    }

    private let requestID: UUID
    private let window: UIWindow
    private weak var sourceWindow: UIWindow?
    private let rootViewController: UIViewController
    private let host: PresentationHostViewController
    private let containerView = WindowOverlayContainerView()
    private let backdropView = PresentationBackdropView()
    private var configuration: PresentationConfiguration
    private var state: State = .idle
    private var detachmentWorkItem: DispatchWorkItem?
    private var lifetimeAnchor: WindowOverlayPresentation?
    private var hasAttachedToWindow = false
    private var isCleaningUp = false
    private var presentationAppearanceIsActive = false
    private var dismissalAppearanceIsActive = false
    private var hostAppearanceIsVisible = false
    private var environmentObservers: [NSObjectProtocol] = []
    private var keyboardLease: UUID?

    init?(
        sourceWindow: UIWindow,
        host: PresentationHostViewController,
        configuration: PresentationConfiguration,
        requestID: UUID = UUID()
    ) {
        guard sourceWindow.windowScene != nil,
              sourceWindow.rootViewController != nil
        else { return nil }
        self.requestID = requestID
        window = sourceWindow
        self.sourceWindow = sourceWindow
        rootViewController = WindowOverlayViewController()
        self.host = host
        self.configuration = configuration
        KeyboardSnapshotController.shared.startObserving()
    }

    func present(onPrepared: () -> Void = {}) {
        guard state == .idle else {
            presentationLog.log(
                .default,
                .diagnostic,
                "Window overlay ignored a duplicate presentation request",
                category: .windowOverlay,
                payload: [
                    .requestID(requestID),
                    .string("state", state.diagnosticIdentifier),
                ]
            )
            return
        }
        guard let sourceWindow else {
            presentationLog.log(
                .error,
                .diagnostic,
                "Window overlay lost its source window before presentation",
                category: .windowOverlay,
                payload: [.requestID(requestID)]
            )
            host.presentationDidCancel()
            state = .finished
            return
        }
        state = .presenting
        presentationLog.log(
            .info,
            .action,
            "Window overlay presentation started",
            category: .windowOverlay,
            payload: [
                .requestID(requestID),
                .objectType("targetWindowType", window),
                .objectType("targetRootViewControllerType", rootViewController),
                .objectType("sourceWindowType", sourceWindow),
                .bool("targetWindowHidden", window.isHidden),
                .bool("targetWindowIsKey", window.isKeyWindow),
                .rect("targetWindowBounds", window.bounds),
            ]
        )

        // The overlay needs its own controller hierarchy: a view placed beside
        // the app root cannot belong to a child of that app root.
        rootViewController.view = containerView
        // Attach directly to the app window. Modal presentation would change
        // the source text field's responder state.
        let containerHostView = window
        containerView.frame = containerHostView.bounds
        containerView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        containerView.backgroundColor = .clear
        containerView.isOpaque = false
        // Keyboard capture can force a render during setup. Never expose the
        // destination at full size while measuring or capturing endpoints.
        containerView.isHidden = true
        containerView.layer.zPosition = 10000
        containerView.onLayout = { [weak self] in
            self?.containerDidLayout()
        }
        containerView.onWindowChange = { [weak self] window in
            self?.containerDidMove(to: window)
        }
        containerHostView.addSubview(containerView)
        presentationLog.log(
            .info,
            .state,
            "Window overlay container attached",
            category: .windowOverlay,
            payload: [
                .requestID(requestID),
                .objectType("hostViewType", containerHostView),
                .bool(
                    "containerAttachedToExpectedHost",
                    containerView.superview === containerHostView
                ),
                .bool("containerAttachedToWindow", containerView.window != nil),
            ]
        )
        lifetimeAnchor = self

        backdropView.frame = containerView.bounds
        backdropView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        containerView.addSubview(backdropView)

        let presentationDuration = resolvedDuration(
            configuration.animation.presentationDuration
        )
        host.beginAppearanceTransition(
            true,
            animated: presentationDuration > 0
        )
        presentationAppearanceIsActive = true
        rootViewController.addChild(host)
        host.loadViewIfNeeded()
        host.view.frame = containerView.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        containerView.addSubview(host.view)
        host.didMove(toParent: rootViewController)
        presentationLog.log(
            .debug,
            .state,
            "Window overlay host hierarchy installed",
            category: .windowOverlay,
            payload: [
                .requestID(requestID),
                .bool(
                    "hostAttachedToPresentationRoot",
                    host.parent === rootViewController
                ),
                .bool("hostViewAttached", host.view.superview === containerView),
            ]
        )

        // Use the app window's physical safe area, including the keyboard region.
        host.prepareLayoutForPresentation(
            in: containerView,
            layoutSafeAreaInsets: sourceWindow.safeAreaInsets
        )
        backdropView.prepare(
            effect: configuration.backgroundEffect,
            contentFrame: host.finalContentFrame
        )
        backdropView.applyDematerializedEffects()

        host.onConfigurationChanged = { [weak self] configuration, contentFrame in
            guard let self else { return }
            KeyboardSnapshotController.shared.recheckLiveKeyboard(in: self.window)
            let needsBackdrop = self.configuration.backgroundEffect != configuration.backgroundEffect
            self.configuration = configuration
            guard needsBackdrop else {
                self.backdropView.update(contentFrame: contentFrame)
                return
            }
            self.backdropView.prepare(
                effect: configuration.backgroundEffect,
                contentFrame: contentFrame
            )
            self.backdropView.applyMaterializedEffects()
        }
        host.onAccessibilityAppearanceChanged = { [weak self] configuration, contentFrame in
            guard let self else { return }
            self.configuration = configuration
            self.backdropView.prepare(
                effect: configuration.backgroundEffect,
                contentFrame: contentFrame
            )
            self.backdropView.applyMaterializedEffects()
        }
        host.dismissalHandler = { [weak self] animated in
            self?.dismiss(animated: animated)
        }

        let lease = KeyboardSnapshotController.shared.acquire(in: sourceWindow, below: containerView, host: host) { [weak self] in
            self?.dismissImmediately()
        }

        guard state == .presenting else {
            KeyboardSnapshotController.shared.release(lease)
            return
        }
        keyboardLease = lease
        host.prepareForPresentationAnimation(reduceMotion: shouldReduceMotion)
        UIView.performWithoutAnimation {
            containerView.layoutIfNeeded()
        }

        observeEnvironment()
        presentationLog.log(
            .debug,
            .state,
            "Presentation attached to the source window",
            category: .windowOverlay,
            payload: [
                .requestID(requestID),
                .bool("windowHidden", window.isHidden),
                .bool("windowIsKey", window.isKeyWindow),
            ]
        )
        guard state == .presenting else { return }
        UIView.performWithoutAnimation {
            onPrepared()
            sourceWindow.layoutIfNeeded()
            containerView.isHidden = false
        }
        animatePresentation()
    }

    func cancelImmediately() {
        guard state != .finished else { return }
        presentationLog.log(
            .default,
            .action,
            "Window overlay cancelled immediately",
            category: .windowOverlay,
            payload: [
                .requestID(requestID),
                .string("state", state.diagnosticIdentifier),
            ]
        )
        state = .finished
        host.discardTransitionVisuals()
        cleanupHierarchy()
    }

    func dismissImmediately() {
        guard state != .finished else { return }
        // Finish the state first so interrupted animation completions cannot revive
        // the presentation or deliver a second dismissal callback.
        state = .finished
        host.prepareForImmediateDismissal()
        cleanupHierarchy()
        host.dismissalDidFinish(immediately: true)
    }

    private func animatePresentation() {
        guard state == .presenting else {
            presentationLog.log(
                .debug,
                .state,
                "Window overlay animation callback was abandoned",
                category: .windowOverlay,
                payload: [
                    .requestID(requestID),
                    .string("state", state.diagnosticIdentifier),
                ]
            )
            return
        }

        let reduceMotion = shouldReduceMotion
        let duration = resolvedDuration(configuration.animation.presentationDuration)
        presentationLog.log(
            .debug,
            .action,
            "Window overlay presentation animation started",
            category: .windowOverlay,
            payload: [
                .requestID(requestID),
                .duration(seconds: duration),
                .bool("reduceMotion", reduceMotion),
                .bool("containerAttachedToWindow", containerView.window != nil),
                .rect("containerBounds", containerView.bounds),
                .rect("finalContentFrame", host.finalContentFrame),
            ]
        )
        let animations = { [host, backdropView, reduceMotion] in
            host.applyPresentedState(reduceMotion: reduceMotion)
            backdropView.applyMaterializedEffects()
        }
        let completion: (Bool) -> Void = { [weak self] finished in
            guard let self, self.state == .presenting else { return }
            self.finishPresentationAppearance()
            guard finished else {
                presentationLog.log(
                    .error,
                    .diagnostic,
                    "Window overlay presentation animation did not finish",
                    category: .windowOverlay,
                    payload: [
                        .requestID(self.requestID),
                        .bool("containerAttachedToWindow", self.containerView.window != nil),
                    ]
                )
                self.state = .finished
                self.host.presentationDidCancel()
                self.cleanupHierarchy()
                return
            }
            self.state = .presented
            presentationLog.log(
                .info,
                .state,
                "Window overlay is presented",
                category: .windowOverlay,
                payload: [
                    .requestID(self.requestID),
                    .objectType("attachedWindowType", self.containerView.window),
                    .bool("targetWindowHidden", self.window.isHidden),
                    .bool("targetWindowIsKey", self.window.isKeyWindow),
                    .rect("finalContentFrame", self.host.finalContentFrame),
                ]
            )
            self.host.presentationDidFinish()
        }

        animate(
            duration: duration,
            springDamping: reduceMotion ? nil : configuration.animation.dampingRatio,
            animations: animations,
            completion: completion
        )
    }

    private func dismiss(animated: Bool) {
        guard state == .presented else {
            presentationLog.log(
                .default,
                .diagnostic,
                "Window overlay ignored dismissal outside the presented state",
                category: .windowOverlay,
                payload: [
                    .requestID(requestID),
                    .string("state", state.diagnosticIdentifier),
                    .bool("animated", animated),
                ]
            )
            return
        }
        state = .dismissing

        let reduceMotion = shouldReduceMotion
        let requestedDuration = animated ? configuration.animation.dismissalDuration : 0
        let duration = resolvedDuration(requestedDuration)
        host.prepareForDismissalAnimation(reduceMotion: reduceMotion, animated: duration > 0)
        presentationLog.log(
            .debug,
            .action,
            "Window overlay dismissal animation started",
            category: .windowOverlay,
            payload: [
                .requestID(requestID),
                .duration(seconds: duration),
                .bool("animated", animated),
                .bool("containerAttachedToWindow", containerView.window != nil),
            ]
        )
        host.beginAppearanceTransition(false, animated: duration > 0)
        dismissalAppearanceIsActive = true
        let usesBouncyMatchedElementDismissal =
            !reduceMotion && host.usesBouncyMatchedElementDismissal
        let animations = { [host, backdropView, reduceMotion] in
            host.applyDismissedState(
                reduceMotion: reduceMotion,
                appliesMatchedElements: !usesBouncyMatchedElementDismissal
            )
            backdropView.applyDematerializedEffects()
        }
        let completion: (Bool) -> Void = { [weak self] finished in
            guard let self, self.state == .dismissing else { return }
            self.finishDismissalAppearance()
            if finished {
                // The host moves its source proxy back across the window boundary
                // before its callback lets the coordinator release this presenter.
                self.state = .finished
                presentationLog.log(
                    .info,
                    .state,
                    "Window overlay dismissal animation finished",
                    category: .windowOverlay,
                    payload: [.requestID(self.requestID)]
                )
                self.host.dismissalDidFinish()
                self.cleanupHierarchy()
            } else {
                self.state = .presented
                presentationLog.log(
                    .default,
                    .state,
                    "Window overlay dismissal animation was cancelled",
                    category: .windowOverlay,
                    payload: [.requestID(self.requestID)]
                )
                self.restoreAppearanceAfterCancelledDismissal()
                UIView.performWithoutAnimation {
                    self.host.applyPresentedState(reduceMotion: true)
                    self.backdropView.applyMaterializedEffects()
                    self.containerView.layoutIfNeeded()
                }
                self.host.dismissalDidCancel()
            }
        }

        if usesBouncyMatchedElementDismissal {
            UIView.animate(
                withDuration: duration,
                delay: 0,
                options: [.curveEaseInOut, .beginFromCurrentState],
                animations: animations
            )
            UIView.animate(
                withDuration: duration,
                delay: 0,
                usingSpringWithDamping: configuration.animation.matchedElementDismissalDampingRatio,
                initialSpringVelocity: 0.8,
                options: [.beginFromCurrentState],
                animations: host.applyDismissedMatchedElementState,
                completion: completion
            )
        } else {
            animate(duration: duration, springDamping: nil, animations: animations, completion: completion)
        }
    }

    private func animate(
        duration: TimeInterval,
        springDamping: CGFloat?,
        animations: @escaping () -> Void,
        completion: @escaping (Bool) -> Void
    ) {
        guard duration > 0 else {
            animations()
            completion(true)
            return
        }
        // UIView completes immediately when the only moving parts are the
        // explicit layer animations. Keep the endpoints hidden until those end.
        let waitsForArcs = host.usesMatchedElementArcs
        if waitsForArcs {
            CATransaction.begin()
            CATransaction.setCompletionBlock { completion(true) }
        }
        if let springDamping {
            UIView.animate(
                withDuration: duration,
                delay: 0,
                usingSpringWithDamping: springDamping,
                initialSpringVelocity: 0.15,
                options: [.beginFromCurrentState],
                animations: animations,
                completion: waitsForArcs ? nil : completion
            )
        } else {
            let curve: UIView.AnimationOptions = state == .presenting ? .curveEaseOut : .curveEaseInOut
            UIView.animate(
                withDuration: duration,
                delay: 0,
                options: [curve, .beginFromCurrentState],
                animations: animations,
                completion: waitsForArcs ? nil : completion
            )
        }
        if waitsForArcs { CATransaction.commit() }
    }

    private func cleanupHierarchy() {
        guard !isCleaningUp else { return }
        isCleaningUp = true
        presentationLog.log(
            .debug,
            .action,
            "Cleaning up window overlay hierarchy",
            category: .windowOverlay,
            payload: [
                .requestID(requestID),
                .string("state", state.diagnosticIdentifier),
                .bool("containerAttachedToWindow", containerView.window != nil),
            ]
        )
        detachmentWorkItem?.cancel()
        detachmentWorkItem = nil
        environmentObservers.forEach(NotificationCenter.default.removeObserver)
        environmentObservers.removeAll()
        if presentationAppearanceIsActive || dismissalAppearanceIsActive {
            removeAnimations(in: containerView.layer)
        }
        finishPresentationAppearance()
        finishDismissalAppearance()
        makeHostDisappearIfNeeded()
        host.dismissalHandler = nil
        host.onConfigurationChanged = nil
        host.onAccessibilityAppearanceChanged = nil
        containerView.onLayout = nil
        containerView.onWindowChange = nil

        if host.parent != nil {
            host.willMove(toParent: nil)
        }
        host.viewIfLoaded?.removeFromSuperview()
        if host.parent != nil {
            host.removeFromParent()
        }
        backdropView.removeFromSuperview()
        containerView.removeFromSuperview()
        if let keyboardLease {
            KeyboardSnapshotController.shared.release(keyboardLease)
            self.keyboardLease = nil
        }
        lifetimeAnchor = nil
        presentationLog.log(
            .info,
            .state,
            "Window overlay hierarchy cleaned up",
            category: .windowOverlay,
            payload: [
                .requestID(requestID),
                .bool("targetWindowHidden", window.isHidden),
                .bool("sourceAccessibilityRestored", true),
            ]
        )
    }

    private func removeAnimations(in layer: CALayer) {
        layer.removeAllAnimations()
        for sublayer in layer.sublayers ?? [] {
            removeAnimations(in: sublayer)
        }
    }

    private func containerDidLayout() {
        guard !isCleaningUp, containerView.superview != nil else { return }
        let previousBounds = host.transitionBounds
        host.view.frame = containerView.bounds
        backdropView.frame = containerView.bounds
        host.updateLayoutForContainerChange(
            layoutSafeAreaInsets: sourceWindow?.safeAreaInsets
        )
        if keyboardLease != nil, previousBounds != host.transitionBounds {
            KeyboardSnapshotController.shared.recheckLiveKeyboard(in: window)
        }
        backdropView.update(contentFrame: host.finalContentFrame)
    }

    private func containerDidMove(to window: UIWindow?) {
        if window != nil {
            let wasPreviouslyAttached = hasAttachedToWindow
            detachmentWorkItem?.cancel()
            detachmentWorkItem = nil
            hasAttachedToWindow = true
            if !wasPreviouslyAttached {
                presentationLog.log(
                    .info,
                    .state,
                    "Window overlay container joined a window",
                    category: .windowOverlay,
                    payload: [
                        .requestID(requestID),
                        .objectType("attachedWindowType", window),
                        .string("state", state.diagnosticIdentifier),
                    ]
                )
            }
            return
        }
        guard hasAttachedToWindow, !isCleaningUp else { return }
        // Allow transient hierarchy updates to settle before treating detachment as teardown.
        presentationLog.log(
            .debug,
            .state,
            "Window overlay container detached; checking whether it persists",
            category: .windowOverlay,
            payload: [
                .requestID(requestID),
                .string("state", state.diagnosticIdentifier),
            ]
        )
        detachmentWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.handlePersistentContainerDetachment()
        }
        detachmentWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + 1.0 / 60.0,
            execute: workItem
        )
    }

    private func handlePersistentContainerDetachment() {
        detachmentWorkItem = nil
        guard containerView.window == nil,
              hasAttachedToWindow,
              !isCleaningUp
        else {
            return
        }
        presentationLog.log(
            .error,
            .diagnostic,
            "Window overlay container remained detached from its target window",
            category: .windowOverlay,
            payload: [
                .requestID(requestID),
                .string("state", state.diagnosticIdentifier),
                .bool("targetWindowHidden", window.isHidden),
                .bool("targetWindowIsKey", window.isKeyWindow),
            ]
        )
        switch state {
        case .presenting:
            state = .finished
            finishPresentationAppearance()
            host.presentationDidCancel()
            cleanupHierarchy()
        case .presented:
            host.dismissForEnvironmentChange()
        case .dismissing:
            finishDetachedDismissal()
        case .idle, .finished:
            break
        }
    }

    private func finishDetachedDismissal() {
        guard state == .dismissing else { return }
        presentationLog.log(
            .default,
            .state,
            "Finishing dismissal after window overlay detachment",
            category: .windowOverlay,
            payload: [.requestID(requestID)]
        )
        containerView.layer.removeAllAnimations()
        host.viewIfLoaded?.layer.removeAllAnimations()
        backdropView.layer.removeAllAnimations()
        UIView.performWithoutAnimation {
            host.applyDismissedState(reduceMotion: true)
            backdropView.applyDematerializedEffects()
        }
        finishDismissalAppearance()
        state = .finished
        host.dismissalDidFinish()
        cleanupHierarchy()
    }

    private func finishPresentationAppearance() {
        guard presentationAppearanceIsActive else { return }
        host.endAppearanceTransition()
        presentationAppearanceIsActive = false
        hostAppearanceIsVisible = true
    }

    private func finishDismissalAppearance() {
        guard dismissalAppearanceIsActive else { return }
        host.endAppearanceTransition()
        dismissalAppearanceIsActive = false
        hostAppearanceIsVisible = false
    }

    private func restoreAppearanceAfterCancelledDismissal() {
        guard !hostAppearanceIsVisible else { return }
        host.beginAppearanceTransition(true, animated: false)
        host.endAppearanceTransition()
        hostAppearanceIsVisible = true
    }

    private func makeHostDisappearIfNeeded() {
        guard hostAppearanceIsVisible else { return }
        host.beginAppearanceTransition(false, animated: false)
        host.endAppearanceTransition()
        hostAppearanceIsVisible = false
    }

    private var shouldReduceMotion: Bool {
        UIAccessibility.isReduceMotionEnabled
            || UIAccessibility.prefersCrossFadeTransitions
    }

    private func observeEnvironment() {
        environmentObservers.append(NotificationCenter.default.addObserver(
            forName: UIWindow.didBecomeHiddenNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissImmediately() }
        })
        for name in [UIScene.willDeactivateNotification, UIScene.didDisconnectNotification] {
            environmentObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: window.windowScene, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismissImmediately() }
            })
        }
    }

    private func resolvedDuration(_ requested: TimeInterval) -> TimeInterval {
        let finiteDuration = requested.isFinite ? max(0, requested) : 0
        return shouldReduceMotion ? min(0.18, finiteDuration) : finiteDuration
    }
}

@MainActor
private final class WindowOverlayContainerView: UIView {
    var onLayout: (@MainActor () -> Void)?
    var onWindowChange: (@MainActor (UIWindow?) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowChange?(window)
    }
}

@MainActor
private final class WindowOverlayViewController: UIViewController {
    override var shouldAutomaticallyForwardAppearanceMethods: Bool {
        false
    }
}
