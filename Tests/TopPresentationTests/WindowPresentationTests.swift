import SwiftUI
import Testing
import UIKit
@_spi(PresentationInternals) @testable import TopPresentation

@Suite("Window snapshot presentation", .serialized)
@MainActor
struct WindowPresentationTests {
    @Test
    func `A presentation requires a source window scene`() {
        let sourceWindow = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        sourceWindow.rootViewController = UIViewController()
        let configuration = PresentationConfiguration()
        let host = makeHost(in: sourceWindow, configuration: configuration)

        let presentation = WindowOverlayPresentation(
            sourceWindow: sourceWindow,
            host: host,
            configuration: configuration
        )

        #expect(presentation == nil)
        #expect(host.parent == nil)
        #expect(!host.isViewLoaded)
        #expect(sourceWindow.rootViewController?.presentedViewController == nil)
    }

    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1")
    )
    func `The overlay uses the app window and leaves text-input focus in the source`() async throws {
        try await withSourceWindow { sourceWindow in
            let root = try #require(sourceWindow.rootViewController)
            let textField = UITextField(frame: CGRect(x: 20, y: 100, width: 200, height: 44))
            root.view.addSubview(textField)
            #expect(textField.becomeFirstResponder())

            var configuration = PresentationConfiguration(haptics: .none)
            configuration.animation.presentationDuration = 0
            configuration.animation.dismissalDuration = 0
            let host = makeHost(in: sourceWindow, configuration: configuration)
            let presentation = try #require(WindowOverlayPresentation(
                sourceWindow: sourceWindow,
                host: host,
                configuration: configuration
            ))
            defer { presentation.cancelImmediately() }
            var didPresent = false
            var dismissalCount = 0
            host.onPresentationFinished = { didPresent = true }
            host.onDismissalCompleted = { _ in dismissalCount += 1 }

            presentation.present()
            for _ in 0 ..< 40 where !didPresent {
                try await Task.sleep(for: .milliseconds(50))
            }
            #expect(didPresent)
            let window = try #require(host.view.window)
            #expect(window === sourceWindow)
            #expect(host.view.superview?.superview === sourceWindow)
            #expect(root.presentedViewController == nil)
            #expect(sourceWindow.isKeyWindow)
            #expect(textField.isFirstResponder)
            #expect(root.view.accessibilityElementsHidden)

            host.dismissFromBinding()

            #expect(dismissalCount == 1)
            #expect(!window.isHidden)
            #expect(host.parent == nil)
            #expect(host.view.window == nil)
            #expect(textField.isFirstResponder)
            #expect(!root.view.accessibilityElementsHidden)
        }
    }

    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"),
        arguments: [true, false]
    )
    func `Clear panels above the keyboard keep its live surface and restore interaction`(stack: Bool) async throws {
        try await withSourceWindow { window in
            let root = try #require(window.rootViewController)
            let field = UITextField(frame: CGRect(x: 20, y: 80, width: 200, height: 44))
            root.view.addSubview(field)
            #expect(field.becomeFirstResponder())
            try await waitForKeyboard(in: root.view)
            let keyboard = try #require(KeyboardSnapshotController.shared.remoteKeyboardWindows.first { !$0.isHidden })
            let content = try #require(keyboard.subviews.first)
            let wasHidden = content.accessibilityElementsHidden
            let configuration = PresentationConfiguration(
                backgroundEffect: .none, haptics: .none,
                animation: .init(
                    presentationDuration: 0, dismissalDuration: 0, dampingRatio: 1,
                    sourceTransition: .hidden, containerTransition: .fade
                )
            )
            let host = makeHost(in: window, configuration: configuration)
            let panel = try #require(WindowOverlayPresentation(sourceWindow: window, host: host, configuration: configuration))
            defer { panel.cancelImmediately() }
            panel.present()
            let shield = try #require(keyboard.subviews
                .first { $0.accessibilityIdentifier == "TopPresentation.keyboardShield" } as? UIControl)
            #expect(!keyboard.isHidden)
            #expect(!window.subviews.contains { $0.accessibilityIdentifier == "TopPresentation.keyboardSnapshot" })
            #expect(content.accessibilityElementsHidden)
            #expect(keyboard.hitTest(shield.center, with: nil) === shield)
            #expect(host.finalContentFrame.maxY <= shield.frame.minY)
            if stack {
                let second = try #require(WindowOverlayPresentation(
                    sourceWindow: window, host: makeHost(in: window, configuration: configuration), configuration: configuration
                ))
                defer { second.cancelImmediately() }
                second.present()
                #expect(shield.superview == nil)
                #expect(keyboard.isHidden)
                #expect(window.subviews.contains { $0.accessibilityIdentifier == "TopPresentation.keyboardSnapshot" })
                second.dismissImmediately()
                panel.dismissImmediately()
            } else {
                shield.sendActions(for: .touchUpInside)
            }
            #expect(host.view.window == nil)
            #expect(!keyboard.isHidden)
            #expect(shield.superview == nil)
            #expect(content.accessibilityElementsHidden == wasHidden)
            #expect(field.isFirstResponder)
        }
    }

    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"),
        arguments: [true, false]
    )
    func `The overlay intercepts keyboard hit testing regardless of which appears first`(keyboardAppearsFirst: Bool) async throws {
        try await withSourceWindow { sourceWindow in
            let root = try #require(sourceWindow.rootViewController)
            let keyboardGuide = root.view.keyboardLayoutGuide
            let textField = UITextField(frame: CGRect(x: 20, y: 100, width: 200, height: 44))
            root.view.addSubview(textField)
            var originalKeyboardClass: AnyClass?
            var originalAccessibility: [(UIView, Bool)] = []
            if keyboardAppearsFirst {
                #expect(textField.becomeFirstResponder())
                try await waitForKeyboard(in: root.view)
                let keyboardWindow = try #require(KeyboardSnapshotController.shared.remoteKeyboardWindows.first { !$0.isHidden })
                originalKeyboardClass = object_getClass(keyboardWindow)
                let keyboardContent = try #require(keyboardWindow.subviews.first)
                @MainActor
                func captureAccessibility(_ view: UIView) {
                    originalAccessibility.append((view, view.accessibilityElementsHidden))
                    view.subviews.forEach(captureAccessibility)
                }
                captureAccessibility(keyboardContent)
            }

            var configuration = PresentationConfiguration(haptics: .none)
            configuration.animation.presentationDuration = 0
            configuration.animation.dismissalDuration = 0
            let host = makeHost(
                in: sourceWindow,
                configuration: configuration,
                sourceFrame: CGRect(x: 20, y: sourceWindow.bounds.maxY - 180, width: 44, height: 44)
            )
            let presentation = try #require(WindowOverlayPresentation(
                sourceWindow: sourceWindow,
                host: host,
                configuration: configuration
            ))
            defer { presentation.cancelImmediately() }
            var didPresent = false
            host.onPresentationFinished = { didPresent = true }
            presentation.present()
            for _ in 0 ..< 40 where !didPresent {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(didPresent)
            if !keyboardAppearsFirst {
                #expect(textField.becomeFirstResponder())
                try await waitForKeyboard(in: root.view)
            }

            let window = try #require(host.view.window)
            let keyboardWindow = try #require(KeyboardSnapshotController.shared.remoteKeyboardWindows.first)
            #expect(keyboardWindow.isHidden)
            let snapshot = try #require(sourceWindow.subviews.first { $0.accessibilityIdentifier == "TopPresentation.keyboardSnapshot" })
            #expect(!snapshot.isUserInteractionEnabled)
            #expect(snapshot.accessibilityElementsHidden)
            #expect(snapshot.frame.intersects(root.view.convert(keyboardGuide.layoutFrame, to: sourceWindow)))
            let contentFrame = host.view.convert(host.finalContentFrame, to: root.view)
            // Require actual keyboard overlap: preserving first responder alone
            // does not catch a presentation rendered behind the keyboard.
            #expect(keyboardGuide.layoutFrame.height > 100)
            #expect(contentFrame.intersects(keyboardGuide.layoutFrame))
            #expect(window === sourceWindow)
            // Exercise the app window's hit-test path across the key
            // area, both inside and outside content. A high numeric level alone
            // does not establish ordering over UIKit's remote keyboard surface.
            let keyboardFrame = keyboardGuide.layoutFrame
            for column in 0 ..< 10 {
                for row in 0 ..< 4 {
                    let point = CGPoint(
                        x: keyboardFrame.minX + keyboardFrame.width * (CGFloat(column) + 0.5) / 10,
                        y: keyboardFrame.minY + keyboardFrame.height * (CGFloat(row) + 0.5) / 4
                    )
                    let hit = sourceWindow.hitTest(root.view.convert(point, to: sourceWindow), with: nil)
                    #expect(
                        hit?.isDescendant(of: host.view) == true,
                        "Keyboard point \(point) reached \(String(describing: hit))"
                    )
                }
            }
            #expect(window.isKeyWindow)
            #expect(sourceWindow.isKeyWindow)
            #expect(textField.isFirstResponder)

            host.dismissFromBinding()
            #expect(host.view.window == nil)
            #expect(!keyboardWindow.isHidden)
            #expect(snapshot.superview == nil)
            #expect(textField.isFirstResponder)
            #expect(!root.view.accessibilityElementsHidden)
            if let originalKeyboardClass {
                #expect(object_getClass(keyboardWindow) === originalKeyboardClass)
            }
            for (view, wasHidden) in originalAccessibility {
                #expect(view.accessibilityElementsHidden == wasHidden)
            }
        }
    }

    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"),
        arguments: [true, false]
    )
    func `Overlapping overlays restore the keyboard and accessibility only after the last dismissal`(
        dismissFirstCreated: Bool
    ) async throws {
        try await withSourceWindow { sourceWindow in
            let root = try #require(sourceWindow.rootViewController)
            let field = UITextField(frame: CGRect(x: 20, y: 100, width: 200, height: 44))
            root.view.addSubview(field)
            #expect(field.becomeFirstResponder())
            try await waitForKeyboard(in: root.view)
            let keyboard = try #require(KeyboardSnapshotController.shared.remoteKeyboardWindows.first { !$0.isHidden })
            let originalSubviews = sourceWindow.subviews.count
            // Also verify restoration of a preexisting accessibility setting.
            root.view.accessibilityElementsHidden = dismissFirstCreated
            var configuration = PresentationConfiguration(haptics: .none)
            configuration.animation.presentationDuration = 0
            let first = try #require(WindowOverlayPresentation(
                sourceWindow: sourceWindow, host: makeHost(in: sourceWindow, configuration: configuration), configuration: configuration
            ))
            let second = try #require(WindowOverlayPresentation(
                sourceWindow: sourceWindow, host: makeHost(in: sourceWindow, configuration: configuration), configuration: configuration
            ))
            defer { first.cancelImmediately()
                second.cancelImmediately()
            }
            first.present()
            second.present()
            try await Task.sleep(for: .milliseconds(100))
            #expect(keyboard.isHidden)
            #expect(sourceWindow.subviews.filter { $0.accessibilityIdentifier == "TopPresentation.keyboardSnapshot" }.count == 1)
            (dismissFirstCreated ? first : second).dismissImmediately()
            #expect(keyboard.isHidden)
            #expect(root.view.accessibilityElementsHidden)
            #expect(field.isFirstResponder)
            (dismissFirstCreated ? second : first).dismissImmediately()
            #expect(!keyboard.isHidden)
            #expect(root.view.accessibilityElementsHidden == dismissFirstCreated)
            #expect(sourceWindow.subviews.count == originalSubviews)
            #expect(field.isFirstResponder)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"))
    func `Scene deactivation restores a captured keyboard during opening`() async throws {
        try await withSourceWindow { sourceWindow in
            let root = try #require(sourceWindow.rootViewController)
            let field = UITextField(frame: CGRect(x: 20, y: 100, width: 200, height: 44))
            root.view.addSubview(field)
            #expect(field.becomeFirstResponder())
            try await waitForKeyboard(in: root.view)
            let keyboard = try #require(KeyboardSnapshotController.shared.remoteKeyboardWindows.first { !$0.isHidden })
            var configuration = PresentationConfiguration(haptics: .none)
            configuration.animation.presentationDuration = 1
            let host = makeHost(in: sourceWindow, configuration: configuration)
            let presentation = try #require(WindowOverlayPresentation(sourceWindow: sourceWindow, host: host, configuration: configuration))
            defer { presentation.cancelImmediately() }
            presentation.present()
            #expect(keyboard.isHidden)
            NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: sourceWindow.windowScene)
            #expect(!keyboard.isHidden)
            #expect(host.view.window == nil)
            #expect(!root.view.accessibilityElementsHidden)
            #expect(field.isFirstResponder)
            try await Task.sleep(for: .milliseconds(100))
            #expect(host.view.window == nil)
        }
    }

    private func waitForKeyboard(in view: UIView) async throws {
        for _ in 0 ..< 60 {
            view.layoutIfNeeded()
            if view.keyboardLayoutGuide.layoutFrame.height > 100 {
                return
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("This hosted regression requires the simulator software keyboard to be enabled")
    }

    @Test
    func `Logging defaults off and evaluates diagnostic details only when enabled`() {
        #expect(!PresentationControls.isLoggingEnabled)
        #expect(PresentationControls.dismissesOnRotation)
        defer { PresentationControls.isLoggingEnabled = false }
        var messageCount = 0
        var payloadCount = 0
        func message() -> String {
            messageCount += 1
            return "Logging control test"
        }
        func payload() -> [PresentationLogger.Payload] {
            payloadCount += 1
            return [.bool("enabled", true)]
        }

        presentationLog.log(.debug, .diagnostic, message(), category: .presentation, payload: payload())
        #expect(messageCount == 0)
        #expect(payloadCount == 0)
        PresentationControls.isLoggingEnabled = true
        presentationLog.log(.debug, .diagnostic, message(), category: .presentation, payload: payload())
        #expect(messageCount == 1)
        #expect(payloadCount == 1)
        PresentationControls.isLoggingEnabled = false
        presentationLog.log(.debug, .diagnostic, message(), category: .presentation, payload: payload())
        #expect(messageCount == 1)
        #expect(payloadCount == 1)
    }

    @Test
    func `Rotation ignores flat and duplicate readings and honors live toggle changes`() {
        defer { PresentationControls.dismissesOnRotation = true }
        var rotationCount = 0
        let observer = PresentationRotationObserver(initialOrientation: .unknown) { rotationCount += 1 }
        observer.orientationDidChange(to: .unknown)
        observer.orientationDidChange(to: .faceUp)
        observer.orientationDidChange(to: .faceDown)
        observer.orientationDidChange(to: .portrait)
        observer.orientationDidChange(to: .portrait)
        #expect(rotationCount == 0)
        observer.orientationDidChange(to: .landscapeLeft)
        #expect(rotationCount == 1)
        observer.orientationDidChange(to: .faceUp)
        observer.orientationDidChange(to: .unknown)
        observer.orientationDidChange(to: .landscapeLeft)
        #expect(rotationCount == 1)
        observer.orientationDidChange(to: .landscapeRight)
        observer.orientationDidChange(to: .portraitUpsideDown)
        #expect(rotationCount == 3)

        PresentationControls.dismissesOnRotation = false
        observer.orientationDidChange(to: .portrait)
        #expect(rotationCount == 3)
        PresentationControls.dismissesOnRotation = true
        observer.orientationDidChange(to: .portrait)
        #expect(rotationCount == 3)
        observer.orientationDidChange(to: .landscapeLeft)
        #expect(rotationCount == 4)
    }

    @Test
    func `Source interface orientation catches the first rotation before a device reading arrives`() {
        var rotationCount = 0
        let observer = PresentationRotationObserver(initialOrientation: .unknown, interfaceOrientation: .portrait) {
            rotationCount += 1
        }
        observer.orientationDidChange(to: .unknown)
        observer.orientationDidChange(to: .landscapeLeft)
        #expect(rotationCount == 1)
    }

    @Test
    func `Landscape interface orientation maps to the opposite physical orientation`() {
        var rotationCount = 0
        let observer = PresentationRotationObserver(initialOrientation: .unknown, interfaceOrientation: .landscapeLeft) {
            rotationCount += 1
        }
        observer.orientationDidChange(to: .landscapeRight)
        #expect(rotationCount == 0)
        observer.orientationDidChange(to: .landscapeLeft)
        #expect(rotationCount == 1)
    }

    @Test
    func `Idle sources skip hosted content construction`() {
        let coordinator = PresentationCoordinator()
        var builtContent = false
        @MainActor
        func makeContent() -> HostedPresentationContent {
            builtContent = true
            return HostedPresentationContent(AnyView(Text("Unused")))
        }

        coordinator.reconcile(
            wantsPresentation: false,
            content: makeContent(),
            configuration: PresentationConfiguration(),
            environment: environment,
            setPresented: { _ in Issue.record("An idle source must not change the binding") }
        )
        #expect(!builtContent)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"))
    func `Detached preparation keeps focus and activates the latest content exactly once`() async throws {
        try await withSourceWindow { window in
            let root = try #require(window.rootViewController)
            let field = UITextField(frame: CGRect(x: 20, y: 96, width: 160, height: 44))
            root.view.addSubview(field)
            #expect(field.becomeFirstResponder())
            let anchor = UIView(frame: CGRect(x: 20, y: 156, width: 44, height: 44))
            root.view.addSubview(anchor)
            let initialSubviews = window.subviews.count
            let coordinator = PresentationCoordinator()
            coordinator.updateAnchor(anchor)
            defer { coordinator.dismissImmediately() }
            var configuration = PresentationConfiguration(haptics: .none)
            configuration.animation.presentationDuration = 0
            let events = PreparationEvents()
            @MainActor
            func content(_ height: CGFloat) -> HostedPresentationContent {
                HostedPresentationContent(AnyView(PreparationProbe(height: height, events: events)))
            }

            let sampleEvents = PreparationEvents()
            coordinator.prepareWhenIdle(
                sample: { AnyView(PreparationProbe(height: 72, events: sampleEvents)) },
                configuration: configuration,
                environment: environment
            )
            for _ in 0 ..< 80 where coordinator.preparedHost == nil {
                try await Task.sleep(for: .milliseconds(15))
            }
            let prepared = try #require(coordinator.preparedHost)
            try await Task.sleep(for: .milliseconds(80))
            #expect(prepared.viewIfLoaded?.window == nil)
            #expect(sampleEvents.measured)
            #expect(!events.measured)
            #expect(events.appeared.isEmpty)
            #expect(events.disappeared == 0)
            #expect(window.subviews.count == initialSubviews)
            #expect(!coordinator.sourceIsHidden)
            #expect(field.isFirstResponder)

            anchor.frame.origin.x += 40
            coordinator.presentFromTap(content: content(132), configuration: configuration, environment: environment)
            coordinator.presentFromTap(content: content(180), configuration: configuration, environment: environment)
            let hosts = window.subviews.compactMap { $0.next as? UIViewController }
                .flatMap(\.children).compactMap { $0 as? PresentationHostViewController }
            #expect(hosts.count == 1)
            let host = try #require(hosts.first)
            #expect(host === prepared)
            #expect(coordinator.preparedHost == nil)
            #expect(host.finalContentFrame.height == 132)
            #expect(events.appeared == [132])
            #expect(coordinator.sourceIsHidden)
            #expect(field.isFirstResponder)

            coordinator.dismissImmediately()
            #expect(!coordinator.wantsPresentation)
            #expect(!coordinator.sourceIsHidden)
            #expect(field.isFirstResponder)
            #expect(window.subviews.count == initialSubviews)
            for _ in 0 ..< 40 where events.disappeared == 0 {
                try await Task.sleep(for: .milliseconds(15))
            }
            #expect(events.disappeared == 1)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"))
    func `Removing a source cancels its pending preparation`() async throws {
        try await withSourceWindow { window in
            let anchor = UIView(frame: CGRect(x: 20, y: 100, width: 44, height: 44))
            window.rootViewController?.view.addSubview(anchor)
            let events = PreparationEvents()
            let coordinator = PresentationCoordinator()
            coordinator.updateAnchor(anchor)
            coordinator.prepareWhenIdle(
                sample: { AnyView(PreparationProbe(height: 72, events: events)) },
                configuration: PresentationConfiguration(),
                environment: environment
            )
            coordinator.updateAnchor(nil)
            try await Task.sleep(for: .milliseconds(100))
            #expect(coordinator.preparedHost == nil)
            #expect(!events.measured)
            #expect(events.appeared.isEmpty)
            #expect(!coordinator.sourceIsHidden)
        }
    }

    @Test
    func `Immediate SPI dismissal cancels every request waiting for an anchor`() {
        defer { PresentationControls.dismissesOnRotation = true }
        PresentationControls.dismissesOnRotation = false
        let first = PresentationCoordinator()
        let second = PresentationCoordinator()
        var firstIsPresented = true
        var secondIsPresented = true
        reconcile(first, wantsPresentation: true) { firstIsPresented = $0 }
        reconcile(second, wantsPresentation: true) { secondIsPresented = $0 }

        PresentationControls.dismissImmediately()
        #expect(!firstIsPresented)
        #expect(!secondIsPresented)
        #expect(!first.sourceIsHidden)
        #expect(!second.sourceIsHidden)
        let firstFocusRequest = first.sourceFocusRequest
        PresentationControls.dismissImmediately()
        #expect(first.sourceFocusRequest == firstFocusRequest)
    }

    @Test
    func `The SPI registry does not retain source coordinators`() {
        weak var releasedCoordinator: PresentationCoordinator?
        do {
            let coordinator = PresentationCoordinator()
            releasedCoordinator = coordinator
        }
        #expect(releasedCoordinator == nil)
    }

    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"),
        arguments: ["preparing", "opening", "presented", "closing"]
    )
    func `Immediate SPI dismissal cleans up every presentation phase`(phase: String) async throws {
        try await withSourceWindow { sourceWindow in
            let root = try #require(sourceWindow.rootViewController)
            let textField = UITextField(frame: CGRect(x: 20, y: 100, width: 200, height: 44))
            root.view.addSubview(textField)
            #expect(textField.becomeFirstResponder())
            let anchor = UIView(frame: CGRect(x: 20, y: 180, width: 44, height: 44))
            root.view.addSubview(anchor)
            let originalSubviewCount = root.view.subviews.count
            let originalWindowSubviewCount = sourceWindow.subviews.count
            let coordinator = PresentationCoordinator()
            coordinator.updateAnchor(anchor)
            defer { coordinator.dismissImmediately() }
            var isPresented = true
            var configuration = PresentationConfiguration(haptics: .none)
            configuration.animation.presentationDuration = phase == "opening" ? 1 : 0
            configuration.animation.dismissalDuration = 1
            reconcile(coordinator, wantsPresentation: true, configuration: configuration) { isPresented = $0 }
            // The live source stays visible until the host is ready to replace it.
            #expect(!coordinator.sourceIsHidden)

            var host: PresentationHostViewController?
            var overlayWindow: UIWindow?
            if phase != "preparing" {
                for _ in 0 ..< 40 where host == nil {
                    try await Task.sleep(for: .milliseconds(25))
                    host = sourceWindow.subviews
                        .compactMap { $0.next as? UIViewController }
                        .flatMap(\.children)
                        .compactMap { $0 as? PresentationHostViewController }.first
                }
                let activeHost = try #require(host)
                #expect(coordinator.sourceIsHidden)
                let attachedWindow = try #require(activeHost.view.window)
                overlayWindow = attachedWindow
                if phase == "closing" {
                    isPresented = false
                    reconcile(coordinator, wantsPresentation: false, configuration: configuration) { isPresented = $0 }
                    #expect(activeHost.parent != nil)
                    isPresented = true
                    reconcile(coordinator, wantsPresentation: true, configuration: configuration) { isPresented = $0 }
                }
            }

            PresentationControls.dismissImmediately()

            #expect(!isPresented)
            #expect(!coordinator.sourceIsHidden)
            #expect(host?.parent == nil)
            #expect(host?.viewIfLoaded?.window == nil)
            if let overlayWindow {
                #expect(overlayWindow === sourceWindow)
                #expect(!overlayWindow.isHidden)
            }
            #expect(!root.view.accessibilityElementsHidden)
            #expect(textField.isFirstResponder)
            #expect(root.view.subviews.count == originalSubviewCount)
            #expect(sourceWindow.subviews.count == originalWindowSubviewCount)
            let focusRequest = coordinator.sourceFocusRequest
            PresentationControls.dismissImmediately()
            // Pending work and interrupted animation completions must not reopen it.
            try await Task.sleep(for: .milliseconds(150))
            #expect(coordinator.sourceFocusRequest == focusRequest)
            #expect(!coordinator.sourceIsHidden)
            #expect(!isPresented)
            #expect(host?.parent == nil)
        }
    }

    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"),
        arguments: [true, false]
    )
    func `Immediate dismissal preserves pending completion actions exactly once`(duringOpening: Bool) async throws {
        try await withSourceWindow { sourceWindow in
            var configuration = PresentationConfiguration(haptics: .none)
            configuration.animation.presentationDuration = duringOpening ? 1 : 0
            configuration.animation.dismissalDuration = 1
            var dismiss: PresentationDismissAction?
            let host = makeHost(
                in: sourceWindow,
                configuration: configuration,
                content: AnyView(CapturedDismissAction { dismiss = $0 })
            )
            let presentation = try #require(WindowOverlayPresentation(
                sourceWindow: sourceWindow,
                host: host,
                configuration: configuration
            ))
            defer { presentation.cancelImmediately() }
            var didPresent = false
            var startedCount = 0
            var completedCount = 0
            var cancelledCount = 0
            var actionCount = 0
            host.onPresentationFinished = { didPresent = true }
            host.onPresentationCancelled = { cancelledCount += 1 }
            host.onDismissalStarted = { _ in startedCount += 1 }
            host.onDismissalCompleted = { [weak host] _ in
                completedCount += 1
                #expect(host?.parent == nil)
                #expect(host?.view.window == nil)
            }
            presentation.present()
            for _ in 0 ..< 40 where dismiss == nil || (!duringOpening && !didPresent) {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(didPresent == !duringOpening)
            let dismissAction = try #require(dismiss)
            dismissAction(afterDismissal: { actionCount += 1 })
            #expect(startedCount == (duringOpening ? 0 : 1))
            #expect(completedCount == 0)
            let window = try #require(host.view.window)

            presentation.dismissImmediately()
            #expect(window === sourceWindow)
            #expect(!window.isHidden)
            #expect(startedCount == 1)
            #expect(completedCount == 1)
            presentation.dismissImmediately()
            try await Task.sleep(for: .milliseconds(150))
            #expect(startedCount == 1)
            #expect(completedCount == 1)
            #expect(cancelledCount == 0)
            #expect(actionCount == 1)
            #expect(didPresent == !duringOpening)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"))
    func `A rotated marker turns one opaque visual without inflating its bounds`() async throws {
        try await withSourceWindow { window in
            let registry = PresentationTransitionRegistry()
            let anchor = UIView(frame: CGRect(x: 34, y: 92, width: 28, height: 28))
            window.rootViewController?.view.addSubview(anchor)
            registry.register(id: "plus", role: .source, anchorView: anchor, customSnapshot: nil)
            var configuration = PresentationConfiguration(
                placement: .center, haptics: .none,
                animation: .init(sourceTransition: .hidden, containerTransition: .fade)
            )
            configuration.transitionRegistry = registry
            let content = Color.blue.frame(width: 28, height: 28)
                .presentationTransition(id: "plus") { Color.blue }
                .rotationEffect(.degrees(45))
                .frame(height: 80)
                .environment(\.presentationTransitionContext, .init(registry: registry, role: .destination))
            let host = makeHost(in: window, configuration: configuration, content: AnyView(content), sourceFrame: anchor.frame)
            window.addSubview(host.view)
            defer { host.view.removeFromSuperview() }
            host.prepareLayoutForPresentation(in: window)
            host.prepareForPresentationAnimation(reduceMotion: false)
            let image = try #require(host.view.subviews.last as? UIImageView)
            #expect(abs(image.bounds.width - 28) < 0.01)
            #expect(image.alpha == 1)
            #expect(abs(image.transform.b) < 0.001)
            host.applyPresentedState(reduceMotion: false)
            #expect(abs(image.transform.b - sqrt(0.5)) < 0.001)
            #expect(image.alpha == 1)
            host.presentationDidFinish()
            host.prepareForDismissalAnimation(reduceMotion: false)
            let returning = try #require(host.view.subviews.last as? UIImageView)
            #expect(abs(returning.transform.b - sqrt(0.5)) < 0.001)
            host.applyDismissedState(reduceMotion: false)
            #expect(abs(returning.transform.b) < 0.001)
            #expect(returning.alpha == 1)
            host.dismissalDidFinish()
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"))
    func `A hero has one opaque visual outside the panel and retargets the live source`() async throws {
        try await withSourceWindow { window in
            let registry = PresentationTransitionRegistry()
            let anchor = UIView(frame: CGRect(x: 34, y: 92, width: 60, height: 40))
            window.rootViewController?.view.addSubview(anchor)
            registry.register(id: "art", role: .source, anchorView: anchor, customSnapshot: nil)
            var configuration = PresentationConfiguration(
                placement: .center,
                haptics: .none,
                animation: .init(sourceTransition: .hidden, elementTransition: .matched)
            )
            configuration.transitionRegistry = registry
            let content = Color.orange.frame(width: 210, height: 140)
                .presentationTransition(id: "art") { Color.orange }
                .environment(\.presentationTransitionContext, .init(registry: registry, role: .destination))
            let host = makeHost(in: window, configuration: configuration, content: AnyView(content), sourceFrame: anchor.frame)
            window.addSubview(host.view)
            defer { host.view.removeFromSuperview() }
            host.prepareLayoutForPresentation(in: window)
            let childCount = host.children.count
            host.prepareForPresentationAnimation(reduceMotion: false)
            let match = try #require(registry.matches().first)
            #expect(match.source.automaticSnapshot == nil)
            #expect(registry.hiddenDestinationIDs == ["art"])
            #expect(host.children.count == childCount)
            let images = host.view.subviews.compactMap { $0 as? UIImageView }
            #expect(images.count == 1)
            let overlay = try #require(images.first)
            #expect(overlay.image?.size == CGSize(width: 210, height: 140))
            #expect(overlay.superview === host.view)
            #expect(overlay.alpha == 1)
            #expect(!overlay.clipsToBounds)
            #expect(!overlay.isUserInteractionEnabled)
            #expect(overlay.frame.integral == anchor.frame)
            host.applyPresentedState(reduceMotion: false)
            #expect(overlay.frame.size == CGSize(width: 210, height: 140))
            #expect(overlay.alpha == 1)
            host.presentationDidFinish()
            #expect(overlay.superview == nil)
            #expect(host.children.count == childCount)
            #expect(registry.hiddenDestinationIDs.isEmpty)

            anchor.frame = CGRect(x: 92, y: 180, width: 75, height: 50)
            host.prepareForDismissalAnimation(reduceMotion: false)
            let returning = try #require(host.view.subviews.last as? UIImageView)
            #expect(returning.frame.size == CGSize(width: 210, height: 140))
            host.applyDismissedState(reduceMotion: false)
            #expect(returning.frame.integral == anchor.frame)
            #expect(returning.alpha == 1)
            host.dismissalDidCancel()
            #expect(returning.superview == nil)
            #expect(registry.hiddenDestinationIDs.isEmpty)
            host.prepareForDismissalAnimation(reduceMotion: false)
            host.dismissalDidFinish(immediately: true)
            #expect(registry.matches().isEmpty)
            #expect(registry.hiddenDestinationIDs.isEmpty)
            #expect(host.children.count == childCount)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"))
    func `Automatic snapshots use the new destination and exclude the hero from the whole source fade`() async throws {
        try await withSourceWindow { window in
            let registry = PresentationTransitionRegistry()
            let anchor = UIView(frame: CGRect(x: 50, y: 100, width: 40, height: 40))
            anchor.backgroundColor = .blue
            window.rootViewController?.view.addSubview(anchor)
            registry.register(id: "chip", role: .source, anchorView: anchor, customSnapshot: nil)
            registry.register(id: "unpaired", role: .source, anchorView: anchor, customSnapshot: nil)
            var configuration = PresentationConfiguration(placement: .center, haptics: .none)
            configuration.transitionRegistry = registry
            let content = Color(uiColor: .red).frame(width: 160, height: 80)
                .presentationTransition(id: "chip")
                .environment(\.presentationTransitionContext, .init(registry: registry, role: .destination))
            let proxy = UIView(frame: anchor.frame.insetBy(dx: -10, dy: -10))
            window.addSubview(proxy)
            let host = makeHost(
                in: window, configuration: configuration, content: AnyView(content),
                sourceFrame: proxy.frame, sourceProxy: proxy
            )
            window.addSubview(host.view)
            defer { host.view.removeFromSuperview() }
            host.prepareLayoutForPresentation(in: window)
            host.prepareForPresentationAnimation(reduceMotion: false)
            let mask = try #require(proxy.layer.mask as? CAShapeLayer)
            #expect(mask.path?.contains(CGPoint(x: 30, y: 30)) == false)
            #expect(mask.path?.contains(CGPoint(x: 5, y: 5)) == true)
            let images = host.view.subviews.compactMap { $0 as? UIImageView }
            #expect(images.count == 2)
            let destination = try #require(images.last?.image?.cgImage)
            // The destination has never been displayed. A previous-frame window
            // capture here would yield transparent pixels or the source UI.
            let context = try #require(CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(destination, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let rgba = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
            #expect(rgba[0] > 240 && rgba[2] < 10 && rgba[3] > 240)
            #expect(registry.hiddenDestinationIDs == ["chip"])
            host.presentationDidCancel()
            #expect(registry.hiddenDestinationIDs.isEmpty)
            #expect(proxy.superview == nil)
            #expect(images.allSatisfy { $0.superview == nil })
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"))
    func `Disabled and instantaneous transitions leave endpoints live`() async throws {
        try await withSourceWindow { window in
            for mode in ["disabled", "zero", "reduced"] {
                let registry = PresentationTransitionRegistry()
                let anchor = UIView(frame: CGRect(x: 50, y: 100, width: 40, height: 40))
                window.rootViewController?.view.addSubview(anchor)
                registry.register(id: "art", role: .source, anchorView: anchor, customSnapshot: nil)
                var configuration = PresentationConfiguration(
                    placement: .center, haptics: .none,
                    animation: .init(
                        presentationDuration: mode == "zero" ? 0 : 0.32,
                        dismissalDuration: mode == "zero" ? 0 : 0.24,
                        sourceTransition: .hidden, containerTransition: .identity, contentTransition: .identity,
                        elementTransition: mode == "disabled" ? .disabled : .matched
                    )
                )
                configuration.transitionRegistry = registry
                let content = Color.green.frame(width: 200, height: 100)
                    .presentationTransition(id: "art")
                    .environment(\.presentationTransitionContext, .init(registry: registry, role: .destination))
                let host = makeHost(in: window, configuration: configuration, content: AnyView(content), sourceFrame: anchor.frame)
                window.addSubview(host.view)
                defer { host.view.removeFromSuperview() }
                host.prepareLayoutForPresentation(in: window)
                let count = host.view.subviews.count
                host.prepareForPresentationAnimation(reduceMotion: mode == "reduced")
                #expect(registry.matches().isEmpty)
                #expect(registry.hiddenDestinationIDs.isEmpty)
                #expect(host.view.subviews.count == count)
                if mode == "reduced" {
                    #expect(host.view.subviews.last?.alpha == 0)
                    host.applyPresentedState(reduceMotion: true)
                    #expect(host.view.subviews.last?.alpha == 1)
                }
                host.presentationDidCancel()
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"))
    func `Material tint vanishes with the scaled panel at both handoffs`() async throws {
        guard !UIAccessibility.isReduceTransparencyEnabled else { return }
        try await withSourceWindow { window in
            let configuration = PresentationConfiguration(
                surface: .material(.systemMaterial, tint: .black),
                haptics: .none,
                animation: .init(sourceTransition: .hidden, containerTransition: .scale(factor: 0.18, anchor: .source))
            )
            let host = makeHost(in: window, configuration: configuration)
            window.addSubview(host.view)
            defer { host.view.removeFromSuperview() }
            host.prepareLayoutForPresentation(in: window)
            host.prepareForPresentationAnimation(reduceMotion: false)
            let effect = try #require(host.view.subviews.flatMap(\.subviews).compactMap { $0 as? UIVisualEffectView }.first)
            let tint = try #require(effect.contentView.subviews.first)
            #expect(tint.alpha == 0)
            host.applyPresentedState(reduceMotion: false)
            host.presentationDidFinish()
            #expect(tint.alpha == 1)
            host.prepareForDismissalAnimation(reduceMotion: false)
            host.applyDismissedState(reduceMotion: false)
            #expect(tint.alpha == 0)
            host.dismissalDidFinish()
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"))
    func `A hero without a matching endpoint fades its content`() async throws {
        try await withSourceWindow { window in
            var configuration = PresentationConfiguration(
                placement: .center, haptics: .none,
                animation: .init(
                    sourceTransition: .hidden, containerTransition: .identity,
                    contentTransition: .identity, elementTransition: .matched
                )
            )
            let registry = PresentationTransitionRegistry()
            configuration.transitionRegistry = registry
            let destination = Color.orange.frame(width: 210, height: 140)
                .presentationTransition(id: "art") { Color.orange }
                .environment(\.presentationTransitionContext, .init(registry: registry, role: .destination))
            let host = makeHost(in: window, configuration: configuration, content: AnyView(destination))
            window.addSubview(host.view)
            defer { host.view.removeFromSuperview() }
            host.prepareLayoutForPresentation(in: window)
            let content = try #require(host.children.first?.view)
            host.prepareForPresentationAnimation(reduceMotion: false)
            #expect(content.alpha == 0)
            host.applyPresentedState(reduceMotion: false)
            host.presentationDidFinish()
            #expect(content.alpha == 1)
            host.prepareForDismissalAnimation(reduceMotion: false)
            host.applyDismissedState(reduceMotion: false)
            #expect(content.alpha == 0)
            host.dismissalDidFinish()
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TOPPRESENTATION_HOSTED_TESTS"] == "1"))
    func `Staggered arcs finish together even without a container or background animation`() async throws {
        try await withSourceWindow { window in
            let registry = PresentationTransitionRegistry()
            for index in 0 ..< 2 {
                let anchor = UIView(frame: CGRect(x: 30 + index * 50, y: 92, width: 40, height: 40))
                window.rootViewController?.view.addSubview(anchor)
                registry.register(id: index, role: .source, anchorView: anchor, customSnapshot: AnyView(Color.blue))
            }
            var configuration = PresentationConfiguration(
                placement: .center, backgroundEffect: .none, haptics: .none,
                animation: .init(
                    presentationDuration: 0.35, sourceTransition: .hidden,
                    containerTransition: .identity, contentTransition: .identity,
                    elementTransition: .matchedArc(lift: 20, stagger: 0.05)
                )
            )
            configuration.transitionRegistry = registry
            let content = HStack {
                ForEach(0 ..< 2, id: \.self) { index in
                    Color.orange.frame(width: 90, height: 90).presentationTransition(id: index)
                }
            }
            .environment(\.presentationTransitionContext, .init(registry: registry, role: .destination))
            let host = makeHost(in: window, configuration: configuration, content: AnyView(content))
            let presentation = try #require(WindowOverlayPresentation(
                sourceWindow: window, host: host, configuration: configuration
            ))
            defer { presentation.cancelImmediately() }
            presentation.present()
            @MainActor
            func arcGroups() -> [CAAnimationGroup] {
                host.view.subviews.compactMap { $0.layer.animation(forKey: "presentation.arc") as? CAAnimationGroup }
            }
            let groups = arcGroups()
            try #require(groups.count == 4)
            let end = groups[0].beginTime + groups[0].duration
            #expect(abs(groups[2].beginTime - groups[0].beginTime - 0.05) < 0.001)
            for group in groups {
                #expect(abs(group.beginTime + group.duration - end) < 0.001)
                let animations = try #require(group.animations as? [CAPropertyAnimation])
                #expect(animations.compactMap(\.keyPath) == ["position", "transform", "opacity"])
                #expect(animations.allSatisfy { $0.duration == group.duration })
            }
            try await Task.sleep(for: .milliseconds(60))
            #expect(registry.hiddenDestinationIDs == [0, 1])
            for _ in 0 ..< 40 where !registry.hiddenDestinationIDs.isEmpty {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(registry.hiddenDestinationIDs.isEmpty)
            host.dismissFromBinding()
            let returning = arcGroups()
            try #require(returning.count == 4)
            #expect(abs(returning[0].beginTime - returning[2].beginTime - 0.05) < 0.001)
            try await Task.sleep(for: .milliseconds(60))
            #expect(registry.hiddenDestinationIDs == [0, 1])
            presentation.cancelImmediately()
            #expect(registry.hiddenDestinationIDs.isEmpty)
            #expect(registry.matches().isEmpty)
        }
    }

    private func withSourceWindow(_ body: (UIWindow) async throws -> Void) async throws {
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
        )
        KeyboardSnapshotController.shared.startObserving()
        let previousKeyWindow = scene.keyWindow
        let sourceWindow = UIWindow(windowScene: scene)
        let root = TestWindowRoot()
        sourceWindow.rootViewController = root
        sourceWindow.makeKeyAndVisible()
        defer {
            sourceWindow.isHidden = true
            previousKeyWindow?.makeKey()
        }
        try await body(sourceWindow)
        // Avoid tearing down the root during its first appearance or leaving
        // a keyboard animation in flight for the next test window.
        sourceWindow.endEditing(true)
        for _ in 0 ..< 40 {
            root.view.layoutIfNeeded()
            if root.hasAppeared, root.view.keyboardLayoutGuide.layoutFrame.height < 100 { break }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    private func reconcile(
        _ coordinator: PresentationCoordinator,
        wantsPresentation: Bool,
        configuration: PresentationConfiguration? = nil,
        setPresented: @escaping @MainActor (Bool) -> Void
    ) {
        coordinator.reconcile(
            wantsPresentation: wantsPresentation,
            content: HostedPresentationContent(AnyView(Text("Content").frame(width: 200, height: 100))),
            configuration: configuration ?? PresentationConfiguration(haptics: .none),
            environment: environment,
            setPresented: setPresented
        )
    }

    private var environment: PresentationEnvironmentSnapshot {
        PresentationEnvironmentSnapshot(
            locale: Locale(identifier: "en_US"),
            calendar: Calendar(identifier: .gregorian),
            timeZone: TimeZone(secondsFromGMT: 0)!,
            colorScheme: .light,
            layoutDirection: .leftToRight,
            dynamicTypeSize: .large,
            legibilityWeight: nil,
            displayScale: 2,
            controlSize: .regular,
            openURL: OpenURLAction { _ in .discarded }
        )
    }

    private func makeHost(
        in sourceWindow: UIWindow,
        configuration: PresentationConfiguration,
        content: AnyView = AnyView(Text("Content").frame(width: 200, height: 100)),
        sourceFrame: CGRect = CGRect(x: 20, y: 180, width: 44, height: 44),
        sourceProxy: UIView? = nil
    ) -> PresentationHostViewController {
        PresentationHostViewController(
            content: HostedPresentationContent(content),
            configuration: configuration,
            environment: PresentationEnvironmentSnapshot(
                locale: Locale(identifier: "en_US"),
                calendar: Calendar(identifier: .gregorian),
                timeZone: TimeZone(secondsFromGMT: 0)!,
                colorScheme: .light,
                layoutDirection: .leftToRight,
                dynamicTypeSize: .large,
                legibilityWeight: nil,
                displayScale: 2,
                controlSize: .regular,
                openURL: OpenURLAction { _ in .discarded }
            ),
            sourceFrame: sourceFrame,
            sourceProxy: sourceProxy,
            sourceCoordinateView: sourceWindow,
            sourceFrameProvider: { _ in nil }
        )
    }
}

@MainActor
private final class PreparationEvents {
    var measured = false
    var appeared: [CGFloat] = []
    var disappeared = 0
}

private struct PreparationProbe: View {
    let height: CGFloat
    let events: PreparationEvents

    var body: some View {
        events.measured = true
        return Color.orange.frame(height: height)
            .onAppear { events.appeared.append(height) }
            .onDisappear { events.disappeared += 1 }
    }
}

private final class TestWindowRoot: UIViewController {
    private(set) var hasAppeared = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasAppeared = true
    }
}

private struct CapturedDismissAction: View {
    @Environment(\.dismissPresentation)
    private var dismiss
    let capture: (PresentationDismissAction) -> Void

    var body: some View {
        Text("Dismissible content")
            .frame(width: 200, height: 100)
            .onAppear { capture(dismiss) }
    }
}
