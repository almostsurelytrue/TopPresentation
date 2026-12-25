import SwiftUI
import UIKit

// MARK: - Motion and haptics

/// A UIKit impact style represented without retaining feedback-generator objects.
public nonisolated enum PresentationImpactStyle: Hashable, Sendable {
    case light
    case medium
    case heavy
    case soft
    case rigid
}

public nonisolated enum PresentationHapticFeedback: Hashable, Sendable {
    case none
    case selection
    case impact(style: PresentationImpactStyle, intensity: CGFloat)

    var normalized: PresentationHapticFeedback {
        switch self {
        case .none:
            .none
        case .selection:
            .selection
        case let .impact(style, intensity):
            .impact(
                style: style,
                intensity: intensity.finiteClamped(to: 0 ... 1, fallback: 1)
            )
        }
    }
}

/// Controls how the source view disappears as a presentation grows from its location.
public nonisolated enum PresentationSourceTransition: Hashable, Sendable {
    /// Immediately hides the source view.
    case hidden
    /// Cross-fades the source view without changing its geometry.
    case fade
    /// Moves the source a small distance toward the presentation's expansion direction while fading.
    /// The source is never scaled by this transition.
    case moveAndFade(distance: CGFloat)

    /// A finite copy with source travel constrained to a subtle, nonnegative distance.
    var normalized: PresentationSourceTransition {
        switch self {
        case .hidden:
            .hidden
        case .fade:
            .fade
        case let .moveAndFade(distance):
            .moveAndFade(
                distance: distance.finiteClamped(
                    to: 0 ... PresentationNormalization.maximumSourceTravel,
                    fallback: 6
                )
            )
        }
    }

    /// Hidden sources are represented only by explicitly matched elements. Creating a
    /// detached snapshot for them would capture the rectangular window region behind
    /// the source and can briefly expose those pixels while the backdrop changes.
    @_spi(PresentationInternals)
    public var usesDetachedSourceProxy: Bool {
        switch self {
        case .hidden:
            false
        case .fade, .moveAndFade:
            true
        }
    }
}

/// The point that stays visually fixed while a presentation container scales.
public nonisolated enum PresentationTransitionAnchor: Hashable, Sendable {
    /// Uses the source view's center, preserving the exact source-to-presentation vector.
    case source
    /// Uses the center of the final presented view.
    case center
    /// Uses a normalized point in the final presented view. Values are clamped to `0...1`.
    case unitPoint(x: CGFloat, y: CGFloat)

    var normalized: PresentationTransitionAnchor {
        switch self {
        case .source:
            .source
        case .center:
            .center
        case let .unitPoint(x, y):
            .unitPoint(
                x: x.finiteClamped(to: 0 ... 1, fallback: 0.5),
                y: y.finiteClamped(to: 0 ... 1, fallback: 0.5)
            )
        }
    }
}

/// Controls the geometry of the presentation container independently from its content.
public nonisolated enum PresentationContainerTransition: Hashable, Sendable {
    /// Grows a clipped, rounded container from the source. This is ideal for menus.
    case sourceExpansion
    /// Keeps the final container shape intact and scales it around a configurable anchor.
    /// This avoids the temporary rounded-rectangle crop of source expansion.
    case scale(factor: CGFloat, anchor: PresentationTransitionAnchor)
    /// Keeps the final geometry fixed and fades the entire container.
    case fade
    /// Keeps the final geometry and opacity fixed throughout the transition.
    case identity

    var normalized: PresentationContainerTransition {
        switch self {
        case .sourceExpansion:
            .sourceExpansion
        case let .scale(factor, anchor):
            .scale(
                factor: factor.finiteClamped(to: 0.01 ... 1, fallback: 0.96),
                anchor: anchor.normalized
            )
        case .fade:
            .fade
        case .identity:
            .identity
        }
    }
}

/// Controls how presented content appears inside its independently animated container.
public nonisolated enum PresentationContentTransition: Hashable, Sendable {
    /// Leaves content fully visible and stationary.
    case identity
    /// Cross-fades content without directional movement.
    case fade
    /// Moves content along the exact vector from the final view toward the source.
    case moveFromSource(distance: CGFloat)
    /// Uses an explicit initial and final-dismissal offset in presentation coordinates.
    case offset(CGSize)

    var normalized: PresentationContentTransition {
        switch self {
        case .identity:
            .identity
        case .fade:
            .fade
        case let .moveFromSource(distance):
            .moveFromSource(
                distance: distance.finiteClamped(
                    to: 0 ... PresentationNormalization.maximumSourceTravel,
                    fallback: 8
                )
            )
        case let .offset(offset):
            .offset(
                CGSize(
                    width: offset.width.finiteClamped(
                        to: (-PresentationNormalization.maximumSourceTravel) ... PresentationNormalization.maximumSourceTravel,
                        fallback: 0
                    ),
                    height: offset.height.finiteClamped(
                        to: (-PresentationNormalization.maximumSourceTravel) ... PresentationNormalization.maximumSourceTravel,
                        fallback: 0
                    )
                )
            )
        }
    }
}

/// Enables or disables transitions between matching elements in the source and destination.
public nonisolated enum PresentationElementTransition: Hashable, Sendable {
    /// Matches endpoints with the same identifier. With a hidden source,
    /// a snapshot supplied only by the destination travels as a single image.
    /// Supply both snapshots for a cross-fade between different appearances.
    case matched
    /// Moves matched elements along an upward-bowing quadratic arc. A small stagger
    /// produces a fan-out on presentation and reverses its order on dismissal.
    case matchedArc(lift: CGFloat, stagger: TimeInterval)
    /// Ignores matched-element markers.
    case disabled

    var normalized: PresentationElementTransition {
        switch self {
        case .matched:
            self
        case let .matchedArc(lift, stagger):
            .matchedArc(
                lift: lift.finiteClamped(
                    to: 0 ... PresentationNormalization.maximumSourceTravel,
                    fallback: 28
                ),
                stagger: stagger.finiteClamped(to: 0 ... 0.25, fallback: 0.03)
            )
        case .disabled:
            .disabled
        }
    }

    var usesMatchedElements: Bool {
        switch self {
        case .matched, .matchedArc:
            true
        case .disabled:
            false
        }
    }
}

/// Timing and spring parameters shared by presentation and dismissal.
public nonisolated struct PresentationAnimationConfiguration: Hashable, Sendable {
    public var presentationDuration: TimeInterval
    public var dismissalDuration: TimeInterval
    public var dampingRatio: CGFloat
    public var sourceTransition: PresentationSourceTransition
    public var containerTransition: PresentationContainerTransition
    public var contentTransition: PresentationContentTransition
    public var elementTransition: PresentationElementTransition
    /// Adds an underdamped, rubber-band return only to matched elements on dismissal.
    /// Zero uses the normal dismissal curve; one applies the strongest supported bounce.
    public var matchedElementDismissalBounce: CGFloat

    public init(
        presentationDuration: TimeInterval = 0.32,
        dismissalDuration: TimeInterval = 0.24,
        dampingRatio: CGFloat = 0.86,
        sourceTransition: PresentationSourceTransition = .moveAndFade(distance: 6),
        containerTransition: PresentationContainerTransition = .sourceExpansion,
        contentTransition: PresentationContentTransition = .moveFromSource(distance: 8),
        elementTransition: PresentationElementTransition = .matched,
        matchedElementDismissalBounce: CGFloat = 0
    ) {
        self.presentationDuration = presentationDuration
        self.dismissalDuration = dismissalDuration
        self.dampingRatio = dampingRatio
        self.sourceTransition = sourceTransition
        self.containerTransition = containerTransition
        self.contentTransition = contentTransition
        self.elementTransition = elementTransition
        self.matchedElementDismissalBounce = matchedElementDismissalBounce
        self = normalized
    }

    /// A finite copy safe to pass to UIKit after callers mutate public properties.
    var normalized: PresentationAnimationConfiguration {
        var copy = self
        copy.presentationDuration = presentationDuration.finiteClamped(
            to: 0 ... PresentationNormalization.maximumAnimationDuration,
            fallback: 0.32
        )
        copy.dismissalDuration = dismissalDuration.finiteClamped(
            to: 0 ... PresentationNormalization.maximumAnimationDuration,
            fallback: 0.24
        )
        copy.dampingRatio = dampingRatio.finiteClamped(to: 0.01 ... 1, fallback: 0.86)
        copy.sourceTransition = sourceTransition.normalized
        copy.containerTransition = containerTransition.normalized
        copy.contentTransition = contentTransition.normalized
        copy.elementTransition = elementTransition.normalized
        copy.matchedElementDismissalBounce = matchedElementDismissalBounce.finiteClamped(
            to: 0 ... 1,
            fallback: 0
        )
        return copy
    }

    @_spi(PresentationInternals)
    public var matchedElementDismissalDampingRatio: CGFloat {
        1 - 0.5 * normalized.matchedElementDismissalBounce
    }
}

// MARK: - Presentation layer
