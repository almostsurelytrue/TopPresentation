import Combine
import SwiftUI
import UIKit

@MainActor
final class PresentationSourceVisibility: ObservableObject {
    @Published
    var isHidden = false
}

@MainActor
final class PresentationCoordinator: NSObject, ObservableObject {
    let transitionRegistry = PresentationTransitionRegistry()
    let visibility = PresentationSourceVisibility()
    private(set) var sourceIsHidden: Bool {
        get { visibility.isHidden }
        set {
            if visibility.isHidden != newValue { visibility.isHidden = newValue }
        }
    }

    @Published
    private(set) var sourceFocusRequest = 0

    private enum Phase: Equatable {
        case idle
        case preparing(UUID)
        case presenting(UUID)
        case presented(UUID)
        case dismissing(UUID)

        var diagnosticIdentifier: String {
            switch self {
            case .idle:
                "idle"
            case .preparing:
                "preparing"
            case .presenting:
                "presenting"
            case .presented:
                "presented"
            case .dismissing:
                "dismissing"
            }
        }

        var requestID: UUID? {
            switch self {
            case .idle:
                nil
            case let .preparing(requestID),
                 let .presenting(requestID),
                 let .presented(requestID),
                 let .dismissing(requestID):
                requestID
            }
        }
    }

    private struct Request {
        let content: HostedPresentationContent
        let configuration: PresentationConfiguration
        let environment: PresentationEnvironmentSnapshot
        let setPresented: @MainActor (Bool) -> Void
    }

    private weak var anchorView: UIView?
    private var phase: Phase = .idle {
        didSet {
            if phase == .idle {
                rotationObserver = nil
            } else if rotationObserver == nil {
                rotationObserver = PresentationRotationObserver(
                    interfaceOrientation: anchorView?.window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .unknown
                ) { [weak self] in
                    self?.dismissImmediately()
                }
            }
        }
    }

    fileprivate var isTransitioning: Bool {
        switch phase {
        case .idle, .presented: false
        case .preparing, .presenting, .dismissing: true
        }
    }

    private var rotationObserver: PresentationRotationObserver?
    private(set) var wantsPresentation = false
    private var latestRequest: Request?
    private var hostController: PresentationHostViewController?
    private var windowOverlayPresentation: WindowOverlayPresentation?
    private var hasDeferredHostRefresh = false
    private(set) var preparedHost: PresentationHostViewController?
    private var pendingPreparation: (() -> Void)?

    override init() {
        super.init()
        KeyboardSnapshotController.shared.startObserving()
        PresentationControls.coordinators.add(self)
    }

    func prepareWhenIdle(
        sample: @escaping @MainActor () -> AnyView,
        configuration: PresentationConfiguration,
        environment: PresentationEnvironmentSnapshot
    ) {
        guard phase == .idle, !wantsPresentation,
              preparedHost == nil, pendingPreparation == nil else { return }
        pendingPreparation = { [weak self] in
            guard let self, self.phase == .idle, !self.wantsPresentation,
                  let anchor = self.anchorView, let window = anchor.window,
                  !window.isHidden, window.alpha > 0,
                  window.bounds.intersects(anchor.convert(anchor.bounds, to: window)) else { return }
            var preview = configuration.normalized
            // Keep live endpoints, custom surfaces and actions out of the sample.
            switch preview.surface {
            case .custom, .customWithReducedTransparencyFallback: preview.surface = .none
            default: break
            }
            preview.transitionRegistry = nil
            let sampleContent = sample()
                .environment(\.presentationTransitionContext, .init(registry: PresentationTransitionRegistry(), role: .destination))
                .environment(\.dismissPresentation, PresentationDismissAction())
            let host = self.makeHost(
                content: HostedPresentationContent(AnyView(sampleContent)), configuration: preview, environment: environment,
                sourceFrame: .zero, sourceProxy: nil, sourceWindow: window, anchorView: anchor
            )
            // UIKit creates this guide lazily. Let it track the keyboard before
            // the first tap so the presenter can use its current frame immediately.
            if host.canShieldLiveKeyboard {
                _ = window.rootViewController?.viewIfLoaded?.keyboardLayoutGuide
            }
            host.premeasure(in: window)
            self.preparedHost = host
        }
        PresentationPreparationQueue.shared.enqueue(self)
    }

    fileprivate func prepareIfNeeded() {
        let prepare = pendingPreparation
        pendingPreparation = nil
        prepare?()
    }

    func discardPreparation() {
        pendingPreparation = nil
        preparedHost = nil
    }

    func dismissImmediately() {
        guard wantsPresentation || phase != .idle else { return }
        presentationLog.log(
            .info,
            .action,
            "Presentation dismissed immediately",
            category: .presentation,
            payload: [.string("phase", phase.diagnosticIdentifier)]
        )
        wantsPresentation = false
        latestRequest?.setPresented(false)
        hasDeferredHostRefresh = false
        if let windowOverlayPresentation {
            windowOverlayPresentation.dismissImmediately()
        } else {
            latestRequest?.configuration.transitionRegistry?.resetPreparedSources()
            finishImmediateInvalidation()
            sourceFocusRequest &+= 1
        }
    }

    func updateAnchor(_ view: UIView?) {
        let anchorChanged = anchorView !== view
        if anchorChanged, anchorView != nil { discardPreparation() }
        anchorView = view
        if anchorChanged {
            var payload: [PresentationLogger.Payload] = [
                .string("phase", phase.diagnosticIdentifier),
                .bool("anchorPresent", view != nil),
                .bool("anchorAttachedToWindow", view?.window != nil),
                .objectType("anchorWindowType", view?.window),
            ]
            if let requestID = phase.requestID {
                payload.append(.requestID(requestID))
            }
            presentationLog.log(
                .debug,
                .state,
                "presentation anchor changed",
                category: .presentation,
                payload: payload
            )
        }
        if view == nil, phase != .idle {
            invalidate()
        } else if wantsPresentation, phase == .idle {
            beginPresentationIfPossible()
        }
    }

    // A button action already runs outside the representable's view update.
    // Open directly instead of invalidating the source and waiting for a
    // second pass through SwiftUI to tell us the button was tapped.
    func presentFromTap(
        content: HostedPresentationContent,
        configuration: PresentationConfiguration,
        environment: PresentationEnvironmentSnapshot
    ) {
        guard phase == .idle, !wantsPresentation, anchorView?.window != nil else { return }
        wantsPresentation = true
        latestRequest = Request(
            content: content,
            configuration: configuration.normalized,
            environment: environment,
            setPresented: { _ in }
        )
        beginPresentationIfPossible(fromButton: true)
    }

    func reconcile(
        wantsPresentation: Bool,
        content: @autoclosure () -> HostedPresentationContent,
        configuration: @autoclosure () -> PresentationConfiguration,
        environment: @autoclosure () -> PresentationEnvironmentSnapshot,
        setPresented: @escaping @MainActor (Bool) -> Void
    ) {
        // Unrelated source updates (for example, a keystroke elsewhere in a
        // composer) need no hosted view or environment while this control is idle.
        if !wantsPresentation, phase == .idle {
            self.wantsPresentation = false
            latestRequest = nil
            return
        }
        let content = content()
        let environment = environment()
        let normalizedConfiguration = configuration().normalized
        let previousWantsPresentation = self.wantsPresentation
        self.wantsPresentation = wantsPresentation
        latestRequest = Request(
            content: content,
            configuration: normalizedConfiguration,
            environment: environment,
            setPresented: setPresented
        )
        if wantsPresentation, let hostController {
            switch phase {
            case .presenting, .dismissing:
                hasDeferredHostRefresh = true
            case .idle, .preparing, .presented:
                hostController.refresh(
                    content: content,
                    configuration: normalizedConfiguration,
                    environment: environment
                )
            }
        }

        if previousWantsPresentation != wantsPresentation {
            var payload: [PresentationLogger.Payload] = [
                .bool("wantsPresentation", wantsPresentation),
                .string("phase", phase.diagnosticIdentifier),
            ]
            if let requestID = phase.requestID {
                payload.append(.requestID(requestID))
            }
            presentationLog.log(
                .debug,
                .state,
                "Coordinator presentation intent changed",
                category: .presentation,
                payload: payload
            )
        }

        if wantsPresentation {
            if case .presenting = phase {
                hostController?.cancelDeferredBindingDismissal()
            } else if phase == .idle {
                beginPresentationIfPossible()
            }
        } else {
            dismissForBindingIfNeeded()
        }
    }

    func invalidate() {
        discardPreparation()
        let request = latestRequest
        var payload: [PresentationLogger.Payload] = [
            .string("phase", phase.diagnosticIdentifier),
            .bool("hostPresent", hostController != nil),
            .bool("windowOverlayPresent", windowOverlayPresentation != nil),
        ]
        if let requestID = phase.requestID {
            payload.append(.requestID(requestID))
        }
        presentationLog.log(
            .info,
            .action,
            "Coordinator invalidated",
            category: .presentation,
            payload: payload
        )
        wantsPresentation = false
        request?.setPresented(false)

        switch phase {
        case .presenting, .presented:
            if let hostController {
                // Keep the window presentation alive until dismissal completes.
                // The host defers requests received during its opening animation.
                hostController.dismissFromBinding()
            } else {
                finishImmediateInvalidation()
            }
        case .dismissing:
            // The completion callback owns final cleanup.
            break
        case .preparing, .idle:
            finishImmediateInvalidation()
        }
    }

    private func beginPresentationIfPossible(fromButton: Bool = false) {
        guard phase == .idle,
              wantsPresentation,
              latestRequest != nil
        else {
            return
        }
        guard let anchorView,
              let sourceWindow = anchorView.window
        else {
            // The representable can reconcile before it has joined a window. Its
            // didMoveToWindow callback will retry with valid scene geometry.
            presentationLog.log(
                .debug,
                .state,
                "Presentation deferred until the anchor joins a window",
                category: .presentation,
                payload: [
                    .bool("anchorPresent", anchorView != nil),
                ]
            )
            return
        }
        pendingPreparation = nil
        let requestID = UUID()
        phase = .preparing(requestID)
        let prepare = { @MainActor [weak self, weak sourceWindow] in
            guard let self, self.phase == .preparing(requestID),
                  self.wantsPresentation, let request = self.latestRequest
            else { return }
            guard let sourceWindow, let anchor = self.anchorView,
                  anchor.window === sourceWindow,
                  !sourceWindow.isHidden,
                  sourceWindow.alpha > 0,
                  sourceWindow.windowScene?.activationState == .foregroundActive,
                  sourceWindow.rootViewController != nil
            else {
                self.failPresentation(
                    using: request,
                    reason: "Source window is not ready for presentation",
                    requestID: requestID
                )
                return
            }
            self.finishPreparation(
                requestID: requestID, request: request, sourceWindow: sourceWindow, anchorView: anchor
            )
        }
        if fromButton {
            prepare()
        } else {
            // Binding reconciliation runs inside a SwiftUI update. Finish
            // that pass before publishing visibility or mounting a host.
            DispatchQueue.main.async(execute: prepare)
        }
    }

    private func makeHost(
        content: HostedPresentationContent,
        configuration: PresentationConfiguration,
        environment: PresentationEnvironmentSnapshot,
        sourceFrame: CGRect,
        sourceProxy: UIView?,
        sourceWindow: UIWindow,
        anchorView: UIView
    ) -> PresentationHostViewController {
        PresentationHostViewController(
            content: content,
            configuration: configuration,
            environment: environment,
            sourceFrame: sourceFrame,
            sourceProxy: sourceProxy,
            sourceCoordinateView: sourceWindow,
            sourceFrameProvider: { [weak anchorView, weak sourceWindow] coordinateView in
                guard let anchorView, let sourceWindow, anchorView.window === sourceWindow else {
                    return nil
                }
                return anchorView.convert(anchorView.bounds, to: coordinateView)
            }
        )
    }

    private func finishPreparation(
        requestID: UUID,
        request: Request,
        sourceWindow: UIWindow,
        anchorView: UIView
    ) {
        let sourceFrame = anchorView.convert(anchorView.bounds, to: sourceWindow)
        guard sourceFrame.isRenderableTransitionFrame else {
            failPresentation(
                using: request,
                reason: "Source geometry is invalid",
                requestID: requestID,
                additionalPayload: [.rect("sourceFrame", sourceFrame)]
            )
            return
        }

        hasDeferredHostRefresh = false
        let sourceProxy = request.configuration.animation.sourceTransition.usesDetachedSourceProxy
            ? sourceWindow.resizableSnapshotView(
                from: sourceFrame,
                afterScreenUpdates: sourceWindow.layer.presentation() == nil,
                withCapInsets: .zero
            )
            : nil
        sourceProxy?.frame = sourceFrame
        PresentationHapticPlayer.play(request.configuration.haptics.presentation, in: anchorView)

        let host: PresentationHostViewController
        if let preparedHost {
            host = preparedHost
            host.activatePreparedContent(
                request.content, configuration: request.configuration, environment: request.environment,
                sourceFrame: sourceFrame, sourceProxy: sourceProxy
            )
        } else {
            host = makeHost(
                content: request.content, configuration: request.configuration, environment: request.environment,
                sourceFrame: sourceFrame, sourceProxy: sourceProxy, sourceWindow: sourceWindow, anchorView: anchorView
            )
        }
        discardPreparation()
        presentationLog.log(
            .debug,
            .state,
            "Presentation host created",
            category: .presentation,
            payload: [
                .requestID(requestID),
                .rect("sourceFrame", sourceFrame),
                .bool("sourceSnapshotPresent", sourceProxy != nil),
            ]
        )
        host.onPresentationFinished = { [weak self, weak host] in
            guard let self, self.phase == .presenting(requestID) else { return }
            self.phase = .presented(requestID)
            presentationLog.log(
                .info,
                .state,
                "Presentation finished",
                category: .presentation,
                payload: [
                    .requestID(requestID),
                    .rect("finalContentFrame", host?.finalContentFrame ?? .zero),
                ]
            )
            if self.hasDeferredHostRefresh,
               let host,
               let latestRequest = self.latestRequest
            {
                self.hasDeferredHostRefresh = false
                host.refresh(
                    content: latestRequest.content,
                    configuration: latestRequest.configuration,
                    environment: latestRequest.environment
                )
            }
        }
        host.onPresentationCancelled = { [weak self] in
            presentationLog.log(
                .default,
                .state,
                "Presentation was cancelled",
                category: .presentation,
                payload: [
                    .requestID(requestID),
                ]
            )
            self?.completePresentationCancellation(
                requestID: requestID,
                request: request
            )
        }
        host.onDismissalStarted = { [weak self] reason in
            guard let self else { return }
            self.phase = .dismissing(requestID)
            presentationLog.log(
                .info,
                .action,
                "presentation dismissal started",
                category: .presentation,
                payload: [
                    .requestID(requestID),
                    .dismissReason(reason),
                ]
            )
            if reason != .binding {
                self.wantsPresentation = false
                (self.latestRequest ?? request).setPresented(false)
            }
        }
        host.onDismissalCompleted = { [weak self] reason in
            guard let self else { return }
            presentationLog.log(
                .info,
                .state,
                "presentation dismissal completed",
                category: .presentation,
                payload: [
                    .requestID(requestID),
                    .dismissReason(reason),
                ]
            )
            self.completeDismissal(
                requestID: requestID,
                request: request,
                reason: reason
            )
        }
        host.onDismissalCancelled = { [weak self, weak host] in
            guard let self, self.phase == .dismissing(requestID) else { return }
            self.phase = .presented(requestID)
            presentationLog.log(
                .default,
                .state,
                "presentation dismissal was cancelled",
                category: .presentation,
                payload: [
                    .requestID(requestID),
                ]
            )
            self.wantsPresentation = true
            (self.latestRequest ?? request).setPresented(true)
            if self.hasDeferredHostRefresh,
               let host,
               let latestRequest = self.latestRequest
            {
                self.hasDeferredHostRefresh = false
                host.refresh(
                    content: latestRequest.content,
                    configuration: latestRequest.configuration,
                    environment: latestRequest.environment
                )
            }
        }
        guard let overlayPresentation = WindowOverlayPresentation(
            sourceWindow: sourceWindow,
            host: host,
            configuration: request.configuration,
            requestID: requestID
        ) else {
            failPresentation(
                using: request,
                reason: "Source window has no scene or root controller",
                requestID: requestID
            )
            return
        }
        hostController = host
        windowOverlayPresentation = overlayPresentation
        phase = .presenting(requestID)
        overlayPresentation.present { [weak self] in
            // Source and hero change ownership in the same display commit.
            self?.sourceIsHidden = true
        }
    }

    private func dismissForBindingIfNeeded() {
        switch phase {
        case .preparing:
            phase = .idle
        case .presented, .presenting:
            hostController?.dismissFromBinding()
        case .dismissing, .idle:
            break
        }
    }

    private func completeDismissal(
        requestID: UUID,
        request: Request,
        reason: PresentationDismissReason
    ) {
        guard phase == .dismissing(requestID) else { return }
        hasDeferredHostRefresh = false
        sourceIsHidden = false
        hostController = nil
        windowOverlayPresentation = nil
        phase = .idle

        if reason == .binding, !wantsPresentation {
            (latestRequest ?? request).setPresented(false)
        }
        if wantsPresentation {
            beginPresentationIfPossible()
        } else {
            latestRequest = nil
            sourceFocusRequest &+= 1
        }
    }

    private func completePresentationCancellation(
        requestID: UUID,
        request: Request
    ) {
        guard phase == .presenting(requestID) || phase == .preparing(requestID) else {
            return
        }
        // The window presentation owns hierarchy cleanup after this callback.
        sourceIsHidden = false
        wantsPresentation = false
        hostController = nil
        windowOverlayPresentation = nil
        phase = .idle
        (latestRequest ?? request).setPresented(false)
        sourceFocusRequest &+= 1
    }

    private func finishImmediateInvalidation() {
        sourceIsHidden = false
        hostController = nil
        windowOverlayPresentation?.cancelImmediately()
        windowOverlayPresentation = nil
        phase = .idle
        latestRequest = nil
    }

    private func failPresentation(
        using request: Request,
        reason: String,
        requestID: UUID,
        additionalPayload: [PresentationLogger.Payload] = []
    ) {
        presentationLog.log(
            .error,
            .diagnostic,
            reason,
            category: .presentation,
            payload: [
                .requestID(requestID),
                .string("phase", phase.diagnosticIdentifier),
            ] + additionalPayload
        )
        windowOverlayPresentation?.cancelImmediately()
        windowOverlayPresentation = nil
        sourceIsHidden = false
        wantsPresentation = false
        hostController = nil
        phase = .idle
        (latestRequest ?? request).setPresented(false)
        sourceFocusRequest &+= 1
    }
}

// Avoid batching multiple first layouts into a single frame. The link runs
// only while there is work, outside scroll tracking and active transitions.
@MainActor
private final class PresentationPreparationQueue {
    static let shared = PresentationPreparationQueue()
    private let pending = NSHashTable<PresentationCoordinator>.weakObjects()
    private var link: CADisplayLink?

    func enqueue(_ coordinator: PresentationCoordinator) {
        pending.add(coordinator)
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(prepareNext))
        link.add(to: .main, forMode: .default)
        self.link = link
    }

    @objc
    private func prepareNext() {
        if let coordinator = pending.anyObject {
            guard !PresentationControls.coordinators.allObjects.contains(where: { $0.isTransitioning }) else { return }
            pending.remove(coordinator)
            coordinator.prepareIfNeeded()
        }
        if pending.anyObject == nil {
            link?.invalidate()
            link = nil
        }
    }
}

@MainActor
struct PresentationAnchorReader: UIViewRepresentable {
    let onUpdate: @MainActor (UIView?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onUpdate: onUpdate)
    }

    func makeUIView(context: Context) -> PresentationAnchorView {
        let view = PresentationAnchorView()
        view.onWindowChange = { [weak coordinator = context.coordinator] view in
            coordinator?.onUpdate(view)
        }
        context.coordinator.onUpdate(view)
        return view
    }

    func updateUIView(_ uiView: PresentationAnchorView, context: Context) {
        context.coordinator.onUpdate = onUpdate
        context.coordinator.onUpdate(uiView)
    }

    static func dismantleUIView(_ uiView: PresentationAnchorView, coordinator: Coordinator) {
        uiView.onWindowChange = nil
        coordinator.onUpdate(nil)
    }

    final class Coordinator {
        var onUpdate: @MainActor (UIView?) -> Void

        init(onUpdate: @escaping @MainActor (UIView?) -> Void) {
            self.onUpdate = onUpdate
        }
    }
}

@MainActor
final class PresentationAnchorView: UIView {
    var onWindowChange: (@MainActor (UIView?) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowChange?(window == nil ? nil : self)
    }
}
