import QuartzCore
import SwiftUI
import UIKit

@MainActor
enum PresentationDismissReason: Equatable {
    case outsideTap
    case content
    case selection
    case binding
    case accessibilityEscape
    case environment
}

@MainActor
enum PresentationTransitionGeometry {
    static func collapsedFrame(
        toward sourceFrame: CGRect,
        limitedTo finalContentFrame: CGRect
    ) -> CGRect {
        guard !finalContentFrame.isEmpty else { return sourceFrame }
        let width = min(max(1, sourceFrame.width), finalContentFrame.width)
        let height = min(max(1, sourceFrame.height), finalContentFrame.height)
        return CGRect(
            x: sourceFrame.midX - width / 2,
            y: sourceFrame.midY - height / 2,
            width: width,
            height: height
        )
    }

    static func translation(
        from sourceFrame: CGRect,
        toward finalContentFrame: CGRect,
        distance: CGFloat
    ) -> CGAffineTransform {
        guard distance.isFinite, distance > 0 else { return .identity }
        let dx = finalContentFrame.midX - sourceFrame.midX
        let dy = finalContentFrame.midY - sourceFrame.midY
        let length = hypot(dx, dy)
        guard length.isFinite, length > .ulpOfOne else { return .identity }
        return CGAffineTransform(
            translationX: dx / length * distance,
            y: dy / length * distance
        )
    }

    static func scaleAnchor(
        _ anchor: PresentationTransitionAnchor,
        sourceFrame: CGRect,
        finalFrame: CGRect
    ) -> CGPoint {
        switch anchor.normalized {
        case .source:
            CGPoint(x: sourceFrame.midX, y: sourceFrame.midY)
        case .center:
            CGPoint(x: finalFrame.midX, y: finalFrame.midY)
        case let .unitPoint(x, y):
            CGPoint(
                x: finalFrame.minX + finalFrame.width * x,
                y: finalFrame.minY + finalFrame.height * y
            )
        }
    }

    static func scaledCenter(
        finalCenter: CGPoint,
        scale: CGFloat,
        around anchor: CGPoint
    ) -> CGPoint {
        CGPoint(
            x: anchor.x + (finalCenter.x - anchor.x) * scale,
            y: anchor.y + (finalCenter.y - anchor.y) * scale
        )
    }

    static func contentTransform(
        sourceFrame: CGRect,
        finalFrame: CGRect,
        transition: PresentationContentTransition
    ) -> CGAffineTransform {
        switch transition.normalized {
        case .identity, .fade:
            return .identity
        case let .offset(offset):
            return CGAffineTransform(translationX: offset.width, y: offset.height)
        case let .moveFromSource(distance):
            guard distance > 0 else { return .identity }
            let dx = sourceFrame.midX - finalFrame.midX
            let dy = sourceFrame.midY - finalFrame.midY
            let length = hypot(dx, dy)
            guard length.isFinite, length > .ulpOfOne else { return .identity }
            return CGAffineTransform(
                translationX: dx / length * distance,
                y: dy / length * distance
            )
        }
    }
}

@MainActor
enum PresentationElementArcGeometry {
    static func controlPoint(
        source: CGPoint,
        destination: CGPoint,
        lift: CGFloat
    ) -> CGPoint {
        CGPoint(
            x: source.x + (destination.x - source.x) * 0.38,
            y: min(source.y, destination.y) - max(0, lift)
        )
    }

    static func path(
        source: CGPoint,
        destination: CGPoint,
        lift: CGFloat,
        isPresenting: Bool
    ) -> CGPath? {
        guard hypot(destination.x - source.x, destination.y - source.y) > 0.5 else {
            return nil
        }
        let path = CGMutablePath()
        path.move(to: isPresenting ? source : destination)
        path.addQuadCurve(
            to: isPresenting ? destination : source,
            control: controlPoint(
                source: source,
                destination: destination,
                lift: lift
            )
        )
        return path
    }

    static func delay(
        index: Int,
        count: Int,
        stagger: TimeInterval,
        isPresenting: Bool
    ) -> TimeInterval {
        let boundedCount = max(1, count)
        let boundedIndex = min(max(index, 0), boundedCount - 1)
        let sequenceIndex = isPresenting
            ? boundedIndex
            : boundedCount - boundedIndex - 1
        return TimeInterval(sequenceIndex) * max(0, stagger)
    }
}

@MainActor
final class PresentationHostViewController: UIViewController {
    private var content: HostedPresentationContent
    private var configuration: PresentationConfiguration
    private var environmentSnapshot: PresentationEnvironmentSnapshot
    private var initialSourceFrame: CGRect
    private weak var sourceCoordinateView: UIView?
    private let sourceFrameProvider: @MainActor (UIView) -> CGRect?

    private let dismissControl = UIButton(type: .custom)
    private let contentContainer = UIView()
    private let surfaceView = UIView()
    private var effectView: UIVisualEffectView?
    private let tintOverlay = UIView()
    private let scrollView = UIScrollView()
    private let sourceAlignmentRegistry = PresentationSourceAlignmentRegistry()
    private var sourceProxy: UIView?
    private var customSurfaceController: UIHostingController<AnyView>?
    private lazy var contentController = UIHostingController(
        rootView: environmentSnapshot.applying(
            to: makeHostedContentView()
        )
    )

    private var surfaceEffect: UIVisualEffect?
    private var shadowBounds: CGRect?
    private var shadowRadius: CGFloat = 0
    private var measuredContentSize: CGSize = .zero
    private var measuredContentWidth: CGFloat?
    private var contentMeasurementIsDirty = true
    private var resolvedLayout: ResolvedPresentationLayout?
    private var resolvedContainerBounds: CGRect?
    private var resolvedSafeAreaInsets: UIEdgeInsets?
    private var layoutSafeAreaInsetsOverride: UIEdgeInsets?
    private var presentationSourceFrame: CGRect?
    private var dismissalTargetFrame: CGRect?
    private var dismissalGeometryWasPrepared = false
    private var isTransitionLayoutLocked = false
    private var deferredLayoutUpdate = false
    private var pendingReason: PresentationDismissReason?
    private var pendingAction: PresentationDismissAction.Completion?
    private var presentationCompleted = false
    private var isDismissingMenu = false
    private struct DeferredDismissal {
        let reason: PresentationDismissReason
        let action: PresentationDismissAction.Completion?
        let animated: Bool
    }

    private var deferredDismissal: DeferredDismissal?
    var dismissalHandler: (@MainActor (Bool) -> Void)?
    private struct TransitionVisual {
        let view: UIView
        let controller: UIHostingController<AnyView>?
        let baseSize: CGSize
    }

    private struct MatchedElementOverlay {
        let id: AnyHashable
        let source: TransitionVisual?
        let destination: TransitionVisual
        let sourceFrame: CGRect
        let destinationFrame: CGRect
        let sourceRotation: CGFloat
        let destinationRotation: CGFloat
    }

    private var matchedElementOverlays: [MatchedElementOverlay] = []

    private(set) var finalContentFrame: CGRect

    var transitionBounds: CGRect {
        finalContentFrame.union(presentationSourceFrame ?? initialSourceFrame)
    }

    var canShieldLiveKeyboard: Bool {
        // Only motion contained between these two frames is safe above live keys.
        guard configuration.backgroundEffect == .none,
              configuration.animation.dampingRatio == 1,
              configuration.animation.matchedElementDismissalBounce == 0,
              configuration.animation.sourceTransition == .hidden
        else { return false }
        switch configuration.animation.containerTransition {
        case .scale(_, .source), .identity, .fade: return true
        default: return false
        }
    }

    func keyboardShieldTapped() {
        if dismissControl.isEnabled { backdropTapped() }
    }

    var onPresentationFinished: (@MainActor () -> Void)?
    var onPresentationCancelled: (@MainActor () -> Void)?
    var onDismissalStarted: (@MainActor (PresentationDismissReason) -> Void)?
    var onDismissalCompleted: (@MainActor (PresentationDismissReason) -> Void)?
    var onDismissalCancelled: (@MainActor () -> Void)?
    var onConfigurationChanged: (@MainActor (PresentationConfiguration, CGRect) -> Void)?
    var onAccessibilityAppearanceChanged: (@MainActor (PresentationConfiguration, CGRect) -> Void)?

    init(
        content: HostedPresentationContent,
        configuration: PresentationConfiguration,
        environment: PresentationEnvironmentSnapshot,
        sourceFrame: CGRect,
        sourceProxy: UIView?,
        sourceCoordinateView: UIView,
        sourceFrameProvider: @escaping @MainActor (UIView) -> CGRect?
    ) {
        self.content = content
        self.configuration = configuration
        environmentSnapshot = environment
        initialSourceFrame = sourceFrame
        finalContentFrame = sourceFrame
        self.sourceProxy = sourceProxy
        self.sourceCoordinateView = sourceCoordinateView
        self.sourceFrameProvider = sourceFrameProvider
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func loadView() {
        let rootView = UIView()
        rootView.backgroundColor = .clear
        rootView.isOpaque = false
        rootView.accessibilityViewIsModal = true
        view = rootView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        applyEnvironmentToUIKit()
        configureHierarchy()
        configureSurface()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sceneWillDeactivate(_:)),
            name: UIScene.willDeactivateNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(accessibilityAppearanceDidChange),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(accessibilityAppearanceDidChange),
            name: UIAccessibility.darkerSystemColorsStatusDidChangeNotification,
            object: nil
        )
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        dismissControl.frame = view.bounds
        layoutMenuSubviews()
    }

    override var keyCommands: [UIKeyCommand]? {
        let command = UIKeyCommand(
            input: UIKeyCommand.inputEscape,
            modifierFlags: [],
            action: #selector(handleEscape)
        )
        command.discoverabilityTitle = "Dismiss Presentation"
        return [command]
    }

    override func accessibilityPerformEscape() -> Bool {
        guard presentationCompleted, !isDismissingMenu else { return false }
        requestDismissal(reason: .accessibilityEscape)
        return true
    }

    // Only measure the caller's inert sample. A detached SwiftUI sizing
    // pass can still deliver appearance callbacks on the next run loop.
    func premeasure(in window: UIWindow) {
        loadViewIfNeeded()
        let width = proposedContentWidth(in: window.bounds, safeAreaInsets: window.safeAreaInsets)
        let size = contentController.sizeThatFits(in: CGSize(width: width, height: 10000))
        contentController.view.frame = CGRect(origin: .zero, size: CGSize(width: width, height: size.height))
        contentController.view.layoutIfNeeded()
    }

    func activatePreparedContent(
        _ content: HostedPresentationContent,
        configuration: PresentationConfiguration,
        environment: PresentationEnvironmentSnapshot,
        sourceFrame: CGRect,
        sourceProxy: UIView?
    ) {
        initialSourceFrame = sourceFrame
        self.sourceProxy = sourceProxy
        // Always use the current bindings, environment and geometry. The
        // offscreen measurement is never reused as the final panel size.
        refresh(content: content, configuration: configuration, environment: environment)
    }

    func prepareLayoutForPresentation(
        in containerView: UIView,
        layoutSafeAreaInsets: UIEdgeInsets? = nil
    ) {
        loadViewIfNeeded()
        layoutSafeAreaInsetsOverride = layoutSafeAreaInsets
        view.frame = containerView.bounds

        let sourceFrameInContainer = initialSourceFrame(in: containerView)
        let sourceFrame = CGRect(
            x: sourceFrameInContainer.minX - view.frame.minX + view.bounds.minX,
            y: sourceFrameInContainer.minY - view.frame.minY + view.bounds.minY,
            width: sourceFrameInContainer.width,
            height: sourceFrameInContainer.height
        )
        presentationSourceFrame = sourceFrame
        resolveLayout(
            using: sourceFrame,
            safeAreaInsets: layoutSafeAreaInsets ?? containerView.safeAreaInsets
        )
        isTransitionLayoutLocked = true
    }

    func updateLayoutForContainerChange(
        layoutSafeAreaInsets: UIEdgeInsets? = nil
    ) {
        if let layoutSafeAreaInsets {
            layoutSafeAreaInsetsOverride = layoutSafeAreaInsets
        }
        guard isViewLoaded, view.bounds.width > 0, view.bounds.height > 0 else {
            return
        }

        guard !isTransitionLayoutLocked else {
            deferredLayoutUpdate = containerGeometryChangedSinceLastResolve
                || deferredLayoutUpdate
            return
        }

        guard contentMeasurementIsDirty || containerGeometryChangedSinceLastResolve else { return }
        let sourceFrame: CGRect
        if presentationCompleted, containerGeometryChangedSinceLastResolve {
            sourceFrame = sourceFrameProvider(view)
                ?? presentationSourceFrame
                ?? initialSourceFrame(in: view)
            presentationSourceFrame = sourceFrame
        } else {
            sourceFrame = presentationSourceFrame
                ?? sourceFrameProvider(view)
                ?? initialSourceFrame(in: view)
        }
        resolveLayout(using: sourceFrame)
    }

    private func proposedContentWidth(in bounds: CGRect, safeAreaInsets: UIEdgeInsets) -> CGFloat {
        let edgeInsets = configuration.layout.screenEdgeInsets
        let approximateAvailableWidth = max(
            1,
            bounds.width
                - safeAreaInsets.left
                - safeAreaInsets.right
                - edgeInsets.leading
                - edgeInsets.trailing
        )
        return min(
            configuration.layout.preferredWidth,
            configuration.layout.maximumWidth,
            approximateAvailableWidth
        )
    }

    private func resolveLayout(
        using sourceFrame: CGRect,
        safeAreaInsets providedSafeAreaInsets: UIEdgeInsets? = nil
    ) {
        let isInitialResolution = resolvedLayout == nil
        let safeAreaInsets = providedSafeAreaInsets
            ?? layoutSafeAreaInsetsOverride
            ?? view.safeAreaInsets
        resolvedContainerBounds = view.bounds
        resolvedSafeAreaInsets = safeAreaInsets
        let proposedWidth = proposedContentWidth(in: view.bounds, safeAreaInsets: safeAreaInsets)
        if contentMeasurementIsDirty
            || measuredContentWidth.map({ abs($0 - proposedWidth) > 0.5 }) != false
        {
            let fittedSize = contentController.sizeThatFits(
                in: CGSize(width: proposedWidth, height: 10000)
            )
            measuredContentSize = CGSize(
                width: proposedWidth,
                height: max(configuration.layout.minimumHeight, fittedSize.height)
            )
            measuredContentWidth = proposedWidth
            contentMeasurementIsDirty = false
        }

        var result = PresentationLayoutEngine.resolve(
            containerBounds: view.bounds,
            safeAreaInsets: safeAreaInsets,
            sourceFrame: sourceFrame,
            measuredContentSize: measuredContentSize,
            placement: configuration.placement,
            layout: configuration.layout,
            layoutDirection: view.effectiveUserInterfaceLayoutDirection
        )
        contentController.view.frame = CGRect(
            origin: .zero,
            size: CGSize(width: result.frame.width, height: measuredContentSize.height)
        )
        contentController.view.setNeedsLayout()
        contentController.view.layoutIfNeeded()
        if let alignment = sourceAlignmentRegistry.request(in: contentController.view) {
            result = PresentationLayoutEngine.aligning(
                result,
                sourceFrame: sourceFrame,
                presentedSubviewFrame: alignment.frame,
                alignment: alignment.alignment,
                axes: alignment.axes
            )
        }
        resolvedLayout = result
        finalContentFrame = result.frame

        if isInitialResolution {
            presentationLog.log(
                .debug,
                .state,
                "Resolved initial presentation layout",
                category: .presentation,
                payload: [
                    .rect("containerBounds", view.bounds),
                    .rect("sourceFrame", sourceFrame),
                    .rect("finalContentFrame", result.frame),
                    .string("safeAreaInsets", String(describing: safeAreaInsets)),
                    .string("measuredContentSize", NSCoder.string(for: measuredContentSize)),
                    .bool("verticallyScrollable", result.isVerticallyScrollable),
                ]
            )
            if result.frame.isEmpty || !view.bounds.intersects(result.frame) {
                presentationLog.log(
                    .error,
                    .diagnostic,
                    "Resolved presentation frame is not visible in its container",
                    category: .presentation,
                    payload: [
                        .rect("containerBounds", view.bounds),
                        .rect("finalContentFrame", result.frame),
                    ]
                )
            }
        }

        if presentationCompleted, !isDismissingMenu {
            contentContainer.bounds = CGRect(origin: .zero, size: finalContentFrame.size)
            contentContainer.center = CGPoint(x: finalContentFrame.midX, y: finalContentFrame.midY)
        }
        layoutMenuSubviews()
    }

    private var containerGeometryChangedSinceLastResolve: Bool {
        guard let resolvedContainerBounds,
              let resolvedSafeAreaInsets
        else {
            return true
        }
        let currentSafeAreaInsets = layoutSafeAreaInsetsOverride ?? view.safeAreaInsets
        return !resolvedContainerBounds.isApproximatelyEqual(to: view.bounds)
            || !resolvedSafeAreaInsets.isApproximatelyEqual(to: currentSafeAreaInsets)
    }

    func prepareForPresentationAnimation(reduceMotion: Bool) {
        attachSourceProxyToHost()
        if presentationSourceFrame == nil {
            presentationSourceFrame = sourceFrameProvider(view)
                ?? initialSourceFrame(in: view)
            resolveLayout(using: presentationSourceFrame!)
        }
        isTransitionLayoutLocked = true
        contentController.view.isUserInteractionEnabled = false

        // Materialize the real destination before changing container geometry so
        // matched endpoints are measured in their final, unclipped layout.
        setPresentedContainerGeometry()
        layoutMenuSubviews()
        view.layoutIfNeeded()
        prepareMatchedElementOverlays(isPresenting: true, reduceMotion: reduceMotion)
        if !reduceMotion {
            setInitialContainerGeometry(
                toward: presentationSourceFrame ?? finalContentFrame
            )
        }
        contentContainer.layer.shadowOpacity = 0
        // Cross-fade the whole panel under Reduce Motion, including stationary
        // content and surfaces that would otherwise appear for one frame.
        if reduceMotion { contentContainer.alpha = 0 }
        effectView?.effect = reduceMotion ? surfaceEffect : nil
        // Removing a blur leaves its content view visible. Fade the tint with
        // the effect so it never leaves a colored strip over the launcher.
        tintOverlay.alpha = reduceMotion ? 1 : 0
        contentController.view.alpha = reduceMotion || contentIsStationary ? 1 : 0
        contentController.view.transform = reduceMotion
            ? .identity
            : contentTransitionTransform(
                toward: presentationSourceFrame ?? finalContentFrame
            )

        configureSourceProxyForPresentation()
        layoutMenuSubviews()
    }

    func applyPresentedState(reduceMotion: Bool) {
        setPresentedContainerGeometry()
        contentContainer.layer.shadowOpacity = configuration.surface.drawsContainerBackground
            ? (UIAccessibility.isDarkerSystemColorsEnabled ? 0.24 : 0.16)
            : 0
        effectView?.effect = surfaceEffect
        tintOverlay.alpha = 1
        contentController.view.alpha = 1
        contentController.view.transform = .identity
        sourceProxy?.alpha = 0
        sourceProxy?.transform = reduceMotion
            ? .identity
            : sourceTranslationTransform(
                from: presentationSourceFrame ?? finalContentFrame
            )
        applyMatchedElementState(isPresenting: true)
        layoutMenuSubviews()
    }

    func prepareForDismissalAnimation(reduceMotion: Bool, animated: Bool = true) {
        isTransitionLayoutLocked = true
        dismissalGeometryWasPrepared = true
        let target = sourceFrameProvider(view)
            ?? presentationSourceFrame
            ?? initialSourceFrame(in: view)
        dismissalTargetFrame = target
        if animated {
            prepareMatchedElementOverlays(isPresenting: false, reduceMotion: reduceMotion)
        }
        if let sourceProxy {
            setUntransformedFrame(target, on: sourceProxy)
            sourceProxy.transform = reduceMotion
                ? .identity
                : sourceTranslationTransform(from: target)
            sourceProxy.alpha = 0
        }
    }

    func applyDismissedState(
        reduceMotion: Bool,
        appliesMatchedElements: Bool = true
    ) {
        if !reduceMotion {
            setInitialContainerGeometry(
                toward: dismissalTargetFrame
                    ?? presentationSourceFrame
                    ?? finalContentFrame
            )
        }
        contentContainer.layer.shadowOpacity = 0
        if reduceMotion {
            contentContainer.alpha = 0
        } else {
            effectView?.effect = nil
            tintOverlay.alpha = 0
        }
        contentController.view.alpha = reduceMotion || contentIsStationary ? 1 : 0
        contentController.view.transform = reduceMotion
            ? .identity
            : contentTransitionTransform(
                toward: dismissalTargetFrame
                    ?? presentationSourceFrame
                    ?? finalContentFrame
            )
        sourceProxy?.transform = .identity
        sourceProxy?.alpha = configuration.animation.sourceTransition
            .usesDetachedSourceProxy ? 1 : 0
        if appliesMatchedElements {
            applyMatchedElementState(isPresenting: false)
        }
        layoutMenuSubviews()
    }

    var usesMatchedElementArcs: Bool {
        guard case .matchedArc = configuration.animation.elementTransition else { return false }
        return !matchedElementOverlays.isEmpty
    }

    var usesBouncyMatchedElementDismissal: Bool {
        let transition = configuration.animation.elementTransition
        return transition == .matched
            && configuration.animation.matchedElementDismissalBounce > 0
            && !matchedElementOverlays.isEmpty
    }

    func applyDismissedMatchedElementState() {
        applyMatchedElementState(isPresenting: false)
    }

    func presentationDidFinish() {
        removeMatchedElementOverlays()
        presentationCompleted = true
        isTransitionLayoutLocked = false
        if deferredLayoutUpdate {
            deferredLayoutUpdate = false
            updateLayoutForContainerChange()
        }
        let hasPendingDismissal = deferredDismissal != nil
        contentController.view.isUserInteractionEnabled = !hasPendingDismissal
        dismissControl.isEnabled = !hasPendingDismissal
            && configuration.dismissesOnTapOutside
        onPresentationFinished?()
        guard !isDismissingMenu else { return }

        if let deferredDismissal {
            self.deferredDismissal = nil
            requestDismissal(
                reason: deferredDismissal.reason,
                actionAfterDismissal: deferredDismissal.action,
                animated: deferredDismissal.animated
            )
            return
        }
        contentController.view.isUserInteractionEnabled = true
        dismissControl.isEnabled = configuration.dismissesOnTapOutside
        UIAccessibility.post(
            notification: .screenChanged,
            argument: contentController.view
        )
    }

    func presentationDidCancel() {
        deferredDismissal = nil
        discardTransitionVisuals()
        onPresentationCancelled?()
    }

    func discardTransitionVisuals() {
        removeMatchedElementOverlays(restoringContent: false)
        configuration.transitionRegistry?.resetPreparedSources()
        sourceProxy?.removeFromSuperview()
        sourceProxy = nil
    }

    func prepareForImmediateDismissal() {
        if !isDismissingMenu {
            pendingReason = deferredDismissal?.reason ?? .environment
            pendingAction = deferredDismissal?.action
            isDismissingMenu = true
            contentController.viewIfLoaded?.isUserInteractionEnabled = false
            dismissControl.isEnabled = false
            deferredDismissal = nil
            onDismissalStarted?(pendingReason ?? .environment)
        }
    }

    func dismissalDidFinish(immediately: Bool = false) {
        let reason = pendingReason ?? .binding
        let action = pendingAction
        if !immediately, !dismissalGeometryWasPrepared {
            let target = sourceFrameProvider(view)
                ?? presentationSourceFrame
                ?? initialSourceFrame(in: view)
            dismissalTargetFrame = target
            if let sourceProxy {
                setUntransformedFrame(target, on: sourceProxy)
                sourceProxy.alpha = 1
            }
        }
        let handoffProxy: UIView?
        if immediately {
            sourceProxy?.removeFromSuperview()
            sourceProxy = nil
            handoffProxy = nil
        } else {
            handoffProxy = handoffSourceProxyToSourceCoordinateView()
        }
        removeMatchedElementOverlays(restoringContent: false)
        configuration.transitionRegistry?.resetPreparedSources()
        pendingAction = nil
        pendingReason = nil
        onDismissalCompleted?(reason)
        if !immediately {
            UIView.performWithoutAnimation {
                sourceCoordinateView?.layoutIfNeeded()
            }
            if let handoffProxy {
                DispatchQueue.main.async { handoffProxy.removeFromSuperview() }
            }
        }
        if let action {
            Task { @MainActor in
                await action()
            }
        }
    }

    func dismissalDidCancel() {
        dismissalGeometryWasPrepared = false
        removeMatchedElementOverlays()
        applyPresentedState(reduceMotion: true)
        isTransitionLayoutLocked = false
        if deferredLayoutUpdate {
            deferredLayoutUpdate = false
            updateLayoutForContainerChange()
        }
        isDismissingMenu = false
        contentController.view.isUserInteractionEnabled = true
        dismissControl.isEnabled = configuration.dismissesOnTapOutside
        pendingAction = nil
        pendingReason = nil
        onDismissalCancelled?()
    }

    func dismissFromBinding() {
        requestDismissal(reason: .binding)
    }

    func cancelDeferredBindingDismissal() {
        guard !presentationCompleted,
              deferredDismissal?.reason == .binding
        else {
            return
        }
        deferredDismissal = nil
    }

    func dismissForEnvironmentChange() {
        requestDismissal(
            reason: .environment,
            animated: false,
            playsCollapseHaptic: false
        )
    }

    func refresh(
        content: HostedPresentationContent,
        configuration: PresentationConfiguration,
        environment: PresentationEnvironmentSnapshot
    ) {
        let surfaceChanged = !hasEquivalentSurface(
            configuration.surface,
            configuration: self.configuration.surface
        )
        self.content = content.stabilizingIdentity(from: self.content)
        self.configuration = configuration
        environmentSnapshot = environment
        contentMeasurementIsDirty = true
        guard isViewLoaded else { return }

        applyEnvironmentToUIKit()
        dismissControl.isAccessibilityElement = configuration.dismissesOnTapOutside
        dismissControl.isEnabled = presentationCompleted
            && !isDismissingMenu
            && configuration.dismissesOnTapOutside
        if surfaceChanged {
            updateCustomSurface()
            configureSurface()
        } else {
            updateCornerAppearance()
        }
        contentController.rootView = environmentSnapshot.applying(to: makeHostedContentView())
        updateLayoutForContainerChange()
        if presentationCompleted, !isDismissingMenu {
            applyPresentedState(reduceMotion: true)
        }
        onConfigurationChanged?(configuration, finalContentFrame)
    }

    private func configureHierarchy() {
        dismissControl.backgroundColor = .clear
        dismissControl.accessibilityLabel = "Dismiss presentation"
        dismissControl.accessibilityHint = "Closes the presented view."
        dismissControl.accessibilityIdentifier = "presentation.backdrop"
        dismissControl.isAccessibilityElement = configuration.dismissesOnTapOutside
        dismissControl.isEnabled = false
        dismissControl.addTarget(self, action: #selector(backdropTapped), for: .touchUpInside)
        view.addSubview(dismissControl)

        contentContainer.backgroundColor = .clear
        contentContainer.isAccessibilityElement = false
        contentContainer.layer.shadowColor = UIColor.black.cgColor
        contentContainer.layer.shadowOffset = CGSize(width: 0, height: 10)
        contentContainer.layer.shadowRadius = 22
        contentContainer.layer.shadowOpacity = 0
        view.addSubview(contentContainer)

        surfaceView.clipsToBounds = true
        contentContainer.addSubview(surfaceView)

        scrollView.backgroundColor = .clear
        scrollView.showsVerticalScrollIndicator = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.contentInsetAdjustmentBehavior = .never
        contentContainer.addSubview(scrollView)

        addChild(contentController)
        contentController.view.backgroundColor = .clear
        contentController.view.isOpaque = false
        contentController.view.clipsToBounds = false
        contentController.safeAreaRegions = []
        scrollView.addSubview(contentController.view)
        contentController.didMove(toParent: self)

        updateCustomSurface()

        view.accessibilityElements = [contentController.view as Any, dismissControl as Any]
    }

    private func applyEnvironmentToUIKit() {
        view.semanticContentAttribute = environmentSnapshot.layoutDirection == .rightToLeft
            ? .forceRightToLeft
            : .forceLeftToRight
        overrideUserInterfaceStyle = environmentSnapshot.colorScheme == .dark
            ? .dark
            : .light
    }

    private func configureSurface() {
        defer {
            if surfaceEffect == nil {
                effectView?.removeFromSuperview()
                effectView = nil
            } else if effectView == nil {
                let effect = UIVisualEffectView(effect: nil)
                effect.clipsToBounds = true
                effect.isUserInteractionEnabled = false
                effect.contentView.addSubview(tintOverlay)
                contentContainer.insertSubview(effect, belowSubview: scrollView)
                effectView = effect
            }
            updateCornerAppearance()
        }
        customSurfaceController?.view.clipsToBounds = true
        customSurfaceController?.view.layer.masksToBounds = true
        customSurfaceController?.view.isHidden = false
        tintOverlay.backgroundColor = .clear

        if UIAccessibility.isReduceTransparencyEnabled {
            surfaceEffect = nil
            switch configuration.surface {
            case .none:
                surfaceView.backgroundColor = .clear
                customSurfaceController?.view.isHidden = true
            case let .color(color):
                let resolvedColor = UIColor(color).resolvedColor(with: traitCollection)
                if resolvedColor.cgColor.alpha >= 0.999 {
                    surfaceView.backgroundColor = resolvedColor
                } else {
                    surfaceView.backgroundColor = .secondarySystemBackground
                }
                customSurfaceController?.view.isHidden = true
            case .customWithReducedTransparencyFallback:
                // The semantic surface underneath guarantees opacity even if a caller's
                // fallback view contains decorative translucent regions.
                surfaceView.backgroundColor = .secondarySystemBackground
                customSurfaceController?.view.isHidden = false
            case .custom:
                surfaceView.backgroundColor = .secondarySystemBackground
                customSurfaceController?.view.isHidden = true
            case .visualEffect, .material:
                surfaceView.backgroundColor = .secondarySystemBackground
                customSurfaceController?.view.isHidden = true
            }
            return
        }

        switch configuration.surface {
        case .none:
            surfaceEffect = nil
            surfaceView.backgroundColor = .clear
        case let .visualEffect(effect):
            surfaceEffect = effect
            surfaceView.backgroundColor = .clear
        case let .material(style, tint):
            surfaceEffect = UIBlurEffect(style: style)
            surfaceView.backgroundColor = .clear
            tintOverlay.backgroundColor = tint.map { UIColor($0).withAlphaComponent(0.18) }
        case let .color(color):
            surfaceEffect = nil
            surfaceView.backgroundColor = UIColor(color)
        case .custom, .customWithReducedTransparencyFallback:
            surfaceEffect = nil
            surfaceView.backgroundColor = .clear
        }
    }

    private func updateCornerAppearance() {
        let clipsPanel = configuration.surface.drawsContainerBackground
            || configuration.animation.containerTransition == .sourceExpansion
        for view in [effectView, surfaceView, customSurfaceController?.view, scrollView].compactMap(\.self) {
            let radius = view === scrollView && !clipsPanel ? 0 : configuration.layout.cornerRadius
            if #available(iOS 26.0, *) {
                view.cornerConfiguration = .corners(radius: .fixed(radius))
            } else {
                view.layer.cornerRadius = radius
                view.layer.cornerCurve = .continuous
                view.clipsToBounds = true
            }
        }
    }

    private func hasEquivalentSurface(
        _ lhs: PresentationSurface,
        configuration rhs: PresentationSurface
    ) -> Bool {
        switch (lhs, rhs) {
        case (.none, .none):
            return true
        case let (.visualEffect(lhsEffect), .visualEffect(rhsEffect)):
            return lhsEffect === rhsEffect
        case let (
            .material(lhsStyle, lhsTint),
            .material(rhsStyle, rhsTint)
        ):
            guard lhsStyle == rhsStyle else { return false }
            switch (lhsTint, rhsTint) {
            case (nil, nil):
                return true
            case let (.some(lhsColor), .some(rhsColor)):
                return UIColor(lhsColor).isEqual(UIColor(rhsColor))
            default:
                return false
            }
        case let (.color(lhsColor), .color(rhsColor)):
            return UIColor(lhsColor).isEqual(UIColor(rhsColor))
        case (.custom, .custom),
             (.customWithReducedTransparencyFallback, .customWithReducedTransparencyFallback):
            // AnyView has no semantic equality; rebuild it so captured SwiftUI state
            // can update while the presentation remains open.
            return false
        default:
            return false
        }
    }

    private func updateCustomSurface() {
        let surface: AnyView
        switch configuration.surface {
        case let .custom(customSurface):
            surface = customSurface
        case let .customWithReducedTransparencyFallback(customSurface, fallback):
            surface = UIAccessibility.isReduceTransparencyEnabled
                ? fallback
                : customSurface
        default:
            if let controller = customSurfaceController {
                controller.willMove(toParent: nil)
                controller.view.removeFromSuperview()
                controller.removeFromParent()
                customSurfaceController = nil
            }
            return
        }
        let rootView = environmentSnapshot.applying(to: surface)
        if let controller = customSurfaceController {
            controller.rootView = rootView
            return
        }
        let controller = UIHostingController(rootView: rootView)
        controller.view.backgroundColor = .clear
        controller.view.isOpaque = false
        controller.view.clipsToBounds = true
        controller.safeAreaRegions = []
        addChild(controller)
        contentContainer.insertSubview(controller.view, aboveSubview: surfaceView)
        controller.didMove(toParent: self)
        customSurfaceController = controller
    }

    private func layoutMenuSubviews() {
        let panelBounds = contentContainer.bounds
        surfaceView.frame = panelBounds
        if let effectView {
            effectView.frame = panelBounds
            tintOverlay.frame = panelBounds
        }
        scrollView.frame = panelBounds
        customSurfaceController?.view.frame = panelBounds

        // The content stays at its measured size during motion. Setting frame
        // with a non-identity transform would cancel the requested translation.
        let size = CGSize(width: finalContentFrame.width, height: measuredContentSize.height)
        if contentController.view.bounds.size != size {
            contentController.view.bounds.size = size
        }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        if contentController.view.center != center { contentController.view.center = center }
        if scrollView.contentSize != size { scrollView.contentSize = size }
        let scrolls = resolvedLayout?.isVerticallyScrollable == true
        scrollView.isScrollEnabled = scrolls
        scrollView.alwaysBounceVertical = scrolls
        scrollView.clipsToBounds = scrolls || configuration.surface.drawsContainerBackground
            || configuration.animation.containerTransition == .sourceExpansion
        if configuration.surface.drawsContainerBackground {
            if shadowBounds != panelBounds || shadowRadius != configuration.layout.cornerRadius {
                shadowBounds = panelBounds
                shadowRadius = configuration.layout.cornerRadius
                contentContainer.layer.shadowPath = UIBezierPath(
                    roundedRect: panelBounds, cornerRadius: shadowRadius
                ).cgPath
            }
        } else if shadowBounds != nil {
            shadowBounds = nil
            contentContainer.layer.shadowPath = nil
        }
    }

    private func attachSourceProxyToHost() {
        guard let sourceProxy, sourceProxy.superview !== view else { return }
        sourceProxy.isUserInteractionEnabled = false
        sourceProxy.isAccessibilityElement = false
        sourceProxy.accessibilityElementsHidden = true

        let convertedCenter: CGPoint
        if let sourceSuperview = sourceProxy.superview {
            convertedCenter = sourceSuperview.convert(sourceProxy.center, to: view)
        } else {
            let fallback = presentationSourceFrame ?? initialSourceFrame(in: view)
            convertedCenter = CGPoint(x: fallback.midX, y: fallback.midY)
        }
        let size = sourceProxy.bounds.size
        sourceProxy.transform = .identity
        view.insertSubview(sourceProxy, belowSubview: contentContainer)
        sourceProxy.bounds = CGRect(origin: .zero, size: size)
        sourceProxy.center = convertedCenter

        let convertedFrame = CGRect(
            x: convertedCenter.x - size.width / 2,
            y: convertedCenter.y - size.height / 2,
            width: size.width,
            height: size.height
        )
        if presentationSourceFrame.map({ !$0.isApproximatelyEqual(to: convertedFrame) }) ?? true {
            presentationSourceFrame = convertedFrame
            resolveLayout(using: convertedFrame)
        }
    }

    private func setUntransformedFrame(_ frame: CGRect, on targetView: UIView) {
        targetView.transform = .identity
        targetView.bounds = CGRect(origin: .zero, size: frame.size)
        targetView.center = CGPoint(x: frame.midX, y: frame.midY)
    }

    private func initialSourceFrame(in coordinateView: UIView) -> CGRect {
        guard let sourceCoordinateView else { return initialSourceFrame }
        return sourceCoordinateView.convert(initialSourceFrame, to: coordinateView)
    }

    private func handoffSourceProxyToSourceCoordinateView() -> UIView? {
        guard let sourceProxy else { return nil }
        guard configuration.animation.sourceTransition.usesDetachedSourceProxy else {
            sourceProxy.removeFromSuperview()
            self.sourceProxy = nil
            return nil
        }
        guard let sourceCoordinateView, let sourceSuperview = sourceProxy.superview else {
            sourceProxy.removeFromSuperview()
            self.sourceProxy = nil
            return nil
        }

        sourceProxy.transform = .identity
        let convertedCenter = sourceSuperview.convert(
            sourceProxy.center,
            to: sourceCoordinateView
        )
        sourceCoordinateView.addSubview(sourceProxy)
        sourceProxy.center = convertedCenter
        // Keep any matched cutouts until the proxy is removed. Unmasking it
        // here would briefly put the old source image over the live content.
        sourceProxy.alpha = 1
        self.sourceProxy = nil
        return sourceProxy
    }

    private func configureSourceProxyForPresentation() {
        guard let sourceProxy else { return }
        setUntransformedFrame(
            presentationSourceFrame ?? initialSourceFrame(in: view),
            on: sourceProxy
        )
        switch configuration.animation.sourceTransition {
        case .hidden:
            sourceProxy.alpha = 0
        case .fade, .moveAndFade:
            // The detached proxy bridges the single display commit used to hide the
            // live SwiftUI source, then disappears alongside the expanding panel.
            sourceProxy.alpha = 1
        }
    }

    private func sourceTranslationTransform(from sourceFrame: CGRect) -> CGAffineTransform {
        guard case let .moveAndFade(distance) = configuration.animation.sourceTransition,
              distance > 0
        else {
            return .identity
        }
        return PresentationTransitionGeometry.translation(
            from: sourceFrame,
            toward: finalContentFrame,
            distance: distance
        )
    }

    private var sharesDestinationSnapshot: Bool {
        configuration.animation.elementTransition == .matched
            && configuration.animation.sourceTransition == .hidden
    }

    private var contentIsStationary: Bool {
        // A missing or clipped endpoint cannot safely travel. Fade the
        // unpaired panel instead of flashing it onscreen at its final size.
        if sharesDestinationSnapshot, matchedElementOverlays.isEmpty,
           configuration.transitionRegistry?.hasDestinationSnapshot == true
        {
            return false
        }
        if case .identity = configuration.animation.contentTransition {
            return true
        }
        return false
    }

    private func contentTransitionTransform(toward sourceFrame: CGRect) -> CGAffineTransform {
        PresentationTransitionGeometry.contentTransform(
            sourceFrame: sourceFrame,
            finalFrame: finalContentFrame,
            transition: configuration.animation.contentTransition
        )
    }

    private func setPresentedContainerGeometry() {
        contentContainer.bounds = CGRect(origin: .zero, size: finalContentFrame.size)
        contentContainer.center = CGPoint(x: finalContentFrame.midX, y: finalContentFrame.midY)
        contentContainer.transform = .identity
        contentContainer.alpha = 1
    }

    private func setInitialContainerGeometry(toward sourceFrame: CGRect) {
        switch configuration.animation.containerTransition {
        case .sourceExpansion:
            let collapsed = PresentationTransitionGeometry.collapsedFrame(
                toward: sourceFrame,
                limitedTo: finalContentFrame
            )
            contentContainer.bounds = CGRect(origin: .zero, size: collapsed.size)
            contentContainer.center = CGPoint(x: collapsed.midX, y: collapsed.midY)
            contentContainer.transform = .identity
            contentContainer.alpha = 1
        case let .scale(factor, anchor):
            let scaleAnchor = PresentationTransitionGeometry.scaleAnchor(
                anchor,
                sourceFrame: sourceFrame,
                finalFrame: finalContentFrame
            )
            contentContainer.bounds = CGRect(origin: .zero, size: finalContentFrame.size)
            contentContainer.center = PresentationTransitionGeometry.scaledCenter(
                finalCenter: CGPoint(x: finalContentFrame.midX, y: finalContentFrame.midY),
                scale: factor,
                around: scaleAnchor
            )
            contentContainer.transform = CGAffineTransform(scaleX: factor, y: factor)
            contentContainer.alpha = 1
        case .fade:
            contentContainer.bounds = CGRect(origin: .zero, size: finalContentFrame.size)
            contentContainer.center = CGPoint(x: finalContentFrame.midX, y: finalContentFrame.midY)
            contentContainer.transform = .identity
            contentContainer.alpha = 0
        case .identity:
            setPresentedContainerGeometry()
        }
    }

    private func prepareMatchedElementOverlays(
        isPresenting: Bool,
        reduceMotion: Bool
    ) {
        removeMatchedElementOverlays()
        guard !reduceMotion,
              configuration.animation.elementTransition.usesMatchedElements,
              let registry = configuration.transitionRegistry,
              let sourceCoordinateView
        else {
            return
        }
        let animation = configuration.animation
        if isPresenting {
            guard animation.presentationDuration > 0 || animation.dismissalDuration > 0 else { return }
            // Both sets of anchors now exist, and the live source is still
            // visible. Never rasterize an unmatched source or a disabled pair.
            registry.prepareSources(
                in: sourceCoordinateView, matchedOnly: true, sharesDestinationSnapshot: sharesDestinationSnapshot
            )
            guard animation.presentationDuration > 0 else { return }
        } else {
            registry.refreshPreparedSourceFrames(in: sourceCoordinateView)
            contentController.view.layoutIfNeeded()
        }

        var overlays: [MatchedElementOverlay] = []
        for match in registry.matches() {
            var sourceFrame = sourceCoordinateView.convert(match.source.frame, to: view)
            var destinationFrame = match.destinationAnchor.convert(
                match.destinationAnchor.bounds,
                to: view
            )
            guard sourceFrame.isRenderableTransitionFrame,
                  destinationFrame.isRenderableTransitionFrame,
                  match.destinationAnchor.isDescendant(of: contentController.view),
                  view.bounds.intersects(sourceFrame),
                  finalContentFrame.insetBy(dx: -0.5, dy: -0.5).contains(destinationFrame)
            else {
                continue
            }

            let destinationImage = match.destinationSnapshot == nil
                ? contentController.view.presentationSnapshot(
                    of: match.destinationAnchor.convert(
                        match.destinationAnchor.bounds, to: contentController.view
                    ),
                    fromCurrentLayout: true
                )
                : nil
            let sourceVisual: TransitionVisual?
            var sourceRotation: CGFloat = 0
            var destinationRotation: CGFloat = 0
            if sharesDestinationSnapshot, match.source.customSnapshot == nil, match.destinationSnapshot != nil {
                sourceVisual = nil
                sourceRotation = resolveRotation(of: match.sourceAnchor, frame: &sourceFrame)
                destinationRotation = resolveRotation(of: match.destinationAnchor, frame: &destinationFrame)
            } else {
                guard let visual = makeTransitionVisual(
                    customSnapshot: match.source.customSnapshot,
                    image: match.source.automaticSnapshot,
                    size: sourceFrame.size
                ) else { continue }
                sourceVisual = visual
            }
            guard let destinationVisual = makeTransitionVisual(
                customSnapshot: match.destinationSnapshot,
                image: destinationImage,
                size: destinationFrame.size,
                rasterize: sourceVisual == nil
            )
            else {
                continue
            }

            let overlay = MatchedElementOverlay(
                id: match.id,
                source: sourceVisual,
                destination: destinationVisual,
                sourceFrame: sourceFrame,
                destinationFrame: destinationFrame,
                sourceRotation: sourceRotation,
                destinationRotation: destinationRotation
            )
            let initialFrame = isPresenting ? sourceFrame : destinationFrame
            if let sourceVisual {
                position(sourceVisual, at: initialFrame)
                sourceVisual.view.alpha = isPresenting ? 1 : 0
            }
            position(destinationVisual, at: initialFrame, rotation: isPresenting ? sourceRotation : destinationRotation)
            destinationVisual.view.alpha = isPresenting && sourceVisual != nil ? 0 : 1
            overlays.append(overlay)
        }

        guard !overlays.isEmpty else { return }
        matchedElementOverlays = overlays
        for overlay in overlays {
            if let source = overlay.source { install(source) }
            install(overlay.destination)
        }
        maskMatchedSourceRegions()
        registry.setDestinationsHidden(overlays.map(\.id), hidden: true)
        UIView.performWithoutAnimation {
            contentController.view.setNeedsLayout()
            contentController.view.layoutIfNeeded()
        }
    }

    // A whole-source fade must not leave a second copy of the hero behind.
    // Cut out only the moving regions, retaining any surrounding source chrome.
    private func maskMatchedSourceRegions() {
        guard let sourceProxy else { return }
        let source = dismissalTargetFrame ?? presentationSourceFrame ?? initialSourceFrame(in: view)
        let bounds = CGRect(origin: .zero, size: source.size)
        let mask = CAShapeLayer()
        mask.frame = bounds
        var path = CGPath(rect: bounds, transform: nil)
        for overlay in matchedElementOverlays {
            let region = overlay.sourceFrame.offsetBy(dx: -source.minX, dy: -source.minY)
            path = path.subtracting(CGPath(rect: region, transform: nil))
        }
        mask.path = path
        sourceProxy.layer.mask = mask
    }

    private func applyMatchedElementState(isPresenting: Bool) {
        if case let .matchedArc(lift, stagger) =
            configuration.animation.elementTransition
        {
            applyCurvedMatchedElementState(
                isPresenting: isPresenting,
                lift: lift,
                stagger: stagger
            )
            return
        }

        for overlay in matchedElementOverlays {
            let finalFrame = isPresenting ? overlay.destinationFrame : overlay.sourceFrame
            if let source = overlay.source {
                position(source, at: finalFrame)
                source.view.alpha = isPresenting ? 0 : 1
                overlay.destination.view.alpha = isPresenting ? 1 : 0
            }
            position(
                overlay.destination, at: finalFrame,
                rotation: isPresenting ? overlay.destinationRotation : overlay.sourceRotation
            )
        }
    }

    private func applyCurvedMatchedElementState(
        isPresenting: Bool,
        lift: CGFloat,
        stagger: TimeInterval
    ) {
        let totalDuration = isPresenting
            ? configuration.animation.presentationDuration
            : configuration.animation.dismissalDuration
        let now = CACurrentMediaTime()

        for (index, overlay) in matchedElementOverlays.enumerated() {
            guard let source = overlay.source else { continue }
            let delay = min(
                PresentationElementArcGeometry.delay(
                    index: index,
                    count: matchedElementOverlays.count,
                    stagger: stagger,
                    isPresenting: isPresenting
                ),
                totalDuration * 0.6
            )
            let activeDuration = totalDuration - delay
            let path = PresentationElementArcGeometry.path(
                source: CGPoint(
                    x: overlay.sourceFrame.midX,
                    y: overlay.sourceFrame.midY
                ),
                destination: CGPoint(
                    x: overlay.destinationFrame.midX,
                    y: overlay.destinationFrame.midY
                ),
                lift: lift,
                isPresenting: isPresenting
            )
            let finalFrame = isPresenting
                ? overlay.destinationFrame
                : overlay.sourceFrame

            applyCurvedState(
                to: source,
                finalFrame: finalFrame,
                path: path,
                opacityFrom: isPresenting ? 1 : 0,
                opacityTo: isPresenting ? 0 : 1,
                beginTime: now + delay,
                duration: activeDuration
            )
            applyCurvedState(
                to: overlay.destination,
                finalFrame: finalFrame,
                path: path,
                opacityFrom: isPresenting ? 0 : 1,
                opacityTo: isPresenting ? 1 : 0,
                beginTime: now + delay,
                duration: activeDuration
            )
        }
    }

    private func applyCurvedState(
        to visual: TransitionVisual,
        finalFrame: CGRect,
        path: CGPath?,
        opacityFrom: Float,
        opacityTo: Float,
        beginTime: CFTimeInterval,
        duration: TimeInterval
    ) {
        let layer = visual.view.layer
        let initialTransform = layer.transform
        UIView.performWithoutAnimation {
            position(visual, at: finalFrame)
            visual.view.alpha = CGFloat(opacityTo)
        }
        let timing = CAMediaTimingFunction(controlPoints: 0.32, 0, 0.2, 1)
        var animations: [CAAnimation] = []

        if let path {
            let position = CAKeyframeAnimation(keyPath: "position")
            position.path = path
            position.duration = duration
            position.timingFunction = timing
            animations.append(position)
        }

        let scale = CABasicAnimation(keyPath: "transform")
        scale.fromValue = initialTransform
        scale.toValue = layer.transform
        scale.duration = duration
        scale.timingFunction = timing
        animations.append(scale)

        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [opacityFrom, opacityFrom, opacityTo]
        opacity.keyTimes = [0, 0.12, 1]
        opacity.duration = duration
        opacity.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animations.append(opacity)

        let group = CAAnimationGroup()
        group.animations = animations
        group.beginTime = layer.convertTime(beginTime, from: nil)
        group.fillMode = .backwards
        group.duration = duration
        layer.add(group, forKey: "presentation.arc")
    }

    private func makeTransitionVisual(
        customSnapshot: AnyView?,
        image: UIImage?,
        size: CGSize,
        rasterize: Bool = false
    ) -> TransitionVisual? {
        guard size.width > 0, size.height > 0 else { return nil }
        if let customSnapshot {
            let sizedSnapshot = AnyView(
                customSnapshot.frame(width: size.width, height: size.height)
            )
            if rasterize {
                let renderer = ImageRenderer(content: environmentSnapshot.applying(to: sizedSnapshot))
                renderer.scale = max(1, environmentSnapshot.displayScale)
                if let image = renderer.uiImage {
                    return TransitionVisual(view: UIImageView(image: image), controller: nil, baseSize: size)
                }
            }
            let controller = UIHostingController(
                rootView: environmentSnapshot.applying(to: sizedSnapshot)
            )
            controller.view.backgroundColor = .clear
            controller.view.isOpaque = false
            controller.safeAreaRegions = []
            controller.view.isUserInteractionEnabled = false
            controller.view.clipsToBounds = false
            // Keep the SwiftUI root at its native bounds. A transform on the
            // hosting view itself can make SwiftUI cull part of its drawing
            // against the smaller model frame while the layer is still moving.
            let carrier = UIView(frame: CGRect(origin: .zero, size: size))
            carrier.isUserInteractionEnabled = false
            controller.view.frame = carrier.bounds
            return TransitionVisual(view: carrier, controller: controller, baseSize: size)
        }
        guard let image else { return nil }
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleToFill
        imageView.isUserInteractionEnabled = false
        imageView.isAccessibilityElement = false
        return TransitionVisual(view: imageView, controller: nil, baseSize: size)
    }

    private func install(_ visual: TransitionVisual) {
        if let controller = visual.controller {
            addChild(controller)
            visual.view.addSubview(controller.view)
        }
        visual.view.accessibilityElementsHidden = true
        view.addSubview(visual.view)
        visual.controller?.didMove(toParent: self)
        visual.view.layoutIfNeeded()
    }

    // convert(rect:) encloses a rotated view in a larger axis-aligned box. Keep that
    // box for visibility checks, then recover the real edge lengths for rendering.
    private func resolveRotation(of anchor: UIView?, frame: inout CGRect) -> CGFloat {
        guard let anchor, anchor.window === view.window else { return 0 }
        let bounds = anchor.bounds
        let origin = anchor.convert(bounds.origin, to: view)
        let right = anchor.convert(CGPoint(x: bounds.maxX, y: bounds.minY), to: view)
        let angle = atan2(right.y - origin.y, right.x - origin.x)
        guard angle.isFinite, abs(angle) > 0.0001 else { return 0 }
        let bottom = anchor.convert(CGPoint(x: bounds.minX, y: bounds.maxY), to: view)
        let width = hypot(right.x - origin.x, right.y - origin.y)
        let height = hypot(bottom.x - origin.x, bottom.y - origin.y)
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return 0 }
        frame = CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height)
        return angle
    }

    private func position(_ visual: TransitionVisual, at frame: CGRect, rotation: CGFloat = 0) {
        visual.view.bounds = CGRect(origin: .zero, size: visual.baseSize)
        visual.view.center = CGPoint(x: frame.midX, y: frame.midY)
        visual.view.transform = CGAffineTransform(rotationAngle: rotation).scaledBy(
            x: frame.width / visual.baseSize.width,
            y: frame.height / visual.baseSize.height
        )
    }

    private func removeMatchedElementOverlays(restoringContent: Bool = true) {
        guard !matchedElementOverlays.isEmpty else { return }
        sourceProxy?.layer.mask = nil
        configuration.transitionRegistry?.setDestinationsHidden(
            matchedElementOverlays.map(\.id),
            hidden: false
        )
        if restoringContent {
            UIView.performWithoutAnimation {
                contentController.view.setNeedsLayout()
                contentController.view.layoutIfNeeded()
            }
        }
        for overlay in matchedElementOverlays {
            if let source = overlay.source { remove(source) }
            remove(overlay.destination)
        }
        matchedElementOverlays.removeAll(keepingCapacity: false)
    }

    private func remove(_ visual: TransitionVisual) {
        visual.controller?.willMove(toParent: nil)
        visual.view.removeFromSuperview()
        visual.controller?.removeFromParent()
    }

    private func makeHostedContentView() -> AnyView {
        let dismissAction = PresentationDismissAction { [weak self] completion in
            self?.requestDismissal(
                reason: .content,
                actionAfterDismissal: completion
            )
        }

        return AnyView(
            content.view
                .environment(\.dismissPresentation, dismissAction)
                .environment(
                    \.presentationSourceAlignmentRegistry,
                    sourceAlignmentRegistry
                )
        )
    }

    private func requestDismissal(
        reason: PresentationDismissReason,
        actionAfterDismissal: PresentationDismissAction.Completion? = nil,
        animated: Bool = true,
        playsCollapseHaptic: Bool = true
    ) {
        guard !isDismissingMenu else {
            presentationLog.log(
                .debug,
                .diagnostic,
                "Duplicate dismissal request ignored",
                category: .presentation,
                payload: [
                    .dismissReason(reason),
                    .bool("presentationCompleted", presentationCompleted),
                ]
            )
            return
        }
        guard presentationCompleted else {
            presentationLog.log(
                .debug,
                .state,
                "Dismissal deferred until presentation completes",
                category: .presentation,
                payload: [
                    .dismissReason(reason),
                    .bool("animated", animated),
                ]
            )
            deferredDismissal = DeferredDismissal(
                reason: reason,
                action: actionAfterDismissal,
                animated: animated
            )
            dismissControl.isEnabled = false
            return
        }
        presentationLog.log(
            .debug,
            .action,
            "Presentation host accepted dismissal request",
            category: .presentation,
            payload: [
                .dismissReason(reason),
                .bool("animated", animated),
                .bool("hostAttachedToWindow", viewIfLoaded?.window != nil),
            ]
        )
        isDismissingMenu = true
        contentController.view.isUserInteractionEnabled = false
        dismissControl.isEnabled = false
        pendingReason = reason
        pendingAction = actionAfterDismissal

        if reason != .environment, playsCollapseHaptic {
            if reason == .selection {
                // Keep selection and collapse perceptually distinct instead of asking
                // two generators to fire in the same run-loop turn.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.055) { [weak self] in
                    guard let self, self.isDismissingMenu else { return }
                    PresentationHapticPlayer.play(self.configuration.haptics.dismissal, in: self.view)
                }
            } else {
                PresentationHapticPlayer.play(configuration.haptics.dismissal, in: view)
            }
        }
        onDismissalStarted?(reason)
        dismissalHandler?(animated)
    }

    @objc
    private func backdropTapped() {
        requestDismissal(reason: .outsideTap)
    }

    @objc
    private func handleEscape() {
        requestDismissal(reason: .accessibilityEscape)
    }

    @objc
    private func sceneWillDeactivate(_ notification: Notification) {
        guard let scene = notification.object as? UIScene,
              scene === view.window?.windowScene
        else {
            return
        }
        guard !isDismissingMenu else { return }
        requestDismissal(reason: .environment, animated: false)
    }

    @objc
    private func accessibilityAppearanceDidChange() {
        guard isViewLoaded else { return }
        updateCustomSurface()
        configureSurface()
        if presentationCompleted, !isDismissingMenu {
            applyPresentedState(reduceMotion: true)
        }
        onAccessibilityAppearanceChanged?(configuration, finalContentFrame)
    }
}

@MainActor
enum PresentationHapticPlayer {
    static func play(_ feedback: PresentationHapticFeedback, in view: UIView) {
        switch feedback {
        case .none:
            return
        case .selection:
            let generator = UISelectionFeedbackGenerator(view: view)
            generator.prepare()
            generator.selectionChanged()
        case let .impact(style, intensity):
            let generator = UIImpactFeedbackGenerator(
                style: uiKitStyle(style),
                view: view
            )
            generator.prepare()
            generator.impactOccurred(intensity: intensity.clamped(to: 0 ... 1))
        }
    }

    private static func uiKitStyle(
        _ style: PresentationImpactStyle
    ) -> UIImpactFeedbackGenerator.FeedbackStyle {
        switch style {
        case .light: .light
        case .medium: .medium
        case .heavy: .heavy
        case .soft: .soft
        case .rigid: .rigid
        }
    }
}

private extension BinaryFloatingPoint {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

private extension CGRect {
    func isApproximatelyEqual(to other: CGRect, tolerance: CGFloat = 0.5) -> Bool {
        abs(minX - other.minX) <= tolerance
            && abs(minY - other.minY) <= tolerance
            && abs(width - other.width) <= tolerance
            && abs(height - other.height) <= tolerance
    }
}

private extension UIEdgeInsets {
    func isApproximatelyEqual(to other: UIEdgeInsets, tolerance: CGFloat = 0.5) -> Bool {
        abs(top - other.top) <= tolerance
            && abs(left - other.left) <= tolerance
            && abs(bottom - other.bottom) <= tolerance
            && abs(right - other.right) <= tolerance
    }
}
