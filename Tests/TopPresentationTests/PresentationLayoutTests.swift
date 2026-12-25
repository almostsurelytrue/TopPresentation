import SwiftUI
import Testing
import UIKit
@_spi(PresentationInternals) @testable import TopPresentation

@Suite("Presentation smart anchoring")
@MainActor
struct PresentationLayoutEngineTests {
    private let container = CGRect(x: 0, y: 0, width: 390, height: 844)
    private let safeArea = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    private let layout = PresentationLayout(
        preferredWidth: 280,
        maximumWidth: 340,
        screenEdgeInsets: EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
    )

    @Test("Every explicit anchor remains in the usable frame")
    func everyAnchorIsContained() {
        let horizontal: [PresentationHorizontalAnchor] = [.leading, .center, .trailing]
        let vertical: [PresentationVerticalAnchor] = [.top, .center, .bottom]

        for xAnchor in horizontal {
            for yAnchor in vertical {
                let result = resolve(
                    source: CGRect(x: 8, y: 760, width: 44, height: 44),
                    size: CGSize(width: 280, height: 360),
                    anchor: PresentationAnchor(horizontal: xAnchor, vertical: yAnchor)
                )
                #expect(result.availableFrame.contains(result.frame))
                #expect((0 ... 1).contains(result.sourceUnitPoint.x))
                #expect((0 ... 1).contains(result.sourceUnitPoint.y))
            }
        }
    }

    @Test("Automatic anchoring grows inward from all four corners")
    func automaticCornerPreferences() {
        let sources = [
            CGRect(x: 12, y: 70, width: 44, height: 44),
            CGRect(x: 334, y: 70, width: 44, height: 44),
            CGRect(x: 12, y: 744, width: 44, height: 44),
            CGRect(x: 334, y: 744, width: 44, height: 44),
        ]

        for source in sources {
            let result = resolve(
                source: source,
                size: CGSize(width: 286, height: 320),
                anchor: .automatic
            )
            #expect(result.availableFrame.contains(result.frame))
            if source.midY < container.midY {
                #expect(result.verticalAnchor == .top)
            } else {
                #expect(result.verticalAnchor == .bottom)
            }
        }
    }

    @Test("Oversized content is capped and marked scrollable")
    func oversizedContentScrolls() {
        let result = resolve(
            source: CGRect(x: 170, y: 400, width: 44, height: 44),
            size: CGSize(width: 2000, height: 4000),
            anchor: .automatic
        )

        #expect(result.availableFrame.contains(result.frame))
        #expect(result.frame.width > 0)
        #expect(result.frame.height > 0)
        #expect(result.frame.width <= layout.maximumWidth)
        #expect(result.frame.width <= result.availableFrame.width)
        #expect(result.frame.height <= result.availableFrame.height)
        #expect(result.isVerticallyScrollable)
    }

    @Test("Leading and trailing follow right-to-left layout")
    func rightToLeftAlignment() {
        let source = CGRect(x: 280, y: 300, width: 44, height: 44)
        let result = PresentationLayoutEngine.resolve(
            containerBounds: container,
            safeAreaInsets: safeArea,
            sourceFrame: source,
            measuredContentSize: CGSize(width: 180, height: 180),
            anchor: PresentationAnchor(horizontal: .leading, vertical: .top),
            layout: layout,
            layoutDirection: .rightToLeft
        )

        #expect(abs(result.frame.maxX - source.maxX) < 0.5)
        #expect(result.availableFrame.contains(result.frame))
    }

    @Test("Asymmetric semantic edge insets mirror in right-to-left layout")
    func semanticEdgeInsetsMirrorForRightToLeft() {
        let asymmetricLayout = PresentationLayout(
            preferredWidth: 180,
            maximumWidth: 240,
            screenEdgeInsets: EdgeInsets(
                top: 7,
                leading: 11,
                bottom: 13,
                trailing: 31
            )
        )
        let source = CGRect(x: 180, y: 200, width: 44, height: 44)
        let size = CGSize(width: 180, height: 160)
        let noSafeArea = UIEdgeInsets.zero
        let containerBounds = CGRect(x: 0, y: 0, width: 400, height: 600)

        let leftToRight = PresentationLayoutEngine.resolve(
            containerBounds: containerBounds,
            safeAreaInsets: noSafeArea,
            sourceFrame: source,
            measuredContentSize: size,
            anchor: .center,
            layout: asymmetricLayout,
            layoutDirection: .leftToRight
        )
        let rightToLeft = PresentationLayoutEngine.resolve(
            containerBounds: containerBounds,
            safeAreaInsets: noSafeArea,
            sourceFrame: source,
            measuredContentSize: size,
            anchor: .center,
            layout: asymmetricLayout,
            layoutDirection: .rightToLeft
        )

        let leftToRightLeftGap = leftToRight.availableFrame.minX
            - containerBounds.minX
        let leftToRightRightGap = containerBounds.maxX
            - leftToRight.availableFrame.maxX
        let rightToLeftLeftGap = rightToLeft.availableFrame.minX
            - containerBounds.minX
        let rightToLeftRightGap = containerBounds.maxX
            - rightToLeft.availableFrame.maxX

        #expect(leftToRightLeftGap == rightToLeftRightGap)
        #expect(leftToRightRightGap == rightToLeftLeftGap)
        #expect(leftToRightLeftGap < leftToRightRightGap)
        #expect(rightToLeftLeftGap > rightToLeftRightGap)
        #expect(leftToRight.availableFrame.minY == rightToLeft.availableFrame.minY)
        #expect(leftToRight.availableFrame.maxY == rightToLeft.availableFrame.maxY)
    }

    @Test("Randomized placements preserve finite containment", arguments: [1, 7, 42, 2026])
    func randomizedContainment(seed: UInt64) {
        var generator = LinearCongruentialGenerator(seed: seed)
        for _ in 0 ..< 250 {
            let source = CGRect(
                x: generator.next(in: -40 ... 430),
                y: generator.next(in: -80 ... 900),
                width: generator.next(in: 1 ... 120),
                height: generator.next(in: 1 ... 120)
            )
            let size = CGSize(
                width: generator.next(in: 1 ... 900),
                height: generator.next(in: 1 ... 1600)
            )
            let result = resolve(source: source, size: size, anchor: .automatic)

            #expect(result.availableFrame.contains(result.frame))
            #expect(result.frame.minX.isFinite)
            #expect(result.frame.minY.isFinite)
            #expect(result.frame.width.isFinite)
            #expect(result.frame.height.isFinite)
        }
    }

    private func resolve(
        source: CGRect,
        size: CGSize,
        anchor: PresentationAnchor
    ) -> ResolvedPresentationLayout {
        PresentationLayoutEngine.resolve(
            containerBounds: container,
            safeAreaInsets: safeArea,
            sourceFrame: source,
            measuredContentSize: size,
            anchor: anchor,
            layout: layout,
            layoutDirection: .leftToRight
        )
    }
}

@Suite("Presentation transition geometry")
@MainActor
struct PresentationTransitionGeometryTests {
    @Test("Collapsed frame stays centered on a distant source")
    func collapsedFramePreservesSourceCenter() {
        let source = CGRect(x: 20, y: 40, width: 44, height: 36)
        let finalMenu = CGRect(x: 250, y: 500, width: 120, height: 180)

        let collapsed = PresentationTransitionGeometry.collapsedFrame(
            toward: source,
            limitedTo: finalMenu
        )

        #expect(collapsed == source)
        #expect(collapsed.midX == source.midX)
        #expect(collapsed.midY == source.midY)
        #expect(collapsed.maxX < finalMenu.minX)
        #expect(collapsed.maxY < finalMenu.minY)
    }

    @Test("Collapsed dimensions are capped without moving the source center")
    func collapsedFrameCapsDimensions() {
        let source = CGRect(x: -100, y: 20, width: 240, height: 160)
        let finalMenu = CGRect(x: 300, y: 500, width: 90, height: 70)

        let collapsed = PresentationTransitionGeometry.collapsedFrame(
            toward: source,
            limitedTo: finalMenu
        )

        #expect(collapsed.size == finalMenu.size)
        #expect(collapsed.midX == source.midX)
        #expect(collapsed.midY == source.midY)
    }

    @Test("Translation has the requested magnitude toward the menu")
    func translationUsesNormalizedDirection() {
        let source = CGRect(x: 10, y: 20, width: 20, height: 20)
        let finalMenu = CGRect(x: 40, y: 60, width: 20, height: 20)

        let transform = PresentationTransitionGeometry.translation(
            from: source,
            toward: finalMenu,
            distance: 25
        )

        let sourceToMenu = CGVector(
            dx: finalMenu.midX - source.midX,
            dy: finalMenu.midY - source.midY
        )
        let crossProduct = transform.tx * sourceToMenu.dy
            - transform.ty * sourceToMenu.dx
        let dotProduct = transform.tx * sourceToMenu.dx
            + transform.ty * sourceToMenu.dy

        #expect(abs(crossProduct) < 0.001)
        #expect(dotProduct > 0)
        #expect(abs(hypot(transform.tx, transform.ty) - 25) < 0.001)
    }

    @Test("Translation is identity for zero distance or coincident centers")
    func translationHandlesDegenerateDistances() {
        let source = CGRect(x: 10, y: 20, width: 20, height: 20)
        let finalMenu = CGRect(x: 40, y: 60, width: 20, height: 20)
        let coincidentMenu = CGRect(x: 0, y: 10, width: 40, height: 40)

        #expect(
            PresentationTransitionGeometry.translation(
                from: source,
                toward: finalMenu,
                distance: 0
            ) == .identity
        )
        #expect(
            PresentationTransitionGeometry.translation(
                from: source,
                toward: coincidentMenu,
                distance: 25
            ) == .identity
        )
    }
}

@Suite("Presentation UIKit transition lifecycle")
@MainActor
struct PresentationTransitionLifecycleTests {
    @Test("Presentation reparents the source proxy without changing its source frame")
    func presentationReparentsSourceProxyInHostCoordinates() {
        let rootView = UIView(frame: CGRect(x: 0, y: 0, width: 600, height: 900))
        let containerView = UIView(frame: CGRect(x: 47, y: 83, width: 390, height: 700))
        rootView.addSubview(containerView)

        let sourceFrame = CGRect(x: 310, y: 500, width: 44, height: 36)
        let sourceProxy = UIView(frame: sourceFrame)
        rootView.addSubview(sourceProxy)
        let host = makeHost(
            sourceFrame: sourceFrame,
            sourceProxy: sourceProxy,
            sourceCoordinateView: rootView
        ) { coordinateView in
            rootView.convert(sourceFrame, to: coordinateView)
        }

        install(host, in: containerView)
        host.prepareForPresentationAnimation(reduceMotion: false)

        #expect(sourceProxy.superview === host.view)
        #expect(sourceProxy.bounds.width > 0)
        #expect(sourceProxy.bounds.height > 0)
        let sourceFrameInHost = rootView.convert(sourceFrame, to: host.view)
        #expect(sourceFrameInHost.contains(sourceProxy.center))
    }

    @Test("Nonanimated dismissal retargets a transformed proxy to the current source")
    func nonanimatedDismissalRetargetsTransformedProxy() {
        let rootView = UIView(frame: CGRect(x: 0, y: 0, width: 600, height: 900))
        let containerView = UIView(frame: CGRect(x: 31, y: 67, width: 390, height: 700))
        rootView.addSubview(containerView)

        let initialSourceFrame = CGRect(x: 300, y: 520, width: 44, height: 44)
        let sourceView = UIView(frame: initialSourceFrame)
        rootView.addSubview(sourceView)
        let sourceProxy = UIView(frame: initialSourceFrame)
        rootView.addSubview(sourceProxy)
        let host = makeHost(
            sourceFrame: initialSourceFrame,
            sourceProxy: sourceProxy,
            sourceCoordinateView: rootView
        ) { coordinateView in
            sourceView.convert(sourceView.bounds, to: coordinateView)
        }

        install(host, in: containerView)
        host.prepareForPresentationAnimation(reduceMotion: false)
        host.applyPresentedState(reduceMotion: false)
        #expect(sourceProxy.transform != .identity)

        sourceView.frame = CGRect(x: 72, y: 190, width: 56, height: 48)
        host.dismissalDidFinish()

        #expect(sourceProxy.superview === rootView)
        #expect(sourceProxy.transform == .identity)
        #expect(sourceProxy.alpha == 1)
        #expect(sourceProxy.frame.contains(sourceView.center))
        #expect(sourceView.frame.contains(sourceProxy.center))
    }

    @Test("Presentation preflight uses the container safe area")
    func presentationPreflightUsesContainerSafeArea() {
        let rootView = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let safeArea = UIEdgeInsets(top: 100, left: 30, bottom: 80, right: 40)
        let containerView = FixedSafeAreaView(
            frame: rootView.bounds,
            safeAreaInsets: safeArea
        )
        rootView.addSubview(containerView)
        let sourceFrame = CGRect(x: 8, y: 8, width: 44, height: 44)
        let host = makeHost(
            sourceFrame: sourceFrame,
            sourceProxy: nil,
            sourceCoordinateView: rootView,
            configuration: PresentationConfiguration(placement: .source(.topLeading))
        ) { coordinateView in
            rootView.convert(sourceFrame, to: coordinateView)
        }

        host.prepareLayoutForPresentation(in: containerView)

        let availableFrame = CGRect(
            x: safeArea.left + 12,
            y: safeArea.top + 12,
            width: containerView.bounds.width - safeArea.left - safeArea.right - 24,
            height: containerView.bounds.height - safeArea.top - safeArea.bottom - 24
        )
        #expect(availableFrame.contains(host.finalContentFrame))
        let leadingGap = host.finalContentFrame.minX - availableFrame.minX
        let trailingGap = availableFrame.maxX - host.finalContentFrame.maxX
        let topGap = host.finalContentFrame.minY - availableFrame.minY
        let bottomGap = availableFrame.maxY - host.finalContentFrame.maxY
        #expect(leadingGap <= trailingGap)
        #expect(topGap <= bottomGap)
    }

    @Test("Locked transition layout does not repeatedly sample the live source")
    func lockedTransitionSkipsLiveSourceSampling() {
        let rootView = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let containerView = UIView(frame: rootView.bounds)
        rootView.addSubview(containerView)
        let sourceFrame = CGRect(x: 24, y: 700, width: 44, height: 44)
        var providerCallCount = 0
        let host = makeHost(
            sourceFrame: sourceFrame,
            sourceProxy: nil,
            sourceCoordinateView: rootView
        ) { coordinateView in
            providerCallCount += 1
            return rootView.convert(sourceFrame, to: coordinateView)
        }

        host.prepareLayoutForPresentation(in: containerView)
        providerCallCount = 0
        for _ in 0 ..< 20 {
            host.updateLayoutForContainerChange()
        }

        #expect(providerCallCount == 0)
    }

    @Test("A genuine container resize reacquires the live source")
    func containerResizeReacquiresLiveSource() {
        let rootView = UIView(frame: CGRect(x: 0, y: 0, width: 700, height: 900))
        let containerView = UIView(frame: CGRect(x: 40, y: 80, width: 390, height: 700))
        rootView.addSubview(containerView)
        let sourceView = UIView(frame: CGRect(x: 64, y: 220, width: 44, height: 44))
        rootView.addSubview(sourceView)
        let host = makeHost(
            sourceFrame: sourceView.frame,
            sourceProxy: nil,
            sourceCoordinateView: rootView,
            configuration: PresentationConfiguration(placement: .source(.topLeading))
        ) { coordinateView in
            sourceView.convert(sourceView.bounds, to: coordinateView)
        }

        install(host, in: containerView)
        host.prepareForPresentationAnimation(reduceMotion: false)
        host.applyPresentedState(reduceMotion: false)
        host.presentationDidFinish()
        let initialMenuFrame = host.finalContentFrame
        let initialSource = sourceView.convert(sourceView.bounds, to: host.view)

        containerView.frame.size.width = 520
        host.view.frame = containerView.bounds
        sourceView.frame.origin.x = 210
        host.updateLayoutForContainerChange()
        let expectedSource = sourceView.convert(sourceView.bounds, to: host.view)

        #expect(host.finalContentFrame != initialMenuFrame)
        let sourceTravel = expectedSource.midX - initialSource.midX
        let menuTravel = host.finalContentFrame.midX - initialMenuFrame.midX
        #expect(sourceTravel * menuTravel > 0)
        #expect(
            abs(host.finalContentFrame.minX - expectedSource.minX)
                < abs(initialMenuFrame.minX - expectedSource.minX)
        )
    }

    private func install(
        _ host: PresentationHostViewController,
        in containerView: UIView
    ) {
        host.prepareLayoutForPresentation(in: containerView)
        containerView.addSubview(host.view)
        host.view.frame = containerView.bounds
        host.view.layoutIfNeeded()
    }

    private func makeHost(
        sourceFrame: CGRect,
        sourceProxy: UIView?,
        sourceCoordinateView: UIView,
        configuration: PresentationConfiguration? = nil,
        sourceFrameProvider: @escaping @MainActor (UIView) -> CGRect?
    ) -> PresentationHostViewController {
        let configuration = configuration ?? PresentationConfiguration(
            animation: PresentationAnimationConfiguration(
                sourceTransition: .moveAndFade(distance: 12)
            )
        )
        return PresentationHostViewController(
            content: HostedPresentationContent(
                AnyView(Button("Option") {}.frame(minHeight: 44).padding(8))
            ),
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
            sourceCoordinateView: sourceCoordinateView,
            sourceFrameProvider: sourceFrameProvider
        )
    }
}

private struct LinearCongruentialGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next(in range: ClosedRange<CGFloat>) -> CGFloat {
        state = 6_364_136_223_846_793_005 &* state &+ 1_442_695_040_888_963_407
        let unit = CGFloat(state % 1_000_000) / 1_000_000
        return range.lowerBound + unit * (range.upperBound - range.lowerBound)
    }
}

@MainActor
private final class FixedSafeAreaView: UIView {
    private let fixedSafeAreaInsets: UIEdgeInsets

    init(frame: CGRect, safeAreaInsets: UIEdgeInsets) {
        fixedSafeAreaInsets = safeAreaInsets
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var safeAreaInsets: UIEdgeInsets {
        fixedSafeAreaInsets
    }
}
