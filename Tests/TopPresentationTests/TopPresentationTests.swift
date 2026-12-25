import SwiftUI
import Testing
import UIKit
@_spi(PresentationInternals) @testable import TopPresentation

@Suite("Generic presentation")
@MainActor
struct TopPresentationTests {
    @Test("A presented subview can align vertically with its source")
    func presentedSubviewAlignsVerticallyWithSource() {
        let source = CGRect(x: 24, y: 610, width: 72, height: 44)
        let base = ResolvedPresentationLayout(
            frame: CGRect(x: 40, y: 300, width: 320, height: 150),
            availableFrame: CGRect(x: 16, y: 59, width: 398, height: 839),
            horizontalAnchor: .center,
            verticalAnchor: .center,
            sourceUnitPoint: .zero,
            isVerticallyScrollable: false
        )
        let sliderTrack = CGRect(x: 14, y: 72, width: 292, height: 56)

        let result = PresentationLayoutEngine.aligning(
            base,
            sourceFrame: source,
            presentedSubviewFrame: sliderTrack,
            alignment: .center,
            axes: .vertical
        )

        #expect(result.frame.minX == base.frame.minX)
        #expect(
            abs(result.frame.minY + sliderTrack.midY - source.midY) < 0.5
        )
        #expect(result.availableFrame.contains(result.frame))
    }

    @Test("Presented subview alignment stays inside the safe layout frame")
    func presentedSubviewAlignmentClampsAtSafeBounds() {
        let source = CGRect(x: 24, y: 870, width: 44, height: 44)
        let available = CGRect(x: 16, y: 59, width: 398, height: 839)
        let base = ResolvedPresentationLayout(
            frame: CGRect(x: 40, y: 300, width: 320, height: 180),
            availableFrame: available,
            horizontalAnchor: .center,
            verticalAnchor: .center,
            sourceUnitPoint: .zero,
            isVerticallyScrollable: false
        )

        let result = PresentationLayoutEngine.aligning(
            base,
            sourceFrame: source,
            presentedSubviewFrame: CGRect(x: 14, y: 140, width: 292, height: 56),
            alignment: .center,
            axes: .vertical
        )

        #expect(result.frame.maxY == available.maxY)
        #expect(available.contains(result.frame))
    }

    @Test("Center placement uses the usable safe-area center")
    func centerPlacementUsesSafeAreaCenter() {
        let bounds = CGRect(x: 0, y: 0, width: 430, height: 932)
        let safeArea = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
        let layout = PresentationLayout(
            preferredWidth: 330,
            maximumWidth: 380,
            maximumHeight: 400,
            screenEdgeInsets: EdgeInsets(
                top: 20,
                leading: 16,
                bottom: 28,
                trailing: 16
            )
        )

        let result = PresentationLayoutEngine.resolve(
            containerBounds: bounds,
            safeAreaInsets: safeArea,
            sourceFrame: CGRect(x: 24, y: 780, width: 44, height: 44),
            measuredContentSize: CGSize(width: 330, height: 280),
            placement: .center,
            layout: layout,
            layoutDirection: .leftToRight
        )

        #expect(abs(result.frame.midX - result.availableFrame.midX) < 0.5)
        #expect(abs(result.frame.midY - result.availableFrame.midY) < 0.5)
        #expect(result.horizontalAnchor == .center)
        #expect(result.verticalAnchor == .center)
    }

    @Test("Arbitrary SwiftUI content is measured and centered by the host")
    func arbitraryContentIsMeasuredAndCentered() {
        let rootView = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let containerView = UIView(frame: rootView.bounds)
        rootView.addSubview(containerView)
        let sourceFrame = CGRect(x: 24, y: 720, width: 44, height: 44)
        let configuration = PresentationConfiguration(
            placement: .center,
            layout: PresentationLayout(
                preferredWidth: 320,
                maximumWidth: 340,
                maximumHeight: 400,
                cornerRadius: 30
            )
        )
        let host = PresentationHostViewController(
            content: HostedPresentationContent(
                AnyView(
                    Text("Any SwiftUI view")
                        .frame(maxWidth: .infinity)
                        .frame(height: 220)
                )
            ),
            configuration: configuration.normalized,
            environment: testEnvironment,
            sourceFrame: sourceFrame,
            sourceProxy: nil,
            sourceCoordinateView: rootView,
            sourceFrameProvider: { coordinateView in
                rootView.convert(sourceFrame, to: coordinateView)
            }
        )

        host.prepareLayoutForPresentation(in: containerView)

        let availableCenter = CGPoint(
            x: host.view.bounds.midX,
            y: host.view.bounds.midY
        )
        #expect(abs(host.finalContentFrame.midX - availableCenter.x) < 0.5)
        #expect(abs(host.finalContentFrame.midY - availableCenter.y) < 0.5)
        #expect(abs(host.finalContentFrame.width - 320) < 0.5)
        #expect(abs(host.finalContentFrame.height - 220) < 1)
    }

    @Test("Generic configuration preserves placement and haptics")
    func configurationPreservesPlacementAndHaptics() {
        let configuration = PresentationConfiguration(
            placement: .center,
            haptics: .none
        ).normalized

        #expect(configuration.placement == .center)
        #expect(configuration.haptics.presentation == .none)
        #expect(configuration.haptics.dismissal == .none)
    }

    @Test("Generic defaults preserve final container shape instead of source clipping")
    func genericDefaultsUseUnclippedScaling() {
        let animation = PresentationConfiguration().animation

        #expect(
            animation.containerTransition
                == .scale(factor: 0.96, anchor: .source)
        )
        #expect(animation.contentTransition == .moveFromSource(distance: 8))
        #expect(animation.sourceTransition == .fade)
    }

    @Test("Hidden sources do not create rectangular detached snapshots")
    func hiddenSourcesSkipDetachedProxy() {
        #expect(!PresentationSourceTransition.hidden.usesDetachedSourceProxy)
        #expect(PresentationSourceTransition.fade.usesDetachedSourceProxy)
        #expect(
            PresentationSourceTransition.moveAndFade(distance: 6)
                .usesDetachedSourceProxy
        )
    }

    @Test("No surface explicitly removes the presentation container background")
    func noSurfaceRemovesContainerBackground() {
        let configuration = PresentationConfiguration(
            surface: .none
        ).normalized

        #expect(!configuration.surface.drawsContainerBackground)
        if case .none = configuration.surface {
            // Expected explicit no-surface state.
        } else {
            Issue.record("Expected the no-surface state to survive configuration mapping")
        }
    }

    @Test("Content motion follows the exact source vector in both directions")
    func contentMotionFollowsExactSourceVector() {
        let source = CGRect(x: 18, y: 720, width: 80, height: 44)
        let destination = CGRect(x: 40, y: 300, width: 310, height: 180)
        let transform = PresentationTransitionGeometry.contentTransform(
            sourceFrame: source,
            finalFrame: destination,
            transition: .moveFromSource(distance: 20)
        )
        let expectedDX = source.midX - destination.midX
        let expectedDY = source.midY - destination.midY

        #expect(transform.tx < 0)
        #expect(transform.ty > 0)
        #expect(abs(hypot(transform.tx, transform.ty) - 20) < 0.001)
        #expect(abs(transform.tx / transform.ty - expectedDX / expectedDY) < 0.001)
    }

    @Test("Scaled containers preserve their selected visual anchor")
    func scaledContainerPreservesAnchor() {
        let source = CGRect(x: 20, y: 700, width: 60, height: 40)
        let destination = CGRect(x: 40, y: 280, width: 310, height: 200)
        let anchor = PresentationTransitionGeometry.scaleAnchor(
            .source,
            sourceFrame: source,
            finalFrame: destination
        )
        let scale: CGFloat = 0.8
        let scaledCenter = PresentationTransitionGeometry.scaledCenter(
            finalCenter: CGPoint(x: destination.midX, y: destination.midY),
            scale: scale,
            around: anchor
        )
        let transformedAnchor = CGPoint(
            x: scaledCenter.x + (anchor.x - destination.midX) * scale,
            y: scaledCenter.y + (anchor.y - destination.midY) * scale
        )

        #expect(abs(transformedAnchor.x - anchor.x) < 0.001)
        #expect(abs(transformedAnchor.y - anchor.y) < 0.001)
    }

    @Test("Matched-element dismissal bounce maps to a bounded spring")
    func matchedElementDismissalBounceMapsToSpring() {
        var animation = PresentationAnimationConfiguration()
        animation.matchedElementDismissalBounce = 0.4

        #expect(animation.normalized.matchedElementDismissalBounce == 0.4)
        #expect(animation.matchedElementDismissalDampingRatio == 0.8)

        animation.matchedElementDismissalBounce = 2
        #expect(animation.normalized.matchedElementDismissalBounce == 1)
        #expect(animation.matchedElementDismissalDampingRatio == 0.5)
    }

    @Test("Matched arcs normalize and reverse their stagger order")
    func matchedArcNormalizesAndReversesStagger() {
        var animation = PresentationAnimationConfiguration(
            elementTransition: .matchedArc(lift: 34, stagger: 0.04)
        )

        #expect(
            animation.normalized.elementTransition
                == .matchedArc(lift: 34, stagger: 0.04)
        )
        #expect(
            PresentationElementArcGeometry.delay(
                index: 0,
                count: 4,
                stagger: 0.04,
                isPresenting: true
            ) == 0
        )
        #expect(
            PresentationElementArcGeometry.delay(
                index: 0,
                count: 4,
                stagger: 0.04,
                isPresenting: false
            ) == 0.12
        )

        animation.elementTransition = .matchedArc(lift: -20, stagger: 3)
        #expect(
            animation.normalized.elementTransition
                == .matchedArc(lift: 0, stagger: 0.25)
        )
    }

    @Test("Matched arc control point bows above a direct source path")
    func matchedArcBowsAboveDirectPath() {
        let source = CGPoint(x: 30, y: 520)
        let destination = CGPoint(x: 250, y: 430)
        let control = PresentationElementArcGeometry.controlPoint(
            source: source,
            destination: destination,
            lift: 30
        )

        #expect(control.x > source.x)
        #expect(control.x < destination.x)
        #expect(control.y < destination.y)
        #expect(
            PresentationElementArcGeometry.path(
                source: source,
                destination: destination,
                lift: 30,
                isPresenting: true
            ) != nil
        )
        #expect(
            PresentationElementArcGeometry.path(
                source: source,
                destination: destination,
                lift: 30,
                isPresenting: false
            ) != nil
        )
    }

    @Test("Mutated generic dimensions and haptics are safe at consumption")
    func configurationNormalizesWithoutMenuAdapters() {
        var configuration = PresentationConfiguration()
        configuration.layout.preferredWidth = .nan
        configuration.layout.maximumWidth = -.infinity
        configuration.layout.maximumHeight = .infinity
        configuration.layout.minimumHeight = -200
        configuration.layout.cornerRadius = .nan
        configuration.haptics.presentation = .impact(style: .soft, intensity: .infinity)

        let normalized = configuration.normalized
        #expect(normalized.layout.preferredWidth == 44)
        #expect(normalized.layout.maximumWidth == 44)
        #expect(normalized.layout.maximumHeight == 10000)
        #expect(normalized.layout.minimumHeight == 44)
        #expect(normalized.layout.cornerRadius == 24)
        #expect(normalized.haptics.presentation == .impact(style: .soft, intensity: 1))
        #expect(!normalized.surface.drawsContainerBackground)
    }

    private var testEnvironment: PresentationEnvironmentSnapshot {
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
}
